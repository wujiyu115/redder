import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/webdav_backup.dart';

void main() {
  const config = WebDavConfig(url: 'https://dav.example.org');
  late AppDatabase db;
  late WebDavBackupService service;
  late Map<String, dynamic> payload;
  int? owner;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.method == 'PUT') {
        payload = jsonDecode(utf8.decode(request.data as List<int>));
      }
      handler.resolve(Response(
        requestOptions: request,
        statusCode: 200,
        data: request.method == 'GET' ? utf8.encode(jsonEncode(payload)) : null,
      ));
    }));
    service = WebDavBackupService(dio: dio);
    await TagRepository().initializeBuiltInTags();
  });
  tearDown(AppDatabase.shutdown);

  Future<void> seed(int id, int? account) async {
    if (account != null) {
      await db.customStatement(
          'INSERT INTO sync_accounts(id,service_type,username,created_at) VALUES (?,1,?,1)',
          [account, 'user$id']);
    }
    await db.customStatement(
        'INSERT INTO feeds(id,title,feed_url,account_id,created_at,updated_at) VALUES (?,?,?,?,1,1)',
        [id, 'Feed', 'https://example.org/$id', account]);
    await db.customStatement(
        'INSERT INTO feed_items(id,feed_id,title,url,account_id,published_at,fetched_at,created_at) VALUES (?,?,?,?,?,1,1,1)',
        [id, id, 'News', 'https://example.org/$id/a', account]);
    await db.customStatement(
        "INSERT INTO tagged_items(id,tag_id,item_id,account_id,tagged_at) SELECT ?,id,?,?,1 FROM tags WHERE name='Later'",
        [id, id, account]);
  }

  for (final legacy in [false, true]) {
    test(
        'restore ${legacy ? 'legacy local' : 'cloud'} Later by name without changing other accounts',
        () async {
      owner = legacy ? null : 1;
      await seed(1, owner);
      await seed(2, 2);
      await service.backup(config: config, accountId: owner);
      final tables = payload['tables'] as Map;
      expect(tables['tags'], isEmpty);
      if (legacy) {
        payload['format'] = 1;
        payload.remove('builtInTags');
        payload.remove('identity');
        tables['tags'] = (await db.customSelect('SELECT * FROM tags').get())
            .map((e) => e.data)
            .toList();
      }
      await db.customStatement("UPDATE tags SET id=999 WHERE name='Later'");
      await db.customStatement(
          'UPDATE tagged_items SET tag_id=999 WHERE item_id=2');
      await db.customStatement('DELETE FROM tagged_items WHERE item_id=1');
      await service.restore(config: config, accountId: owner);
      final links = await db.select(db.taggedItems).get();
      expect(links.map((row) => (row.accountId, row.itemId, row.tagId)),
          unorderedEquals([(owner, 1, 999), (2, 2, 999)]));
      expect((await TagRepository().getLaterTag())!.itemCount, 2);
    });
  }
}
