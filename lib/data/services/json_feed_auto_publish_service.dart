import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../repositories/article_repository.dart';
import '../repositories/sync_repository.dart';
import '../repositories/tag_repository.dart';
import 'json_feed_export_service.dart';
import 'json_feed_publication_service.dart';

/// Explicit opt-in configuration for automatically updating one tag's feed.
///
/// The whole record (including WebDAV credentials) lives only in
/// [FlutterSecureStorage]. Its storage key contains the account scope, tag id
/// and normalized target directory, and it carries an isolated file name plus
/// the login identity it was authorized for.
class JsonFeedAutoPublishConfig {
  const JsonFeedAutoPublishConfig({
    required this.accountId,
    required this.tagId,
    required this.directoryUrl,
    required this.fileName,
    required this.username,
    required this.password,
    required this.revision,
    this.accountIdentity,
    this.lastPublishedHash,
    this.lastPublishedAt,
    this.lastAttemptAt,
    this.failureCount = 0,
  });

  final int? accountId;
  final int tagId;
  final String directoryUrl;
  final String fileName;
  final String username;
  final String password;
  final String revision;
  final String? accountIdentity;
  final String? lastPublishedHash;
  final DateTime? lastPublishedAt;
  final DateTime? lastAttemptAt;
  final int failureCount;

  String get storageKey => JsonFeedAutoPublishService.storageKeyFor(
        accountId: accountId,
        tagId: tagId,
        directoryUrl: directoryUrl,
      );

  JsonFeedAutoPublishConfig copyWith({
    String? lastPublishedHash,
    DateTime? lastPublishedAt,
    DateTime? lastAttemptAt,
    int? failureCount,
  }) {
    return JsonFeedAutoPublishConfig(
      accountId: accountId,
      tagId: tagId,
      directoryUrl: directoryUrl,
      fileName: fileName,
      username: username,
      password: password,
      revision: revision,
      accountIdentity: accountIdentity,
      lastPublishedHash: lastPublishedHash ?? this.lastPublishedHash,
      lastPublishedAt: lastPublishedAt ?? this.lastPublishedAt,
      lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
      failureCount: failureCount ?? this.failureCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'accountId': accountId,
        'tagId': tagId,
        'directoryUrl': directoryUrl,
        'fileName': fileName,
        'username': username,
        'password': password,
        'revision': revision,
        if (accountIdentity != null) 'accountIdentity': accountIdentity,
        if (lastPublishedHash != null) 'lastPublishedHash': lastPublishedHash,
        if (lastPublishedAt != null)
          'lastPublishedAt': lastPublishedAt!.toUtc().toIso8601String(),
        if (lastAttemptAt != null)
          'lastAttemptAt': lastAttemptAt!.toUtc().toIso8601String(),
        'failureCount': failureCount,
      };

  static JsonFeedAutoPublishConfig? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final tagId = value['tagId'];
    final directoryUrl = value['directoryUrl'];
    if (tagId is! int || directoryUrl is! String) return null;
    final accountId = value['accountId'];
    if (accountId != null && accountId is! int) return null;
    final identitySeed = '${accountId ?? 'local'}:$tagId:$directoryUrl';
    final fallback = sha256.convert(utf8.encode(identitySeed)).toString();
    return JsonFeedAutoPublishConfig(
      accountId: accountId as int?,
      tagId: tagId,
      directoryUrl: directoryUrl,
      fileName: value['fileName'] is String
          ? value['fileName'] as String
          : 'reeder-tag-$tagId-${fallback.substring(0, 12)}.json',
      username: value['username'] is String ? value['username'] as String : '',
      password: value['password'] is String ? value['password'] as String : '',
      revision: value['revision'] is String
          ? value['revision'] as String
          : fallback.substring(0, 16),
      accountIdentity: value['accountIdentity'] is String
          ? value['accountIdentity'] as String
          : null,
      lastPublishedHash: value['lastPublishedHash'] is String
          ? value['lastPublishedHash'] as String
          : null,
      lastPublishedAt: _parseDate(value['lastPublishedAt']),
      lastAttemptAt: _parseDate(value['lastAttemptAt']),
      failureCount: value['failureCount'] is int
          ? value['failureCount'] as int
          : 0,
    );
  }

  static DateTime? _parseDate(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}

/// Outcome of one automatic publish pass for an account.
class JsonFeedAutoPublishRunResult {
  const JsonFeedAutoPublishRunResult({
    this.published = 0,
    this.unchanged = 0,
    this.debounced = 0,
    this.failed = 0,
    this.removed = 0,
    this.errors = const [],
  });

  final int published;
  final int unchanged;
  final int debounced;
  final int failed;
  final int removed;
  final List<String> errors;
}

enum _PublishOutcome { published, unchanged, debounced, failed, removed }

/// Publishes tag feeds that the user explicitly opted into auto-updating.
///
/// Safety properties:
/// - no configuration exists until [enable] is called explicitly;
/// - configurations are isolated per account, tag and target directory, with
///   their own random public file name;
/// - credentials are stored only in secure storage;
/// - enable/disable/publish for one account are serialized and versioned;
/// - unchanged content is never re-uploaded and failed attempts back off;
/// - a config whose tag disappeared, account identity changed, or account was
///   removed is dropped before it can publish again.
class JsonFeedAutoPublishService {
  JsonFeedAutoPublishService({
    required TagRepository tagRepository,
    required ArticleRepository articleRepository,
    JsonFeedExportService? exportService,
    JsonFeedPublicationService? publicationService,
    FlutterSecureStorage? storage,
    Future<String?> Function(int accountId)? accountIdentityLoader,
    DateTime Function()? clock,
    Duration retryBaseDelay = const Duration(minutes: 5),
    Duration retryMaxDelay = const Duration(hours: 1),
    int feedLimit = 100,
  })  : _tagRepository = tagRepository,
        _exportService = exportService ??
            JsonFeedExportService(
              tagRepository: tagRepository,
              articleRepository: articleRepository,
            ),
        _publicationService = publicationService ?? JsonFeedPublicationService(),
        _storage = storage ?? const FlutterSecureStorage(),
        _accountIdentityLoader = accountIdentityLoader ?? _defaultIdentity,
        _clock = clock ?? DateTime.now,
        _retryBaseDelay = retryBaseDelay,
        _retryMaxDelay = retryMaxDelay,
        _feedLimit = feedLimit;

  static const keyPrefix = 'reeder.json_feed.auto_publish.v1';

  final TagRepository _tagRepository;
  final JsonFeedExportService _exportService;
  final JsonFeedPublicationService _publicationService;
  final FlutterSecureStorage _storage;
  final Future<String?> Function(int accountId) _accountIdentityLoader;
  final DateTime Function() _clock;
  final Duration _retryBaseDelay;
  final Duration _retryMaxDelay;
  final int _feedLimit;

  final Set<String> _inFlight = {};
  final Map<String, Future<void>> _locks = {};

  static Future<String?> _defaultIdentity(int accountId) async {
    final account = await SyncRepository().getAccountById(accountId);
    if (account == null) return null;
    return '${account.serviceType.index}|${account.serverUrl ?? ''}|'
        '${account.username ?? ''}';
  }

  /// Builds the isolated secure-storage key for one account/tag/target triple.
  static String storageKeyFor({
    required int? accountId,
    required int tagId,
    required String directoryUrl,
  }) {
    final normalized =
        JsonFeedPublicationService.resolveDirectory(directoryUrl).toString();
    final targetHash =
        sha256.convert(utf8.encode(normalized)).toString().substring(0, 16);
    final accountScope = accountId == null ? 'local' : 'account-$accountId';
    return '$keyPrefix.$accountScope.$tagId.$targetHash';
  }

  static String _accountPrefix(int? accountId) =>
      '$keyPrefix.${accountId == null ? 'local' : 'account-$accountId'}';

  static String _indexKey(int? accountId) =>
      '$keyPrefix.index.${accountId == null ? 'local' : 'account-$accountId'}';

  static String _newRevision() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(16).toRadixString(16))
        .join();
  }

  /// Returns the stored config for an exact account/tag/target, if enabled.
  Future<JsonFeedAutoPublishConfig?> loadConfig({
    required int? accountId,
    required int tagId,
    required String directoryUrl,
  }) async {
    final key = storageKeyFor(
      accountId: accountId,
      tagId: tagId,
      directoryUrl: directoryUrl,
    );
    final config = await _readConfigByKey(key);
    if (config == null ||
        config.accountId != accountId ||
        config.tagId != tagId ||
        config.storageKey != key) {
      return null;
    }
    return config;
  }

  /// Privacy checks must not interpret an unreadable index or a broken
  /// credential as evidence that a tag is private.
  Future<Set<int>> publishedTagIds(int? accountId) async {
    final raw = await _storage.read(key: _indexKey(accountId));
    if (raw == null) return {};
    final keys = jsonDecode(raw);
    final prefix = '${_accountPrefix(accountId)}.';
    if (keys is! List) throw const FormatException('Invalid publish index');
    final ids = <int>{};
    for (final key in keys) {
      if (key is! String || !key.startsWith(prefix)) {
        throw const FormatException('Invalid publish key');
      }
      final parts = key.substring(prefix.length).split('.');
      if (parts.length != 2 || parts.last.isEmpty) {
        throw const FormatException('Invalid publish target');
      }
      ids.add(int.parse(parts.first));
    }
    return ids;
  }

  /// Lists auto-publish configs for one tag in one account scope.
  Future<List<JsonFeedAutoPublishConfig>> listForTag({
    required int? accountId,
    required int tagId,
  }) async {
    final configs = await _listForAccount(accountId);
    return configs.where((config) => config.tagId == tagId).toList();
  }

  /// Explicitly enables auto-updating [tagId] for [accountId] at [directoryUrl].
  ///
  /// Enabling a new target, credentials or file name replaces any previous
  /// record for the same account/tag and invalidates older uploads via a new
  /// revision.
  Future<JsonFeedAutoPublishConfig> enable({
    required int? accountId,
    required int tagId,
    required String directoryUrl,
    String? fileName,
    String username = '',
    String password = '',
    String? lastPublishedHash,
  }) {
    return _withLock(_accountPrefix(accountId), () async {
      final tag = await _tagRepository.getTagById(tagId);
      if (tag == null) {
        throw ArgumentError('Tag with id $tagId not found');
      }
      if (!tag.isBuiltIn && tag.accountId != accountId) {
        throw ArgumentError(
          'Tag with id $tagId does not belong to account $accountId',
        );
      }

      final normalized =
          JsonFeedPublicationService.resolveDirectory(directoryUrl).toString();
      final resolvedFileName =
          fileName ?? JsonFeedPublicationService.fileNameForTagId(tagId);
      JsonFeedPublicationService.targetUri(
        directoryUrl: normalized,
        fileName: resolvedFileName,
      );
      final key = storageKeyFor(
        accountId: accountId,
        tagId: tagId,
        directoryUrl: normalized,
      );
      String? identity;
      if (accountId != null) {
        try {
          identity = await _accountIdentityLoader(accountId);
        } catch (_) {
          identity = null;
        }
      }
      final now = _clock();
      final config = JsonFeedAutoPublishConfig(
        accountId: accountId,
        tagId: tagId,
        directoryUrl: normalized,
        fileName: resolvedFileName,
        username: username,
        password: password,
        revision: _newRevision(),
        accountIdentity: identity,
        lastPublishedHash: lastPublishedHash,
        lastPublishedAt: lastPublishedHash == null ? null : now,
        lastAttemptAt: lastPublishedHash == null ? null : now,
      );

      final existing = await _listForAccount(accountId);
      final obsolete = [
        for (final old in existing)
          if (old.tagId == tagId && old.storageKey != key) old.storageKey,
      ];
      if (obsolete.isNotEmpty) {
        await _deleteConfigKeys(accountId, obsolete);
      }
      await _writeConfig(config);
      final keys = await _readAccountIndex(accountId);
      if (!keys.contains(key)) {
        await _writeAccountIndex(accountId, [...keys, key]);
      }
      return config;
    });
  }

  /// Disables and forgets auto-updating for [tagId] in [accountId].
  ///
  /// Waits for any in-flight upload for this account to finish, then removes
  /// the local config and credentials. Published remote files are left in
  /// place; removing them requires an explicit user action outside this API.
  Future<void> disable({
    required int? accountId,
    required int tagId,
  }) {
    return _withLock(_accountPrefix(accountId), () async {
      final configs = await listForTag(accountId: accountId, tagId: tagId);
      await _deleteConfigKeys(
        accountId,
        configs.map((config) => config.storageKey).toList(),
      );
    });
  }

  /// Removes stored auto-publish configs for a tag across every account.
  static Future<void> removeForTagId(
    int tagId, {
    FlutterSecureStorage? storage,
  }) async {
    final secureStorage = storage ?? const FlutterSecureStorage();
    final entries = (await secureStorage.readAll()).entries.toList();
    final removedKeys = <String>{};
    for (final entry in entries) {
      if (!entry.key.startsWith('$keyPrefix.') ||
          entry.key.startsWith('$keyPrefix.index.')) {
        continue;
      }
      final parsed = JsonFeedAutoPublishConfig.fromJson(
        _decodeConfig(entry.value),
      );
      if (parsed?.tagId == tagId) {
        removedKeys.add(entry.key);
        await secureStorage.delete(key: entry.key);
      }
    }
    if (removedKeys.isEmpty) return;
    await _pruneIndexEntries(secureStorage, entries, removedKeys);
  }

  /// Removes every auto-publish config and index for one sync account.
  ///
  /// Intended for account deletion and login-identity edits so old WebDAV
  /// credentials can never follow a new login or outlive a deleted account.
  static Future<void> removeForAccount(
    int accountId, {
    FlutterSecureStorage? storage,
  }) async {
    final secureStorage = storage ?? const FlutterSecureStorage();
    final prefix = '$keyPrefix.account-$accountId.';
    final indexKey = _indexKey(accountId);
    final entries = (await secureStorage.readAll()).entries.toList();
    for (final entry in entries) {
      if (entry.key.startsWith(prefix) || entry.key == indexKey) {
        await secureStorage.delete(key: entry.key);
      }
    }
  }

  static Future<void> _pruneIndexEntries(
    FlutterSecureStorage storage,
    List<MapEntry<String, String>> entries,
    Set<String> removedKeys,
  ) async {
    const indexPrefix = '$keyPrefix.index.';
    for (final entry in entries) {
      if (!entry.key.startsWith(indexPrefix)) continue;
      final keys = _decodeKeyList(entry.value);
      final remaining =
          keys.where((key) => !removedKeys.contains(key)).toList();
      if (remaining.length == keys.length) continue;
      if (remaining.isEmpty) {
        await storage.delete(key: entry.key);
      } else {
        await storage.write(key: entry.key, value: jsonEncode(remaining));
      }
    }
  }

  /// Publishes every due feed for [accountId] and returns per-outcome counts.
  ///
  /// [isStillActive] lets callers stop a pass if the active account or scope
  /// changes while a feed is being exported or uploaded.
  Future<JsonFeedAutoPublishRunResult> publishDue({
    required int? accountId,
    bool Function()? isStillActive,
  }) async {
    bool stale() => isStillActive != null && !isStillActive();
    if (stale()) return const JsonFeedAutoPublishRunResult();

    final configs = await _listForAccount(accountId);
    var published = 0;
    var unchanged = 0;
    var debounced = 0;
    var failed = 0;
    var removed = 0;
    final errors = <String>[];

    for (final listed in configs) {
      if (stale()) break;
      final key = listed.storageKey;
      if (_inFlight.contains(key)) {
        debounced++;
        continue;
      }
      final outcome = await _withLock(
        _accountPrefix(accountId),
        () => _publishOne(
          accountId: accountId,
          listed: listed,
          stale: stale,
          errors: errors,
        ),
      );
      switch (outcome) {
        case _PublishOutcome.published:
          published++;
          break;
        case _PublishOutcome.unchanged:
          unchanged++;
          break;
        case _PublishOutcome.debounced:
          debounced++;
          break;
        case _PublishOutcome.failed:
          failed++;
          break;
        case _PublishOutcome.removed:
          removed++;
          break;
      }
    }

    return JsonFeedAutoPublishRunResult(
      published: published,
      unchanged: unchanged,
      debounced: debounced,
      failed: failed,
      removed: removed,
      errors: errors,
    );
  }

  Future<_PublishOutcome> _publishOne({
    required int? accountId,
    required JsonFeedAutoPublishConfig listed,
    required bool Function() stale,
    required List<String> errors,
  }) async {
    final key = listed.storageKey;
    final config = await _readConfigByKey(key);
    if (config == null) return _PublishOutcome.removed;
    if (config.revision != listed.revision) return _PublishOutcome.debounced;

    final tag = await _tagRepository.getTagById(config.tagId);
    if (tag == null || (!tag.isBuiltIn && tag.accountId != accountId)) {
      await _deleteConfigKeys(accountId, [key]);
      return _PublishOutcome.removed;
    }
    if (accountId != null && config.accountIdentity != null) {
      String? currentIdentity;
      try {
        currentIdentity = await _accountIdentityLoader(accountId);
      } catch (_) {
        return _PublishOutcome.debounced;
      }
      if (currentIdentity != config.accountIdentity) {
        await _deleteConfigKeys(accountId, [key]);
        return _PublishOutcome.removed;
      }
    }

    final now = _clock();
    if (config.failureCount > 0 && config.lastAttemptAt != null) {
      final nextRetry =
          config.lastAttemptAt!.add(_delayForFailures(config.failureCount));
      if (now.isBefore(nextRetry)) return _PublishOutcome.debounced;
    }

    _inFlight.add(key);
    try {
      if (stale()) return _PublishOutcome.debounced;
      final feed = await _exportService.exportTagAsJsonFeed(
        tagId: config.tagId,
        accountId: accountId,
        limit: _feedLimit,
      );
      final hash = sha256.convert(utf8.encode(feed)).toString();
      if (hash == config.lastPublishedHash) return _PublishOutcome.unchanged;

      if (stale()) return _PublishOutcome.debounced;
      final current = await _readConfigByKey(key);
      if (current == null || current.revision != config.revision) {
        return _PublishOutcome.removed;
      }
      await _publicationService.publishTagFeed(
        feedJson: feed,
        directoryUrl: config.directoryUrl,
        fileName: config.fileName,
        username: config.username,
        password: config.password,
      );
      final latest = await _readConfigByKey(key);
      if (latest != null && latest.revision == config.revision) {
        await _writeConfig(latest.copyWith(
          lastPublishedHash: hash,
          lastPublishedAt: now,
          lastAttemptAt: now,
          failureCount: 0,
        ));
      }
      return _PublishOutcome.published;
    } catch (error) {
      errors.add('tag ${config.tagId}: $error');
      final latest = await _readConfigByKey(key);
      if (latest != null && latest.revision == config.revision) {
        await _writeConfig(latest.copyWith(
          lastAttemptAt: _clock(),
          failureCount: latest.failureCount + 1,
        ));
      }
      return _PublishOutcome.failed;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<T> _withLock<T>(String key, Future<T> Function() action) {
    final previous = _locks[key] ?? Future<void>.value();
    final gate = Completer<void>();
    final gateFuture = gate.future;
    _locks[key] = gateFuture;
    return previous.then((_) => action()).whenComplete(() {
      gate.complete();
      if (identical(_locks[key], gateFuture)) _locks.remove(key);
    });
  }

  Duration _delayForFailures(int failures) {
    final shift = (failures - 1).clamp(0, 10);
    final micros = _retryBaseDelay.inMicroseconds * (1 << shift);
    final capped = micros > _retryMaxDelay.inMicroseconds
        ? _retryMaxDelay.inMicroseconds
        : micros;
    return Duration(microseconds: capped);
  }

  /// Reads only this account's config records via its non-secret key index,
  /// instead of scanning every credential stored by the app.
  Future<List<JsonFeedAutoPublishConfig>> _listForAccount(
      int? accountId) async {
    final keys = await _readAccountIndex(accountId);
    final result = <JsonFeedAutoPublishConfig>[];
    for (final key in keys) {
      if (!key.startsWith('${_accountPrefix(accountId)}.')) continue;
      final config = await _readConfigByKey(key);
      if (config == null ||
          config.accountId != accountId ||
          config.storageKey != key) {
        continue;
      }
      result.add(config);
    }
    return result;
  }

  Future<List<String>> _readAccountIndex(int? accountId) async {
    final raw = await _storage.read(key: _indexKey(accountId));
    if (raw == null) return [];
    return _decodeKeyList(raw);
  }

  Future<void> _writeAccountIndex(int? accountId, List<String> keys) {
    if (keys.isEmpty) {
      return _storage.delete(key: _indexKey(accountId));
    }
    return _storage.write(key: _indexKey(accountId), value: jsonEncode(keys));
  }

  Future<void> _deleteConfigKeys(int? accountId, List<String> keys) async {
    if (keys.isEmpty) return;
    final removed = keys.toSet();
    for (final key in removed) {
      await _storage.delete(key: key);
    }
    final indexed = await _readAccountIndex(accountId);
    final remaining =
        indexed.where((key) => !removed.contains(key)).toList();
    if (remaining.length != indexed.length) {
      await _writeAccountIndex(accountId, remaining);
    }
  }

  Future<JsonFeedAutoPublishConfig?> _readConfigByKey(String key) async {
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    return JsonFeedAutoPublishConfig.fromJson(_decodeConfig(raw));
  }

  Future<void> _writeConfig(JsonFeedAutoPublishConfig config) {
    return _storage.write(
      key: config.storageKey,
      value: jsonEncode(config.toJson()),
    );
  }

  static Object? _decodeConfig(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static List<String> _decodeKeyList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [for (final key in decoded) if (key is String) key];
    } catch (_) {
      return [];
    }
  }
}
