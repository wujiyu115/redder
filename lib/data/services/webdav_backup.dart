import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/database/app_database.dart';
import '../models/search_options.dart';
import 'sync/sync_models.dart';
import 'webdav_backup_tags.dart';

class WebDavConfig {
  const WebDavConfig(
      {required this.url, this.username = '', this.password = ''});

  final String url;
  final String username;
  final String password;

  Uri get baseUri => Uri.parse(url.endsWith('/') ? url : '$url/');
  bool get isValid => baseUri.hasScheme && baseUri.host.isNotEmpty;
}

class WebDavBackupService {
  WebDavBackupService({Dio? dio, FlutterSecureStorage? storage})
      : _dio = dio ?? Dio(),
        _storage = storage ?? const FlutterSecureStorage();

  static const _urlKey = 'webdav.url';
  static const _usernameKey = 'webdav.username';
  static const _passwordKey = 'webdav.password';
  static const _fileName = 'reeder-backup.json';
  static const _format = 2;

  // Cache and playback downloads are intentionally excluded. They are
  // reproducible files, while these tables hold user data and reading state.
  static const _tables = <String>[
    'app_settings_table',
    'feeds',
    'folders',
    'tags',
    'tagged_items',
    'filters',
    'feed_items',
    'scroll_positions',
    'reading_positions',
    'reading_history',
    'listening_positions',
    'queued_episodes',
    'podcast_preferences',
    'excerpts',
    'usage_totals',
    'reading_usage',
    'reading_hourly',
    'favorite_dates',
    'article_cache',
    'pruned_articles',
    'home_entries',
    'remote_id_mappings',
  ];

  final Dio _dio;
  final FlutterSecureStorage _storage;

  Future<WebDavConfig> loadConfig() async => WebDavConfig(
        url: await _storage.read(key: _urlKey) ?? '',
        username: await _storage.read(key: _usernameKey) ?? '',
        password: await _storage.read(key: _passwordKey) ?? '',
      );

  Future<void> saveConfig(WebDavConfig config) async {
    await _storage.write(key: _urlKey, value: config.url.trim());
    await _storage.write(key: _usernameKey, value: config.username);
    await _storage.write(key: _passwordKey, value: config.password);
  }

  Future<void> backup({required WebDavConfig config, int? accountId}) async {
    _validate(config);
    final payload = await _export(accountId);
    final uri = _backupUri(config);
    await _put(uri, utf8.encode(jsonEncode(payload)), config);
  }

  Future<void> restore({required WebDavConfig config, int? accountId}) async {
    _validate(config);
    final response = await _dio.getUri<List<int>>(
      _backupUri(config),
      options: Options(
        responseType: ResponseType.bytes,
        headers: _headers(config),
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    if (response.data == null) {
      throw const FormatException('Empty WebDAV backup');
    }
    final decoded = jsonDecode(utf8.decode(response.data!));
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] is! int ||
        ![1, _format].contains(decoded['format']) ||
        !decoded.containsKey('accountId') ||
        decoded['accountId'] is! int?) {
      throw const FormatException('Unsupported Reeder backup');
    }
    final db = AppDatabase.instance;
    await db.transaction(() async {
      final source = decoded['accountId'] as int?;
      final legacy = decoded['format'] == 1;
      if ((source != null && source <= 0) ||
          (source == null) != (accountId == null) ||
          (legacy && source != null) ||
          (!legacy && decoded['identity'] != await _identity(db, accountId))) {
        throw const FormatException(
            'Backup is unbound or belongs to a different account');
      }
      await _restoreTables(db, decoded['tables'], source, accountId,
          builtInTags: decoded['builtInTags'], legacy: legacy);
      await db.customStatement('''
        UPDATE tags SET item_count = (
          SELECT COUNT(*) FROM tagged_items WHERE tag_id = tags.id
        ) WHERE is_built_in = 1
      ''');
    });
  }

  // Use the same service, server and login tuple as reading position sync.
  Future<String> _identity(AppDatabase db, int? accountId,
      {bool create = false}) async {
    if (accountId == null) return 'local';
    final account = await (db.select(db.syncAccounts)
          ..where((a) => a.id.equals(accountId)))
        .getSingleOrNull();
    if (accountId <= 0 ||
        account == null ||
        account.serviceType < 0 ||
        account.serviceType >= SyncServiceType.values.length) {
      throw const FormatException('Unknown backup account');
    }
    final type = SyncServiceType.values[account.serviceType];
    final server = account.serverUrl?.trim() ?? '';
    final user = account.username?.trim() ?? '';
    final uri = Uri.tryParse(server);
    if (type.requiresServerUrl &&
        (uri == null ||
            uri.host.isEmpty ||
            !['http', 'https'].contains(uri.scheme))) {
      throw const FormatException('Invalid backup account server');
    }
    final login = <Object>[type.index, server, user];
    if (type == SyncServiceType.local || user.isEmpty) {
      // OAuth may not expose a username. Bind such backups to this login only.
      final key =
          'webdav.backup.$accountId.${account.createdAt.millisecondsSinceEpoch}.${type.index}';
      var token = await _storage.read(key: key);
      if (token == null && create) {
        final random = Random.secure();
        token = base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
        await _storage.write(key: key, value: token);
      }
      if (token == null || token.isEmpty) {
        throw const FormatException('No secure binding for this backup login');
      }
      login.addAll([key, token]);
    }
    return sha256.convert(utf8.encode(jsonEncode(login))).toString();
  }

  Future<Map<String, dynamic>> _export(int? accountId) {
    final db = AppDatabase.instance;
    return db.transaction(() async {
      final identity = await _identity(db, accountId, create: true);
      final tables = <String, List<Map<String, dynamic>>>{};
      for (final table in _tables) {
        if (table == 'app_settings_table' && accountId != null) continue;
        final columns = await _columns(db, table);
        final where = _scopeWhere(table, columns, accountId);
        final rows = await db.customSelect(
          'SELECT * FROM "$table" WHERE $where',
          variables: [if (where.contains('?')) Variable(accountId ?? 0)],
        ).get();
        tables[table] = rows.map((row) => _jsonMap(row.data)).toList();
      }
      return {
        'format': _format,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'accountId': accountId,
        'identity': identity,
        'builtInTags': await backupBuiltInTags(db),
        'tables': tables,
      };
    });
  }

  Future<void> _restoreTables(
      AppDatabase db, Object? raw, int? source, int? target,
      {required Object? builtInTags, required bool legacy}) async {
    const invalid = FormatException('Invalid or incomplete backup tables');
    if (raw is! Map<String, dynamic> || !raw.keys.every(_tables.contains)) {
      throw invalid;
    }
    final builtInIds =
        await restoreBuiltInTags(db, raw, builtInTags, legacy: legacy);
    if (legacy &&
        !raw.containsKey('reading_usage') &&
        !raw.containsKey('reading_hourly')) {
      // v38 predates the two reading statistics tables.
      raw['reading_usage'] = [];
      raw['reading_hourly'] = [];
    }
    final columns = <String, List<String>>{};
    final ids = <String, Set<int>>{};
    for (final table in _tables) {
      if (table == 'app_settings_table' && target != null) continue;
      final names = columns[table] = await _columns(db, table);
      final rows = raw[table];
      if (names.isEmpty || rows is! List) throw invalid;
      final keys = ids[table] = <int>{};
      for (final row in rows) {
        if (row is! Map<String, dynamic>) throw invalid;
        if (legacy && table == 'app_settings_table') {
          row.putIfAbsent('reading_layout', () => null);
          row.putIfAbsent('swipe_left_action', () => 'toggle_read');
          row.putIfAbsent('swipe_right_action', () => 'toggle_star');
          row.putIfAbsent('swipe_left_long_action', () => 'none');
          row.putIfAbsent('swipe_right_long_action', () => 'none');
        }
        if (table == 'tags' && row['is_built_in'] != 0) throw invalid;
        if (row.length != names.length ||
            !names.every(row.containsKey) ||
            row.values.any((v) => v != null && v is! String && v is! num)) {
          throw invalid;
        }
        if (names.contains('id')) {
          final id = row['id'];
          if (id is! int ||
              (table == 'app_settings_table' ? id != 0 : id <= 0) ||
              !keys.add(id)) {
            throw invalid;
          }
        }
        if (names.contains('account_id')) {
          if (row['account_id'] is! int? || row['account_id'] != source) {
            throw invalid;
          }
          row['account_id'] = target;
        }
        if (names.contains('scope')) {
          if (row['scope'] is! int || row['scope'] != (source ?? 0)) {
            throw invalid;
          }
          row['scope'] = target ?? 0;
        }
      }
    }
    if (ids['tags']!.intersection(builtInIds).isNotEmpty) throw invalid;
    ids['tags']!.addAll(builtInIds);
    final detached = {'feeds': <int>{}, 'feed_items': <int>{}};
    for (final table in columns.keys) {
      for (final row in raw[table]) {
        _checkLinks(table, row, ids, source, target, detached);
      }
    }
    // Historical references may outlive their parent, but may never point
    // into another account on the receiving device.
    for (final entry in detached.entries) {
      if (entry.value.isEmpty) continue;
      final foreign = await db.customSelect(
          'SELECT id FROM ${entry.key} WHERE account_id IS NOT ?',
          variables: [Variable<int>(target)]).get();
      if (foreign.any((row) => entry.value.contains(row.data['id']))) {
        throw invalid;
      }
    }

    Future<void> clear(String table) {
      final where = _scopeWhere(table, columns[table]!, target);
      return db.customStatement('DELETE FROM "$table" WHERE $where',
          [if (where.contains('?')) target ?? 0]);
    }

    // Insert triggers can replace dates and remove pruned URLs before the
    // normal conflict check. Never attach an orphan to a newly inserted ID.
    for (final (table, column, parent) in [
      ('favorite_dates', 'article_id', 'feed_items'),
      ('pruned_articles', 'feed_id', 'feeds'),
    ]) {
      final detached = await db
          .customSelect(
              'SELECT DISTINCT $column FROM $table WHERE $column NOT IN (SELECT id FROM $parent)')
          .get();
      if (detached.any((row) => ids[parent]!.contains(row.data[column]))) {
        throw FormatException('Backup ID conflict in $table');
      }
    }

    // The unpin triggers delete by name alone. Abort if they touch another scope.
    Future<int> otherPins() async => (await db.customSelect(
            "SELECT COUNT(*) AS n FROM home_entries WHERE scope <> ? AND name LIKE 'pin:%'",
            variables: [Variable(target ?? 0)]).getSingle())
        .read<int>('n');
    final pins = await otherPins();
    for (final table in columns.keys.toList().reversed) {
      await clear(table);
    }
    if (await otherPins() != pins) {
      throw const FormatException('Backup pin conflict');
    }
    for (final entry in columns.entries) {
      final table = entry.key;
      final names = entry.value;
      // Inserting a starred item creates a temporary favorite date by trigger.
      if (table == 'favorite_dates') await clear(table);
      final marks = List.filled(names.length, '?').join(', ');
      final sql =
          'INSERT INTO "$table" (${names.map((c) => '"$c"').join(', ')}) '
          'VALUES ($marks) ON CONFLICT DO NOTHING';
      for (final row in raw[table]) {
        final count = await db.customUpdate(sql, variables: [
          for (final name in names) Variable(row[name]),
        ]);
        if (count != 1) {
          throw FormatException(
              'Backup ID or unique key conflict in $table. No changes saved.');
        }
      }
    }
  }

  void _checkLinks(
      String table,
      Map<String, dynamic> row,
      Map<String, Set<int>> ids,
      int? source,
      int? target,
      Map<String, Set<int>> detached) {
    const invalid = FormatException('Backup references an unrelated record');
    void require(String parent, Object? id) {
      if (id is! int || id <= 0) throw invalid;
      if (ids[parent]?.contains(id) == true) return;
      if (table == 'excerpts' && parent == 'feed_items' ||
          table == 'usage_totals' && parent == 'feeds' ||
          table == 'scroll_positions' && detached.containsKey(parent)) {
        detached[parent]!.add(id);
        return;
      }
      throw invalid;
    }

    for (final key in ['article_id', 'item_id', 'last_item_id']) {
      if (row.containsKey(key) && (key != 'last_item_id' || row[key] != null)) {
        require('feed_items', row[key]);
      }
    }
    if (row.containsKey('feed_id')) require('feeds', row['feed_id']);
    if (row.containsKey('tag_id')) require('tags', row['tag_id']);
    if (row['folder_id'] != null) require('folders', row['folder_id']);
    if (table == 'remote_id_mappings') {
      final parent = const {
        'article': 'feed_items',
        'feed': 'feeds',
        'folder': 'folders'
      }[row['local_type']];
      if (parent == null || source == null) throw invalid;
      require(parent, row['local_id']);
    }
    if (row['saved_search'] != null) {
      final saved = row['saved_search'];
      if (saved is! String) throw invalid;
      final options = SavedSearch.decode(saved).options;
      if (options.feedId != null) require('feeds', options.feedId);
      if (options.folderId != null) require('folders', options.folderId);
      if (options.tagId != null) require('tags', options.tagId);
    }
    void list(String name) {
      for (final type in ['feed', 'folder', 'filter', 'tag']) {
        if (name.startsWith('${type}_')) {
          require('${type}s', int.tryParse(name.substring(type.length + 1)));
        }
      }
    }

    if (table == 'scroll_positions') {
      final key = row['timeline_id'];
      if (key is! String) throw invalid;
      final parts = key.split('/');
      if (parts.length != 6 ||
          parts.first != '${source ?? 0}' ||
          parts[1].isEmpty) {
        throw invalid;
      }
      list(parts[1]);
      parts[0] = '${target ?? 0}';
      row['timeline_id'] = parts.join('/');
    }
    if (table == 'home_entries') {
      final name = row['name'];
      if (name is! String) throw invalid;
      if (name.startsWith('pin:')) list(name.substring(4));
      if (name.startsWith('narration:{')) {
        final prefs = jsonDecode(name.substring('narration:'.length));
        if (prefs is! Map ||
            prefs['online'] is! bool ||
            prefs['speed'] is! num ||
            prefs['favorites'] is! List ||
            prefs['choices'] is! Map ||
            (prefs['favorites'] as List).any((v) => v is! String) ||
            (prefs['choices'] as Map).values.any((v) => v is! String)) {
          throw invalid;
        }
        return;
      }
      final parts = name.split(':');
      final parent = const {
        'narration': 'feed_items',
        'dupfold': 'feed_items',
        'mixed': 'feed_items',
        'review': 'excerpts',
        'filter_action': 'filters'
      }[parts.first];
      if (parent != null) {
        if (parts.length < 2) throw invalid;
        require(parent,
            int.tryParse(parts.first == 'mixed' ? parts.last : parts[1]));
      }
      if (parts.first == 'filter_action') {
        if (parts.length != 3) throw invalid;
        final action = jsonDecode(utf8.decode(base64.decode(parts.last)));
        if (action is! Map || action['tagIds'] is! List) throw invalid;
        for (final id in action['tagIds']) {
          require('tags', id);
        }
      }
      if (name.startsWith('mute:source:')) {
        require('feeds', int.tryParse(parts[2]));
      }
    }
  }

  Future<List<String>> _columns(AppDatabase db, String table) async {
    final rows = await db.customSelect('PRAGMA table_info("$table")').get();
    return [for (final row in rows) row.read<String>('name')];
  }

  String _scopeWhere(String table, List<String> columns, int? accountId) {
    if (table == 'tags') {
      return accountId == null
          ? 'account_id IS NULL AND is_built_in = 0'
          : 'account_id = ? AND is_built_in = 0';
    }
    if (columns.contains('account_id')) {
      return accountId == null ? 'account_id IS NULL' : 'account_id = ?';
    }
    if (columns.contains('scope')) return 'scope = ?';
    if (table == 'app_settings_table') return 'id = 0';
    if (table == 'reading_history' ||
        table == 'reading_positions' ||
        table == 'article_cache' ||
        table == 'favorite_dates' ||
        table == 'listening_positions' ||
        table == 'queued_episodes') {
      return 'article_id IN (SELECT id FROM feed_items WHERE ${accountId == null ? 'account_id IS NULL' : 'account_id = ?'})';
    }
    if (table == 'pruned_articles' || table == 'podcast_preferences') {
      return 'feed_id IN (SELECT id FROM feeds WHERE ${accountId == null ? 'account_id IS NULL' : 'account_id = ?'})';
    }
    throw StateError('Unknown backup table: $table');
  }

  Map<String, dynamic> _jsonMap(Map<String, dynamic> row) => {
        for (final entry in row.entries) entry.key: _jsonValue(entry.value),
      };

  dynamic _jsonValue(dynamic value) {
    if (value is Uint8List) return base64Encode(value);
    if (value is DateTime) return value.toUtc().toIso8601String();
    return value;
  }

  Uri _backupUri(WebDavConfig config) => config.baseUri.resolve(_fileName);

  Future<void> _put(Uri uri, List<int> bytes, WebDavConfig config) async {
    await _dio.putUri<void>(
      uri,
      data: Uint8List.fromList(bytes),
      options: Options(
        headers: {
          ..._headers(config),
          Headers.contentLengthHeader: bytes.length
        },
        contentType: Headers.jsonContentType,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
  }

  Map<String, String> _headers(WebDavConfig config) => {
        if (config.username.isNotEmpty || config.password.isNotEmpty)
          HttpHeaders.authorizationHeader:
              'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
      };

  void _validate(WebDavConfig config) {
    if (!config.isValid) throw const FormatException('Invalid WebDAV URL');
    if (config.baseUri.scheme != 'https' &&
        !const bool.fromEnvironment('dart.vm.product')) {
      // HTTP remains useful for a local NAS during development.
    }
  }
}
