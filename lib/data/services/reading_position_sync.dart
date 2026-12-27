import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/database/app_database.dart';
import '../models/search_options.dart';
import 'reading_position_tombstone.dart';
import 'sync/sync_models.dart';
import 'webdav_backup.dart';

part 'timeline_position_sync.dart';

/// Result of a two-way merge: [applied] remote positions updated locally,
/// [total] positions written back to the remote file.
typedef ReadingPositionSyncResult = ({int applied, int total});

/// Two-way merge of reading positions through WebDAV.
///
/// Article progress uses hashes, fraction, view mode and timestamp. A separate
/// opt-in file contains hashed timeline targets and view options. No titles,
/// URLs or article text are sent. Accounts are isolated by a
/// stable service identity hash so local article/account IDs may differ across
/// devices.
class ReadingPositionSyncService {
  ReadingPositionSyncService({
    Dio? dio,
    FlutterSecureStorage? storage,
    AppDatabase? db,
    Duration? timeout,
  })  : _dio = dio ?? Dio(),
        _storage = storage ?? const FlutterSecureStorage(),
        _db = db ?? AppDatabase.instance,
        _timeout = timeout ?? defaultTimeout {
    _dio.options.connectTimeout ??= _timeout;
    _dio.options.sendTimeout ??= _timeout;
    _dio.options.receiveTimeout ??= _timeout;
  }

  static const defaultTimeout = Duration(seconds: 15);
  static const maxFileBytes = 1024 * 1024;
  static const _enabledKey = 'webdav.reading_positions_enabled';
  static const _timelineKey = 'webdav.timeline_positions_enabled';
  static const _identityKey = 'webdav.reading_positions_identity';
  static const _format = 1;
  static const _kind = 'reading_positions';
  static final _keyPattern = RegExp(r'^[0-9a-f]{64}$');

  final Dio _dio;
  final FlutterSecureStorage _storage;
  final AppDatabase _db;
  final Duration _timeout;

  Duration get timeout => _timeout;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString().substring(0, 16);

  // An empty username never falls back to the server or a device-local ID.
  Future<({String key, String? scope, String identity})?> _login(
      int? accountId) async {
    final row = accountId == null
        ? null
        : await (_db.select(_db.syncAccounts)
              ..where((a) => a.id.equals(accountId)))
            .getSingleOrNull();
    if (accountId != null && row == null) return null;
    final type = row?.serviceType ?? SyncServiceType.local.index;
    if (type < 0 || type >= SyncServiceType.values.length) return null;
    final service = SyncServiceType.values[type];
    final user = row?.username?.trim() ?? '';
    final server = row?.serverUrl?.trim() ?? '';
    if (_hasControl(user) || _hasControl(server)) return null;
    if (service.requiresServerUrl) {
      final uri = Uri.tryParse(server);
      if (uri == null ||
          !uri.isScheme('http') && !uri.isScheme('https') ||
          uri.host.isEmpty) {
        return null;
      }
    }
    final login = '$type\n$server\n$user';
    final key =
        '$accountId.${_hash('$login\n${row?.createdAt.millisecondsSinceEpoch}')}';
    final explicit = await _storage.read(key: '$_identityKey.$key') ?? '';
    final scope = explicit.isNotEmpty
        ? _hash('explicit\n$login\n$explicit')
        : service == SyncServiceType.local || user.isEmpty
            ? null
            : _hash(login);
    return (key: key, scope: scope, identity: explicit);
  }

  static bool _hasControl(String value) =>
      value.codeUnits.any((unit) => unit < 32 || unit == 127);

  Future<String> configuredIdentity(int? accountId) async =>
      (await _login(accountId))?.identity ?? '';

  Future<void> setIdentity(String identity, {required int? accountId}) async {
    final login = await _login(accountId);
    if (login == null) throw StateError('Missing local account');
    final trimmed = identity.trim();
    if (_hasControl(trimmed)) throw ArgumentError('Invalid identity');
    final key = '$_identityKey.${login.key}';
    if (login.identity == trimmed) return;
    await _storage.write(key: '$_enabledKey.$accountId', value: '');
    await setTimelineEnabled(false, accountId: accountId);
    await _storage.write(key: key, value: trimmed);
  }

  // One grant per local login. Neither another service nor a new DAV
  // directory or DAV username inherits it, even with the same explicit ID.
  String _grant(String key, String scope, WebDavConfig config) => _hash(
      jsonEncode([key, scope, config.baseUri.toString(), config.username]));

  // Skip reading DAV credentials on every scroll stop for opted-out accounts.
  // The full grant is checked again at the network boundary.
  Future<bool> hasAutomaticGrant(int? accountId) async =>
      (await _storage.read(key: '$_enabledKey.$accountId'))
          ?.startsWith('auto.') ??
      false;

  Future<String?> _enabledScope(
      int? accountId, WebDavConfig config, bool automatic) async {
    final key = '$_enabledKey.$accountId';
    final grant = await _storage.read(key: key);
    if (grant == null || grant.isEmpty || !isValidEndpoint(config)) return null;
    final login = await _login(accountId);
    final scope = login?.scope;
    if (login != null && scope != null) {
      final expected = _grant(login.key, scope, config);
      if (grant == 'auto.$expected') return scope;
      if (grant == expected) return automatic ? null : scope;
    }
    await _storage.write(key: key, value: '');
    return null;
  }

  Future<bool> isEnabled(int? accountId,
          {required WebDavConfig config, bool automatic = false}) async =>
      await _enabledScope(accountId, config, automatic) != null;

  Future<void> setEnabled(bool enabled,
      {required int? accountId,
      required WebDavConfig config,
      bool automatic = false}) async {
    var grant = '';
    if (enabled) {
      final login = await _login(accountId);
      final scope = login?.scope;
      if (login == null || scope == null) {
        throw StateError('Missing stable account identity');
      }
      if (!isValidEndpoint(config)) {
        throw const FormatException('Invalid HTTPS WebDAV URL');
      }
      grant = _grant(login.key, scope, config);
      if (automatic) grant = 'auto.$grant';
    }
    if (!enabled) await setTimelineEnabled(false, accountId: accountId);
    await _storage.write(key: '$_enabledKey.$accountId', value: grant);
  }

  Future<bool> timelineEnabled(int? accountId) async {
    final grant = await _storage.read(key: '$_timelineKey.$accountId');
    if (grant == null || grant.isEmpty) return false;
    return grant ==
        (await _storage.read(key: '$_enabledKey.$accountId'))
            ?.replaceFirst(RegExp(r'^auto\.'), '');
  }

  Future<void> setTimelineEnabled(bool enabled,
      {required int? accountId}) async {
    final key = '$_timelineKey.$accountId';
    if (!enabled) return _storage.write(key: key, value: '');
    final grant = await _storage.read(key: '$_enabledKey.$accountId');
    if (grant == null || grant.isEmpty) {
      throw StateError('Enable reading position sync first');
    }
    await _storage.write(
        key: key, value: grant.replaceFirst(RegExp(r'^auto\.'), ''));
  }

  /// Stable article identity across devices, matching the app's
  /// `(feedUrl, articleUrl)` article deduplication without leaking either URL.
  static String articleKey(String feedUrl, String articleUrl) => sha256
      .convert(utf8.encode('${feedUrl.trim()}\n${articleUrl.trim()}'))
      .toString();

  static bool isValidEndpoint(WebDavConfig config) {
    final base = Uri.tryParse(config.url);
    return base != null &&
        base.isScheme('https') &&
        base.host.isNotEmpty &&
        base.userInfo.isEmpty &&
        !base.hasQuery &&
        !base.hasFragment;
  }

  Future<ReadingPositionSyncResult> sync({
    required WebDavConfig config,
    required int? accountId,
    bool automatic = false,
    bool Function()? isCurrent,
  }) async {
    if (!isValidEndpoint(config)) {
      throw const FormatException('Invalid HTTPS WebDAV URL');
    }
    final scope = await _enabledScope(accountId, config, automatic);
    if (scope == null || isCurrent?.call() == false) {
      throw StateError('Reading position sync is disabled');
    }
    Future<void> checkGrant() async {
      if (await _enabledScope(accountId, config, automatic) != scope ||
          isCurrent?.call() == false) {
        throw StateError('Account changed during sync');
      }
    }

    final includeTimelines = await timelineEnabled(accountId);
    final uri = config.baseUri.resolve('reeder-progress-$scope.json');
    for (var attempt = 0;; attempt++) {
      if (attempt > 0) await checkGrant();
      final remote = await _pull(config, uri);
      final local = await _localPositions(accountId);
      final localDeleted = await _localDeletions(accountId);
      final merged = {...remote.positions};
      final deleted = {...remote.deletions};
      var changed = false;
      for (final entry in local.entries) {
        final key = entry.key;
        final position = entry.value;
        if ((localDeleted[key] ?? 0) >= position.updatedMs) continue;
        final remoteDeleted = deleted[key];
        if (remoteDeleted != null) {
          if (remoteDeleted >= position.updatedMs) continue;
          deleted.remove(key);
          changed = true;
        }
        final theirs = merged[key];
        if (theirs == null || position.updatedMs > theirs.updatedMs) {
          merged[key] = position;
          changed = true;
        }
      }
      for (final entry in localDeleted.entries) {
        final key = entry.key;
        final deletedMs = entry.value;
        final localPosition = local[key];
        if (localPosition != null && localPosition.updatedMs > deletedMs) {
          continue;
        }
        final theirs = merged[key];
        if (theirs != null) {
          if (theirs.updatedMs > deletedMs) continue;
          merged.remove(key);
          changed = true;
        }
        if ((deleted[key] ?? 0) < deletedMs) {
          deleted[key] = deletedMs;
          changed = true;
        }
      }
      await checkGrant();
      try {
        if (!automatic || changed) {
          await _push(config, uri, merged, deleted, ifMatch: remote.etag);
        }
      } on DioException catch (error) {
        if (attempt == 0 && error.response?.statusCode == 412) continue;
        rethrow;
      }
      // Apply only the accepted snapshot, never a failed or conflicting PUT.
      final applied = await _applyRemote(remote.positions, remote.deletions,
          local, localDeleted, accountId, checkGrant);
      if (!includeTimelines) return (applied: applied, total: merged.length);
      final lists = await _syncTimelines(accountId, config, scope, () async {
        await checkGrant();
        if (!await timelineEnabled(accountId)) {
          throw StateError('Timeline sync disabled');
        }
      });
      return (
        applied: applied + lists.applied,
        total: merged.length + lists.total
      );
    }
  }

  Future<({String? etag, Map<String, dynamic>? data})> _readFile(
      WebDavConfig config, Uri uri, String kind) async {
    final response = await _dio.getUri<ResponseBody>(
      uri,
      options: Options(
        followRedirects: false,
        responseType: ResponseType.stream,
        headers: _headers(config),
        receiveTimeout: _timeout,
        validateStatus: (status) => status == 200 || status == 404,
      ),
    );
    if (response.statusCode == 404) {
      return (etag: null, data: null);
    }
    final etag = response.headers.value(HttpHeaders.etagHeader);
    if (etag == null || !RegExp(r'^"[^"\x00-\x20\x7f]*"$').hasMatch(etag)) {
      throw const FormatException('WebDAV requires a strong ETag');
    }
    final body = response.data;
    if (body == null) {
      throw const FormatException('Empty reading position sync file');
    }
    final declared = int.tryParse(
        response.headers.value(HttpHeaders.contentLengthHeader) ?? '');
    if (declared != null && declared > maxFileBytes) {
      throw const FormatException('Reading position sync file is too large');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in body.stream.timeout(_timeout)) {
      if (builder.length + chunk.length > maxFileBytes) {
        throw const FormatException('Reading position sync file is too large');
      }
      builder.add(chunk);
    }
    final data = builder.takeBytes();
    if (data.isEmpty) {
      throw const FormatException('Empty reading position sync file');
    }
    final decoded = jsonDecode(utf8.decode(data));
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != _format ||
        decoded['kind'] != kind) {
      throw const FormatException('Unsupported reading position sync file');
    }
    return (etag: etag, data: decoded);
  }

  Future<_RemoteFile> _pull(WebDavConfig config, Uri uri) async {
    final (:etag, :data) = await _readFile(config, uri, _kind);
    if (data == null) {
      return const _RemoteFile(etag: null, positions: {}, deletions: {});
    }
    final decoded = data;
    final raw = decoded['positions'];
    if (raw is! List) {
      throw const FormatException('Reading positions are invalid');
    }
    final positions = <String, _SyncPosition>{};
    final latest =
        DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    for (final item in raw) {
      if (item is! Map) continue;
      final key = item['key'];
      final fraction = item['fraction'];
      final readerView = item['readerView'];
      final updatedMs = item['updatedMs'];
      if (key is! String || !_keyPattern.hasMatch(key)) continue;
      if (fraction is! num ||
          !fraction.isFinite ||
          fraction < 0 ||
          fraction > 1) {
        continue;
      }
      if (readerView is! bool) continue;
      if (updatedMs is! int || updatedMs <= 0) continue;
      if (updatedMs > latest) {
        throw const FormatException(
            'Reading position timestamp is in the future');
      }
      final position = _SyncPosition(
        fraction: fraction.toDouble(),
        readerView: readerView,
        updatedMs: updatedMs,
      );
      final previous = positions[key];
      if (previous == null || position.updatedMs > previous.updatedMs) {
        positions[key] = position;
      }
    }
    final deletions = <String, int>{};
    final rawDeleted = decoded['deleted'];
    if (rawDeleted is List) {
      for (final item in rawDeleted) {
        if (item is! Map) continue;
        final key = item['key'];
        final deletedMs = item['deletedMs'];
        if (key is! String || !_keyPattern.hasMatch(key)) continue;
        if (deletedMs is! int || deletedMs <= 0) continue;
        if (deletedMs > latest) {
          throw const FormatException(
              'Reading position timestamp is in the future');
        }
        if ((deletions[key] ?? 0) < deletedMs) deletions[key] = deletedMs;
      }
    } else if (rawDeleted != null) {
      throw const FormatException('Reading position deletions are invalid');
    }
    for (final key in deletions.keys.toList()) {
      final position = positions[key];
      if (position != null && position.updatedMs > deletions[key]!) {
        deletions.remove(key);
      } else {
        positions.remove(key);
      }
    }
    return _RemoteFile(etag: etag, positions: positions, deletions: deletions);
  }

  Future<Map<String, _SyncPosition>> _localPositions(int? accountId) async {
    final rows = await _db.customSelect('''
      SELECT f.feed_url, a.url, p.fraction, p.reader_view, p.updated_ms
      FROM reading_positions p JOIN feed_items a ON a.id = p.article_id
      JOIN feeds f ON a.feed_id = f.id AND f.account_id IS a.account_id
      WHERE a.account_id IS ? AND trim(f.feed_url) <> '' AND trim(a.url) <> ''
    ''', variables: [Variable<int>(accountId)]).get();
    final result = <String, _SyncPosition>{};
    for (final row in rows) {
      final key =
          articleKey(row.read<String>('feed_url'), row.read<String>('url'));
      final updatedMs = row.read<int>('updated_ms');
      if ((result[key]?.updatedMs ?? 0) >= updatedMs) continue;
      result[key] = _SyncPosition(
        fraction: row.read<double>('fraction'),
        readerView: row.read<bool>('reader_view'),
        updatedMs: updatedMs,
      );
    }
    return result;
  }

  Future<Map<String, int>> _localDeletions(int? accountId) async {
    await ReadingPositionTombstones.ensure(_db);
    final rows = await _db.customSelect('''
      SELECT f.feed_url, a.url, t.deleted_ms
      FROM reading_position_tombstones t
      JOIN feed_items a ON a.id = t.article_id
      JOIN feeds f ON a.feed_id = f.id AND f.account_id IS a.account_id
      WHERE a.account_id IS ? AND trim(f.feed_url) <> '' AND trim(a.url) <> ''
    ''', variables: [Variable<int>(accountId)]).get();
    final result = <String, int>{};
    for (final row in rows) {
      final key =
          articleKey(row.read<String>('feed_url'), row.read<String>('url'));
      final deletedMs = row.read<int>('deleted_ms');
      if ((result[key] ?? 0) < deletedMs) result[key] = deletedMs;
    }
    return result;
  }

  Future<int> _applyRemote(
      Map<String, _SyncPosition> remote,
      Map<String, int> remoteDeleted,
      Map<String, _SyncPosition> local,
      Map<String, int> localDeleted,
      int? accountId,
      Future<void> Function() checkGrant) async {
    final incoming = <String, _SyncPosition>{};
    for (final entry in remote.entries) {
      final mine = local[entry.key];
      final theirs = entry.value;
      if ((localDeleted[entry.key] ?? 0) >= theirs.updatedMs) continue;
      if (mine == null ||
          theirs.updatedMs > mine.updatedMs ||
          (theirs.updatedMs == mine.updatedMs &&
              (theirs.fraction != mine.fraction ||
                  theirs.readerView != mine.readerView))) {
        incoming[entry.key] = theirs;
      }
    }
    final incomingDeleted = <String, int>{};
    for (final entry in remoteDeleted.entries) {
      final mine = local[entry.key];
      if (mine != null && mine.updatedMs > entry.value) continue;
      incomingDeleted[entry.key] = entry.value;
    }
    if (incoming.isEmpty && incomingDeleted.isEmpty) return 0;
    await ReadingPositionTombstones.ensure(_db);
    return _db.transaction(() async {
      await checkGrant();
      final known = incoming.keys.every(local.containsKey) &&
          incomingDeleted.keys.every(
              (key) => local.containsKey(key) || localDeleted.containsKey(key));
      final rows = await _db.customSelect('''
        SELECT a.id, f.feed_url, a.url, p.updated_ms, t.deleted_ms,
          CASE WHEN p.article_id IS NULL THEN
            (SELECT MAX(h.opened_ms) FROM reading_history h WHERE h.article_id = a.id)
          END AS opened_ms
        FROM feed_items a JOIN feeds f ON a.feed_id = f.id AND f.account_id IS a.account_id
        ${known ? 'INNER' : 'LEFT'} JOIN reading_positions p ON p.article_id = a.id
        LEFT JOIN reading_position_tombstones t ON t.article_id = a.id
        WHERE a.account_id IS ? AND trim(f.feed_url) <> '' AND trim(a.url) <> ''
      ''', variables: [Variable<int>(accountId)]).get();
      var applied = 0;
      for (final row in rows) {
        final key =
            articleKey(row.read<String>('feed_url'), row.read<String>('url'));
        final id = row.read<int>('id');
        final currentUpdated = row.readNullable<int>('updated_ms');
        final currentDeleted = row.readNullable<int>('deleted_ms');
        final position = incoming[key];
        if (position != null &&
            currentUpdated == local[key]?.updatedMs &&
            (currentDeleted ?? 0) < position.updatedMs &&
            (row.readNullable<int>('opened_ms') ?? 0) < position.updatedMs) {
          // A paragraph anchor belongs to the old local layout.
          await _db
              .into(_db.readingPositions)
              .insertOnConflictUpdate(ReadingPositionsCompanion.insert(
                articleId: Value(id),
                fraction: position.fraction,
                anchor: const Value(null),
                anchorOffset: 0,
                readerView: position.readerView,
                updatedMs: position.updatedMs,
              ));
          if (currentDeleted != null) {
            await ReadingPositionTombstones.clear(_db, id);
          }
          applied++;
        }
        final deletion = incomingDeleted[key];
        if (deletion != null) {
          final positionNewer =
              currentUpdated != null && currentUpdated > deletion;
          if (!positionNewer) {
            if (currentUpdated != null) {
              await (_db.delete(_db.readingPositions)
                    ..where((p) => p.articleId.equals(id)))
                  .go();
              applied++;
            }
            if ((currentDeleted ?? 0) < deletion) {
              await ReadingPositionTombstones.record(_db, id, deletion);
            }
          }
        }
      }
      return applied;
    });
  }

  Future<void> _push(
    WebDavConfig config,
    Uri uri,
    Map<String, _SyncPosition> positions,
    Map<String, int> deletions, {
    String? ifMatch,
  }) async {
    final keys = positions.keys.toList()..sort();
    final deletedKeys = deletions.keys.toList()..sort();
    final payload = {
      'format': _format,
      'kind': _kind,
      'positions': [
        for (final key in keys)
          {
            'key': key,
            'fraction': positions[key]!.fraction,
            'readerView': positions[key]!.readerView,
            'updatedMs': positions[key]!.updatedMs,
          }
      ],
      if (deletedKeys.isNotEmpty)
        'deleted': [
          for (final key in deletedKeys)
            {'key': key, 'deletedMs': deletions[key]}
        ],
    };
    await _writeFile(config, uri, payload, ifMatch);
  }

  Future<void> _writeFile(WebDavConfig config, Uri uri,
      Map<String, dynamic> payload, String? ifMatch) async {
    final bytes = utf8.encode(jsonEncode(payload));
    if (bytes.length > maxFileBytes) {
      throw const FormatException('Progress file too large');
    }
    await _dio.putUri<void>(
      uri,
      data: Uint8List.fromList(bytes),
      options: Options(
        followRedirects: false,
        headers: {
          ..._headers(config),
          HttpHeaders.contentLengthHeader: bytes.length,
          if (ifMatch == null)
            HttpHeaders.ifNoneMatchHeader: '*'
          else
            HttpHeaders.ifMatchHeader: ifMatch,
        },
        contentType: Headers.jsonContentType,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
  }

  Map<String, String> _headers(WebDavConfig config) => {
        if (config.username.isNotEmpty || config.password.isNotEmpty)
          HttpHeaders.authorizationHeader:
              'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
      };
}

class _RemoteFile {
  const _RemoteFile(
      {required this.etag, required this.positions, required this.deletions});

  final String? etag;
  final Map<String, _SyncPosition> positions;
  final Map<String, int> deletions;
}

class _SyncPosition {
  const _SyncPosition({
    required this.fraction,
    required this.readerView,
    required this.updatedMs,
  });

  final double fraction;
  final bool readerView;
  final int updatedMs;
}
