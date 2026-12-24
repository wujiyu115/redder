import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/webdav_backup.dart';

class _RecordingAdapter implements HttpClientAdapter {
  String body = '';
  String response = '';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    body = requestStream == null
        ? ''
        : await utf8.decoder.bind(requestStream).join();
    return ResponseBody.fromString(response, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() async => AppDatabase.initializeForTesting());
  tearDown(() => AppDatabase.shutdown());

  test('backup uploads only the selected account and excludes credentials',
      () async {
    final db = AppDatabase.instance;
    final now = DateTime(2026, 12, 20);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Account 4',
        feedUrl: 'https://account.test',
        accountId: const Value(4),
        createdAt: now,
        updatedAt: now));
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Account 5',
        feedUrl: 'https://other.test',
        accountId: const Value(5),
        createdAt: now,
        updatedAt: now));

    for (final scope in [4, 5]) {
      await db.customStatement(
          'INSERT INTO reading_hourly(scope,hour,read_ms) VALUES (?,12,30000)',
          [scope]);
      await db.customStatement(
          'INSERT INTO reading_usage(scope,article_id,read_ms,fraction) VALUES (?,?,30000,0.6)',
          [scope, scope]);
    }
    final adapter = _RecordingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    await WebDavBackupService(dio: dio).backup(
      config: const WebDavConfig(
          url: 'https://dav.example.com/Reeder',
          username: 'alice',
          password: 'secret'),
      accountId: 4,
    );

    final payload = jsonDecode(adapter.body) as Map<String, dynamic>;
    final feeds = payload['tables']['feeds'] as List<dynamic>;
    expect(feeds, hasLength(1));
    expect(feeds.single['title'], 'Account 4');
    expect(adapter.body, isNot(contains('secret')));
    for (final table in ['reading_hourly', 'reading_usage']) {
      expect((payload['tables'][table] as List).single['scope'], 4);
      await db.customStatement('DELETE FROM $table WHERE scope=4');
    }

    adapter.response = adapter.body;
    await (db.update(db.feeds)..where((row) => row.accountId.equals(4)))
        .write(const FeedsCompanion(title: Value('Changed locally')));
    await WebDavBackupService(dio: dio).restore(
      config: const WebDavConfig(url: 'https://dav.example.com/Reeder'),
      accountId: 4,
    );
    for (final table in ['reading_hourly', 'reading_usage']) {
      final restored =
          await db.customSelect('SELECT * FROM $table ORDER BY scope').get();
      expect(restored.map((row) => row.read<int>('scope')), [4, 5]);
    }
    expect(
        (await (db.select(db.feeds)..where((row) => row.accountId.equals(4)))
                .get())
            .single
            .title,
        'Account 4');
  });
}
