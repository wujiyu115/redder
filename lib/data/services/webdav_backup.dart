import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/database/app_database.dart';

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
  static const _format = 1;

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
    if (decoded is! Map<String, dynamic> || decoded['format'] != _format) {
      throw const FormatException('Unsupported Reeder backup');
    }
    await _restoreTables(decoded['tables'], accountId);
  }

  Future<Map<String, dynamic>> _export(int? accountId) async {
    final db = AppDatabase.instance;
    final tables = <String, List<Map<String, dynamic>>>{};
    for (final table in _tables) {
      final columns = await _columns(db, table);
      if (columns.isEmpty) continue;
      final where = _scopeWhere(table, columns, accountId);
      final variables = _scopeVariables(table, columns, accountId);
      final rows = await db.customSelect(
        'SELECT * FROM "$table"${where.isEmpty ? '' : ' WHERE $where'}',
        variables: [for (final variable in variables) Variable(variable)],
      ).get();
      tables[table] = rows.map((row) => _jsonMap(row.data)).toList();
    }
    return {
      'format': _format,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'accountId': accountId,
      'tables': tables,
    };
  }

  Future<void> _restoreTables(Object? raw, int? accountId) async {
    if (raw is! Map) throw const FormatException('Backup tables are invalid');
    final db = AppDatabase.instance;
    await db.transaction(() async {
      for (final table in _tables.reversed) {
        final columns = await _columns(db, table);
        if (columns.isEmpty) continue;
        final where = _scopeWhere(table, columns, accountId);
        if (where.isNotEmpty) {
          await db.customStatement('DELETE FROM "$table" WHERE $where',
              _scopeVariables(table, columns, accountId));
        }
      }
      for (final table in _tables) {
        final rows = raw[table];
        if (rows is! List) continue;
        for (final item in rows) {
          if (item is! Map) {
            throw const FormatException('Backup row is invalid');
          }
          final row = <String, dynamic>{
            for (final entry in item.entries)
              if (entry.key is String) entry.key as String: entry.value,
          };
          final columns = (await _columns(db, table))
              .where(row.containsKey)
              .toList(growable: false);
          if (columns.isEmpty) continue;
          final marks = List.filled(columns.length, '?').join(', ');
          await db.customStatement(
            'INSERT OR REPLACE INTO "$table" (${columns.map((c) => '"$c"').join(', ')}) VALUES ($marks)',
            [for (final column in columns) row[column]],
          );
        }
      }
    });
  }

  Future<List<String>> _columns(AppDatabase db, String table) async {
    final rows = await db.customSelect('PRAGMA table_info("$table")').get();
    return [for (final row in rows) row.read<String>('name')];
  }

  String _scopeWhere(String table, List<String> columns, int? accountId) {
    if (columns.contains('account_id')) {
      return accountId == null ? 'account_id IS NULL' : 'account_id = ?';
    }
    if (columns.contains('scope')) return 'scope = ?';
    if (table == 'app_settings_table') return '';
    if (table == 'article_cache' ||
        table == 'favorite_dates' ||
        table == 'listening_positions' ||
        table == 'queued_episodes') {
      return 'article_id IN (SELECT id FROM feed_items WHERE ${accountId == null ? 'account_id IS NULL' : 'account_id = ?'})';
    }
    if (table == 'pruned_articles') {
      return 'feed_id IN (SELECT id FROM feeds WHERE ${accountId == null ? 'account_id IS NULL' : 'account_id = ?'})';
    }
    return '';
  }

  List<Object?> _scopeVariables(
      String table, List<String> columns, int? accountId) {
    if (accountId == null && columns.contains('account_id')) return [];
    if (columns.contains('account_id') ||
        columns.contains('scope') ||
        table == 'article_cache' ||
        table == 'favorite_dates' ||
        table == 'listening_positions' ||
        table == 'queued_episodes' ||
        table == 'pruned_articles') {
      return [accountId ?? 0];
    }
    return [];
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
