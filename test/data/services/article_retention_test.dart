import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/services/article_retention.dart';

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test('retention defaults to forever, scoped by account and removed by reset',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(retentionProvider(null).future), 0);
    await setRetention(9, 30);
    expect(await container.read(retentionProvider(9).future), 30);
    expect(await pruneArticles(null, 0), 0);
    await AppDatabase.instance.clearAll();
    container.invalidate(retentionProvider);
    expect(await container.read(retentionProvider(9).future), 0);
  });

  test(
      'pruning rechecks eligibility, keeps user data and prevents RSS reimport',
      () async {
    final db = AppDatabase.instance;
    await db.customStatement(
        "INSERT INTO feeds(id,title,feed_url,created_at,updated_at) VALUES(1,'feed','rss',1,1)");
    for (var id = 1; id <= 10; id++) {
      await db.customStatement(
          "INSERT INTO feed_items(id,feed_id,title,url,is_read,published_at,fetched_at,created_at) VALUES(?,1,'old',?,1,1,1,1)",
          [id, 'url$id']);
    }
    await db.customStatement('UPDATE feed_items SET is_read=0 WHERE id=2');
    await db.customStatement('UPDATE feed_items SET is_starred=1 WHERE id=3');
    await db.customStatement('UPDATE feed_items SET account_id=4 WHERE id=4');
    await db.customStatement('UPDATE feed_items SET content_type=1 WHERE id=5');
    await db.customStatement(
        'INSERT INTO tagged_items(tag_id,item_id,tagged_at) VALUES(1,6,1)');
    await db.customStatement(
        'INSERT INTO reading_positions VALUES(7,0.5,NULL,0,0,1)');
    await db.customStatement(
        "INSERT INTO excerpts(scope,article_id,title,source,url,quote,second,context,note,reader,saved_ms) VALUES(0,8,'old','feed','url8','keep',10,'','',0,1)");
    final ids = await articlesForCleanup(null, 30);
    expect(ids, {1, 9, 10});
    await db.customStatement('UPDATE feed_items SET is_starred=1 WHERE id=9');
    expect(await pruneArticles(null, 30, confirmed: ids..remove(10)), 1);
    expect(await db.select(db.feedItems).get(), hasLength(9));
    expect(await ArticleLocalDataSource().existingUrls(['url1'], feedId: 1),
        {'url1'});
    await db.delete(db.feeds).go();
    expect(
        await db.customSelect('SELECT * FROM pruned_articles').get(), isEmpty);
  });

  test('manual all-time cleanup can include unread but protects queue items',
      () async {
    final db = AppDatabase.instance;
    await db.customStatement(
        "INSERT INTO feeds(id,title,feed_url,created_at,updated_at) VALUES(2,'feed','rss2',1,1)");
    await db.customStatement('''
      INSERT INTO feed_items(id,feed_id,title,url,is_read,is_starred,published_at,fetched_at,created_at)
      VALUES(11,2,'read old','u11',1,0,1,1,1),
            (12,2,'unread old','u12',0,0,1,1,1),
            (13,2,'read queued','u13',1,0,1,1,1),
            (14,2,'read recent','u14',1,0,1,99999999999,1)
    ''');
    await db.customStatement(
        "INSERT INTO home_entries(scope,name) VALUES(0,'narration:13')");

    expect(await articlesForCleanup(null, 30), {11});
    expect(await articlesForCleanup(null, 30, includeUnread: true), {11, 12});
    final allIds =
        await articlesForCleanup(null, null, includeUnread: true);
    expect(allIds, {11, 12, 14});
    expect(await pruneArticles(null, null), 0);
    expect(
        await pruneArticles(null, null,
            includeUnread: true, confirmed: allIds),
        3);
    final left = await db
        .customSelect('SELECT id FROM feed_items ORDER BY id')
        .get();
    expect(left.map((row) => row.read<int>('id')), [13]);
  });
}
