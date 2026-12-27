import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/webdav_backup.dart';
import 'package:reeder/features/article_detail/narration_queue.dart';
import 'package:reeder/features/article_detail/speech_voice.dart';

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
  const config = WebDavConfig(url: 'https://dav.example.com/Reeder');
  late AppDatabase db;
  late _RecordingAdapter adapter;
  late WebDavBackupService service;

  Future<void> seed(int id, {String? user}) async {
    await db.customStatement(
        'INSERT INTO sync_accounts(id, service_type, username, created_at) VALUES (?,1,?,1)',
        [id, user]);
    await db.customStatement(
        'INSERT INTO feeds(id, title, feed_url, account_id, created_at, updated_at) VALUES (?,?,?,?,1,1)',
        [id, 'Account $id', 'https://feed.test/$id', id]);
    await db.customStatement(
        'INSERT INTO feed_items(id,feed_id,title,url,account_id,published_at,fetched_at,created_at,is_starred) VALUES (?,?,?,?,?,1,1,1,1)',
        [id, id, 'Item $id', 'https://item.test/$id', id]);
    await db.customStatement(
        'INSERT INTO podcast_preferences(feed_id,speed) VALUES (?,1.5)', [id]);
    await db.customStatement(
        'INSERT INTO reading_hourly(scope,hour,read_ms) VALUES (?,12,30000)',
        [id]);
    await db.customStatement(
        'INSERT INTO reading_usage(scope,article_id,read_ms,fraction) VALUES (?,?,30000,0.6)',
        [id, id]);
    await db.customStatement(
        'INSERT INTO scroll_positions(id,account_id,timeline_id,last_item_id,saved_at) VALUES (?,?,?,?,1)',
        [id, id, '$id/feed_$id/newest/false/any/false', id]);
    await db.customStatement(
        'INSERT INTO home_entries(id,scope,name) VALUES (?,?,?)',
        [id, id, 'pin:feed_$id']);
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    adapter = _RecordingAdapter();
    service = WebDavBackupService(dio: Dio()..httpClientAdapter = adapter);
    await seed(4, user: 'private-login');
    await seed(5, user: 'different-login');
    await db.customStatement(
        'INSERT INTO app_settings_table(id,theme_mode_index) VALUES (0,2)');
  });
  tearDown(() => AppDatabase.shutdown());

  Future<Map<String, dynamic>> export(int? id) async {
    await service.backup(config: config, accountId: id);
    return jsonDecode(adapter.body) as Map<String, dynamic>;
  }

  Future<void> restore(Map<String, dynamic> data, int? id) {
    adapter.response = jsonEncode(data);
    return service.restore(config: config, accountId: id);
  }

  Future<Map<String, dynamic>> snapshot() async => {
        for (final table in [
          'feeds',
          'feed_items',
          'home_entries',
          'scroll_positions',
          'podcast_preferences',
          'favorite_dates',
          'reading_usage',
          'reading_hourly',
          'usage_totals',
          'excerpts',
          'app_settings_table'
        ])
          table: (await db
                  .customSelect('SELECT * FROM $table ORDER BY 1, 2')
                  .get())
              .map((r) => r.data)
              .toList(),
      };

  test('backup uploads only the selected account and excludes credentials',
      () async {
    await service.backup(
        config: const WebDavConfig(
            url: 'https://dav.example.com/Reeder',
            username: 'alice',
            password: 'secret'),
        accountId: 4);
    final payload = jsonDecode(adapter.body) as Map<String, dynamic>;
    final tables = payload['tables'];
    expect(tables['feeds'].single['title'], 'Account 4');
    expect(tables['podcast_preferences'].single['feed_id'], 4);
    expect(tables, isNot(contains('app_settings_table')));
    expect(adapter.body, isNot(contains('secret')));
    expect(adapter.body, isNot(contains('private-login')));
    for (final table in ['reading_hourly', 'reading_usage']) {
      expect(tables[table].single['scope'], 4);
      await db.customStatement('DELETE FROM $table WHERE scope=4');
    }
    await (db.update(db.feeds)..where((row) => row.accountId.equals(4)))
        .write(const FeedsCompanion(title: Value('Changed locally')));
    await restore(payload, 4);
    for (final table in ['reading_hourly', 'reading_usage']) {
      final restored =
          await db.customSelect('SELECT * FROM $table ORDER BY scope').get();
      expect(restored.map((row) => row.read<int>('scope')), [4, 5]);
    }
    expect((await db.select(db.feeds).get()).map((row) => row.title),
        unorderedEquals(['Account 4', 'Account 5']));
    expect((await db.customSelect('SELECT * FROM favorite_dates').get()),
        hasLength(2));
  });

  test(
      'a different login, even reusing the same account number, cannot restore v2',
      () async {
    final data = await export(4);
    await db
        .customStatement("UPDATE sync_accounts SET username='new' WHERE id=4");
    final before = await snapshot();
    for (final target in [4, 5, null]) {
      await expectLater(restore(data, target), throwsFormatException);
    }
    expect(await snapshot(), before);
  });

  test('OAuth requires the original login and secure storage binding',
      () async {
    await db.customStatement(
        'UPDATE sync_accounts SET service_type=2, username=NULL');
    final data = await export(4);
    await db.customStatement("UPDATE feeds SET title='changed' WHERE id=4");
    await restore(data, 4);
    expect(
        (await db
                .customSelect('SELECT title FROM feeds WHERE id=4')
                .getSingle())
            .data['title'],
        'Account 4');
    final before = await snapshot();
    await expectLater(restore(data, 5), throwsFormatException);
    await db
        .customStatement('UPDATE sync_accounts SET created_at=2 WHERE id=4');
    await expectLater(restore(data, 4), throwsFormatException);
    await db
        .customStatement('UPDATE sync_accounts SET created_at=1 WHERE id=4');
    FlutterSecureStorage.setMockInitialValues({});
    // Device B can have the same local number, service, creation time and public feeds.
    await expectLater(restore(data, 4), throwsFormatException);
    final second = await export(4);
    expect(second['identity'], isNot(data['identity']));
    await expectLater(restore(data, 4), throwsFormatException);
    expect(await snapshot(), before);
  });

  test('v1 cloud data is rejected even for identical account numbers and URLs',
      () async {
    final data = await export(4);
    data['format'] = 1;
    data.remove('identity');
    data.remove('builtInTags');
    data['tables']['app_settings_table'] =
        (await export(null))['tables']['app_settings_table'];
    final before = await snapshot();
    for (final target in [4, 5, null]) {
      await expectLater(restore(data, target), throwsFormatException);
    }
    expect(await snapshot(), before);
  });

  test('local settings restore only into local mode including pre-v39 backups',
      () async {
    final data = await export(null);
    for (final schema in [39, 38, 35]) {
      if (schema == 38) {
        data['format'] = 1;
        data.remove('identity');
        data.remove('builtInTags');
        data['tables'].remove('reading_usage');
        data['tables'].remove('reading_hourly');
      }
      if (schema == 35) {
        (data['tables']['app_settings_table'].single as Map).removeWhere(
            (key, _) => key == 'reading_layout' || key.startsWith('swipe_'));
      }
      await db
          .customStatement('UPDATE app_settings_table SET theme_mode_index=1');
      await expectLater(restore(data, 4), throwsFormatException);
      await restore(data, null);
      final settings =
          await db.customSelect('SELECT * FROM app_settings_table').getSingle();
      expect(settings.data['theme_mode_index'], 2);
      expect(settings.data['swipe_left_long_action'], 'none');
      expect((await db.customSelect('SELECT * FROM reading_usage').get()),
          hasLength(2));
    }
  });

  test('narration preferences and numeric queue entries restore together',
      () async {
    final prefs = VoicePreferences(4)..speed = 1.3;
    prefs.favorites.add('test');
    await prefs.save();
    await NarrationQueue.add(4, 4);
    final data = await export(4);
    await db.customStatement(
        "DELETE FROM home_entries WHERE name LIKE 'narration:%'");
    await restore(data, 4);
    expect((await VoicePreferences.load(4)).speed, 1.3);
    expect(await NarrationQueue.list(4), [4]);
    final entries = data['tables']['home_entries'] as List;
    final row = entries.singleWhere((r) => r['name'] == 'narration:4');
    for (final invalid in ['narration:5', 'narration:{"speed":1}']) {
      row['name'] = invalid;
      await expectLater(restore(data, 4), throwsFormatException);
    }
  });

  test('detached history survives without linking to a different account',
      () async {
    await db.customStatement(
        "INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms) VALUES (4,92,'title','source','url','quote','','',1,123)");
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES (4,93,'2026-01-01',5000)");
    await db.customStatement(
        "UPDATE scroll_positions SET last_item_id=92,timeline_id='4/feed_93/newest/false/any/false' WHERE account_id=4");
    final data = await export(4);
    final before = await snapshot();
    await db.customStatement('DELETE FROM excerpts');
    await db.customStatement('DELETE FROM usage_totals');
    await db.customStatement('DELETE FROM scroll_positions WHERE account_id=4');
    await restore(data, 4);
    expect(await snapshot(), before);
    for (final (table, key) in [
      ('excerpts', 'article_id'),
      ('usage_totals', 'feed_id'),
      ('scroll_positions', 'last_item_id')
    ]) {
      final row = data['tables'][table].single;
      final original = row[key];
      row[key] = 5;
      await expectLater(restore(data, 4), throwsFormatException);
      expect(await snapshot(), before);
      row[key] = original;
    }
  });

  test(
      'malformed ownership and foreign references cannot change either account',
      () async {
    final data = await export(4);
    final before = await snapshot();
    for (final (table, field, value) in [
      ('feeds', 'account_id', 5),
      ('feeds', 'account_id', 4.0),
      ('feeds', 'folder_id', 99),
      ('feed_items', 'feed_id', 5),
      ('favorite_dates', 'article_id', 5),
      ('podcast_preferences', 'feed_id', 5),
      ('reading_usage', 'scope', 5),
      ('reading_usage', 'article_id', 5),
      ('home_entries', 'name', 'pin:feed_5'),
      ('scroll_positions', 'last_item_id', 5),
      ('scroll_positions', 'timeline_id', '5/feed_4/newest/false/any/false'),
      ('scroll_positions', 'timeline_id', '4/feed_5/newest/false/any/false'),
    ]) {
      final row = data['tables'][table].single;
      final original = row[field];
      row[field] = value;
      await expectLater(restore(data, 4), throwsFormatException,
          reason: '$table.$field');
      expect(await snapshot(), before);
      row[field] = original;
    }
    data['tables'].remove('feeds');
    await expectLater(restore(data, 4), throwsFormatException);
    expect(await snapshot(), before);
  });

  test(
      'a stale pin owned by another scope cannot be removed by deletion triggers',
      () async {
    final data = await export(4);
    await db.customStatement(
        "INSERT INTO home_entries(scope,name) VALUES (5,'pin:feed_4')");
    final before = await snapshot();
    await expectLater(restore(data, 4), throwsFormatException);
    expect(await snapshot(), before);
  });

  test('starred article insert cannot overwrite an orphan favorite date',
      () async {
    final data = await export(4);
    await db.customStatement('DELETE FROM feed_items WHERE id=4');
    await db.customStatement('INSERT INTO favorite_dates VALUES (4,42)');
    final before = await snapshot();
    await expectLater(
        restore(data, 4),
        throwsA(isA<FormatException>().having((e) => e.message, 'reason',
            contains('conflict in favorite_dates'))));
    expect(await snapshot(), before);
  });

  test('a timeline unique key owned by another login aborts restore', () async {
    final data = await export(4);
    await db.customStatement('DELETE FROM scroll_positions WHERE account_id=4');
    await db.customStatement(
        "UPDATE scroll_positions SET timeline_id='4/feed_4/newest/false/any/false' WHERE account_id=5");
    final before = await snapshot();
    await expectLater(
        restore(data, 4),
        throwsA(isA<FormatException>().having((e) => e.message, 'reason',
            contains('conflict in scroll_positions'))));
    expect(await snapshot(), before);
  });

  test('late primary and unique key conflicts roll back all earlier changes',
      () async {
    final data = await export(4);
    await db.customStatement("UPDATE feeds SET title='local' WHERE id=4");
    final before = await snapshot();
    final rows = data['tables']['home_entries'];
    for (final id in [5, 6]) {
      rows.add(
          {...rows.first as Map, 'id': id, if (id == 5) 'name': 'another'});
      await expectLater(
          restore(data, 4),
          throwsA(isA<FormatException>().having((e) => e.message, 'reason',
              contains('conflict in home_entries'))));
      expect(await snapshot(), before);
      rows.removeLast();
    }
  });
}
