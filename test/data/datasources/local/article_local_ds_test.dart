import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/models/feed.dart';
import 'package:reeder/data/models/feed_item.dart';

void main() {
  late AppDatabase testDb;
  late ArticleLocalDataSource dataSource;

  setUp(() async {
    testDb = AppDatabase.forTesting();
    dataSource = ArticleLocalDataSource(db: testDb);
  });

  tearDown(() async {
    await testDb.close();
  });

  group('upsert', () {
    test('should insert a new feed item', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id = await dataSource.upsert(item);
      expect(id, isPositive);

      final retrieved = await dataSource.getById(id);
      expect(retrieved, isNotNull);
      expect(retrieved!.title, equals('Test Article'));
    });

    test('should update an existing feed item', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Original Title',
        url: 'https://example.com/article2',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id = await dataSource.upsert(item);

      final updatedItem = FeedItemsCompanion.insert(
        id: Value(id),
        feedId: 1,
        title: 'Updated Title',
        url: 'https://example.com/article2',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      await dataSource.upsert(updatedItem);

      final retrieved = await dataSource.getById(id);
      expect(retrieved, isNotNull);
      expect(retrieved!.title, equals('Updated Title'));
    });

    test('should insert item with accountId', () async {
      const accountId = 1;
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article3',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id = await dataSource.upsert(item, accountId: accountId);

      final retrieved = await dataSource.getById(id, accountId: accountId);
      expect(retrieved, isNotNull);
      expect(retrieved!.accountId, equals(accountId));
    });
  });

  group('upsertAll', () {
    test('should insert multiple feed items', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 3',
          url: 'https://example.com/article3',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final allItems = await dataSource.getAll();
      expect(allItems.length, equals(3));
    });

    test('should insert multiple items with accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items, accountId: accountId);

      final accountItems = await dataSource.getAll(accountId: accountId);
      expect(accountItems.length, equals(2));
      for (final item in accountItems) {
        expect(item.accountId, equals(accountId));
      }
    });

    test('keeps the same URL for two accounts, updates within one', () async {
      FeedItemsCompanion item(String title) => FeedItemsCompanion.insert(
            feedId: 1,
            title: title,
            url: 'https://example.com/shared',
            publishedAt: DateTime(2024, 1, 1),
            fetchedAt: DateTime.now(),
            createdAt: DateTime.now(),
          );

      await dataSource.upsertAll([item('first')], accountId: 1);
      await dataSource.upsertAll([item('second account')], accountId: 2);
      // Same account, same URL: update the existing row, do not duplicate it.
      await dataSource.upsertAll([item('updated')], accountId: 1);

      final accountOne = await dataSource.getAll(accountId: 1);
      final accountTwo = await dataSource.getAll(accountId: 2);
      expect(accountOne.single.title, 'updated');
      expect(accountTwo.single.title, 'second account');
      expect(await dataSource.getByUrl('https://example.com/shared'), isNull);
      final localId = await dataSource.upsert(item('local'));
      expect((await dataSource.getByUrl('https://example.com/shared'))?.id,
          localId);
    });

    test('collapses duplicate URLs inside one batch', () async {
      FeedItemsCompanion item(String title) => FeedItemsCompanion.insert(
            feedId: 1,
            title: title,
            url: 'https://example.com/dup',
            publishedAt: DateTime(2024, 1, 1),
            fetchedAt: DateTime.now(),
            createdAt: DateTime.now(),
          );

      await dataSource.upsertAll([item('old'), item('new')], accountId: 1);

      final items = await dataSource.getAll(accountId: 1);
      expect(items.single.title, 'new');
    });
  });

  test('timeline projection preserves tag scope and leaves bodies in SQLite',
      () async {
    final now = DateTime(2026);
    await testDb.batch((batch) {
      batch.insertAll(testDb.feedItems, [
        for (var id = 1; id <= 35; id++)
          FeedItemsCompanion.insert(
            id: Value(id),
            feedId: 1,
            title: 'Article $id',
            url: 'https://example.com/$id',
            publishedAt: id <= 31 ? now : now.add(const Duration(days: 1)),
            fetchedAt: now,
            createdAt: now,
            content: const Value('<p>Article body</p>'),
            imageUrls: const Value('["https://example.com/gallery.png"]'),
            accountId: Value(id == 33 ? 2 : 1),
          ),
      ]);
      batch.insertAll(testDb.taggedItems, [
        for (var id = 1; id <= 35; id++)
          TaggedItemsCompanion.insert(
            itemId: id,
            tagId: id == 35 ? 2 : 1,
            accountId: Value(id == 34 ? null : 1),
            taggedAt: now,
          ),
      ]);
    });

    final newest = await dataSource.getTimelinePage(
      tagId: 1,
      offset: 0,
      limit: 30,
      oldestFirst: false,
      unreadOnly: false,
      accountId: 1,
    );
    expect(
      newest.map((item) => item.id),
      [32, 34, ...List.generate(28, (i) => i + 1)],
    );

    expect(newest.first.content, isNull);
    expect(newest.first.imageUrls, isNull);
    final fullArticle = await dataSource.getById(newest.first.id);
    expect(fullArticle?.content, '<p>Article body</p>');
    expect(fullArticle?.imageUrls, '["https://example.com/gallery.png"]');

    final next = await dataSource.getTimelinePage(
      tagId: 1,
      offset: 30,
      limit: 30,
      oldestFirst: false,
      unreadOnly: false,
      accountId: 1,
    );
    expect(next.map((item) => item.id), [29, 30, 31]);

    final oldest = await dataSource.getTimelinePage(
      tagId: 1,
      offset: 0,
      limit: 1,
      oldestFirst: true,
      unreadOnly: false,
      accountId: 1,
    );
    expect(oldest.single.id, 1);
  });

  test('timeline projection flags only rows with multiple distinct images',
      () async {
    final now = DateTime(2026);
    final imageUrls = <int, String?>{
      1: '["https://example.com/1.jpg","https://example.com/2.jpg"]',
      2: '["https://example.com/1.jpg"]',
      3: '[]',
      4: 'bad-json',
      5: '["https://example.com/1.jpg","https://example.com/1.jpg"]',
      6: '["","https://example.com/1.jpg"]',
      7: null,
    };
    await testDb.batch((batch) {
      batch.insertAll(testDb.feedItems, [
        for (final entry in imageUrls.entries)
          FeedItemsCompanion.insert(
            id: Value(entry.key),
            feedId: 1,
            title: 'Article ${entry.key}',
            url: 'https://example.com/${entry.key}',
            imageUrls: Value(entry.value),
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ),
      ]);
    });

    final rows = await dataSource.getTimelinePage(
      offset: 0,
      limit: 20,
      oldestFirst: false,
      unreadOnly: false,
    );
    final byId = {for (final row in rows) row.id: row};
    expect(byId[1]!.imageUrls, multiImageMarker);
    for (final id in [2, 3, 4, 5, 6, 7]) {
      expect(byId[id]!.imageUrls, isNull, reason: 'item $id');
    }
    expect((await dataSource.getById(1))!.imageUrls, imageUrls[1]);
  });

  group('getById', () {
    test('should retrieve item by ID', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id = await dataSource.upsert(item);

      final retrieved = await dataSource.getById(id);
      expect(retrieved, isNotNull);
      expect(retrieved!.id, equals(id));
      expect(retrieved.title, equals('Test Article'));
    });

    test('should return null for non-existent ID', () async {
      final retrieved = await dataSource.getById(99999);
      expect(retrieved, isNull);
    });

    test('should filter by accountId', () async {
      const accountId1 = 1;
      const accountId2 = 2;

      final item1 = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Account 1 Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final item2 = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Account 2 Article',
        url: 'https://example.com/article2',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id1 = await dataSource.upsert(item1, accountId: accountId1);
      final id2 = await dataSource.upsert(item2, accountId: accountId2);

      final retrieved1 = await dataSource.getById(id1, accountId: accountId1);
      expect(retrieved1, isNotNull);
      expect(retrieved1!.accountId, equals(accountId1));

      final retrieved2 = await dataSource.getById(id2, accountId: accountId2);
      expect(retrieved2, isNotNull);
      expect(retrieved2!.accountId, equals(accountId2));

      final wrongAccount = await dataSource.getById(id1, accountId: accountId2);
      expect(wrongAccount, isNull);
    });
  });

  group('getByUrl', () {
    test('should retrieve item by URL', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      await dataSource.upsert(item);

      final retrieved =
          await dataSource.getByUrl('https://example.com/article1');
      expect(retrieved, isNotNull);
      expect(retrieved!.title, equals('Test Article'));
    });

    test('should return null for non-existent URL', () async {
      final retrieved =
          await dataSource.getByUrl('https://example.com/nonexistent');
      expect(retrieved, isNull);
    });

    test('should filter by accountId', () async {
      const accountId1 = 1;
      const accountId2 = 2;
      const url1 = 'https://example.com/article1';
      const url2 = 'https://example.com/article2';

      final item1 = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Account 1 Article',
        url: url1,
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final item2 = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Account 2 Article',
        url: url2,
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      await dataSource.upsert(item1, accountId: accountId1);
      await dataSource.upsert(item2, accountId: accountId2);

      final retrieved1 = await dataSource.getByUrl(url1, accountId: accountId1);
      expect(retrieved1, isNotNull);
      expect(retrieved1!.accountId, equals(accountId1));

      final retrieved2 = await dataSource.getByUrl(url2, accountId: accountId2);
      expect(retrieved2, isNotNull);
      expect(retrieved2!.accountId, equals(accountId2));
    });
  });

  group('getByFeedId', () {
    test('should retrieve items by feed ID', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Article 3',
          url: 'https://example.com/article3',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final feed1Items = await dataSource.getByFeedId(1);
      expect(feed1Items.length, equals(2));

      final feed2Items = await dataSource.getByFeedId(2);
      expect(feed2Items.length, equals(1));
    });

    test('should support pagination with limit and offset', () async {
      final items = List.generate(
        10,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article $index',
          url: 'https://example.com/article$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );

      await dataSource.upsertAll(items);

      final page1 = await dataSource.getByFeedId(1, limit: 5, offset: 0);
      expect(page1.length, equals(5));

      final page2 = await dataSource.getByFeedId(1, limit: 5, offset: 5);
      expect(page2.length, equals(5));

      expect(page1[0].id, isNot(equals(page2[0].id)));
    });

    test('should order items by publishedAt descending', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Oldest',
          url: 'https://example.com/oldest',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Middle',
          url: 'https://example.com/middle',
          publishedAt: DateTime(2024, 1, 15),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Newest',
          url: 'https://example.com/newest',
          publishedAt: DateTime(2024, 2, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final feedItems = await dataSource.getByFeedId(1);
      expect(feedItems[0].title, equals('Newest'));
      expect(feedItems[1].title, equals('Middle'));
      expect(feedItems[2].title, equals('Oldest'));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Article',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsert(items[0], accountId: accountId);
      await dataSource.upsert(items[1]);

      final accountItems =
          await dataSource.getByFeedId(1, accountId: accountId);
      expect(accountItems.length, equals(1));
      expect(accountItems[0].accountId, equals(accountId));
    });
  });

  group('getAll', () {
    test('should retrieve all items', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final allItems = await dataSource.getAll();
      expect(allItems.length, equals(2));
    });

    test('should filter unread items', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Read Article',
          url: 'https://example.com/read',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unread Article',
          url: 'https://example.com/unread',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      final unreadItems = await dataSource.getAll(unreadOnly: true);
      expect(unreadItems.length, equals(1));
      expect(unreadItems[0].title, equals('Unread Article'));
    });

    test('should support pagination', () async {
      final items = List.generate(
        10,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article $index',
          url: 'https://example.com/article$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );

      await dataSource.upsertAll(items);

      final page1 = await dataSource.getAll(limit: 5, offset: 0);
      expect(page1.length, equals(5));

      final page2 = await dataSource.getAll(limit: 5, offset: 5);
      expect(page2.length, equals(5));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Article',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      final accountItems = await dataSource.getAll(accountId: accountId);
      expect(accountItems.length, equals(1));
      expect(accountItems[0].accountId, equals(accountId));
    });
  });

  group('markAsRead / markAsUnread', () {
    test('should mark item as read', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isRead: const Value(false),
      );

      final id = await dataSource.upsert(item);

      await dataSource.markAsRead(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isRead, isTrue);
    });

    test('should mark item as unread', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isRead: const Value(true),
      );

      final id = await dataSource.upsert(item);

      await dataSource.markAsUnread(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isRead, isFalse);
    });
  });

  group('markAsStarred / markAsUnstarred', () {
    test('should mark item as starred', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isStarred: const Value(false),
      );

      final id = await dataSource.upsert(item);

      await dataSource.markAsStarred(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isStarred, isTrue);
    });

    test('should mark item as unstarred', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isStarred: const Value(true),
      );

      final id = await dataSource.upsert(item);

      await dataSource.markAsUnstarred(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isStarred, isFalse);
    });
  });

  group('markAllAsRead', () {
    test('should mark all items as read', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      await dataSource.markAllAsRead();

      final allItems = await dataSource.getAll();
      for (final item in allItems) {
        expect(item.isRead, isTrue);
      }
    });

    test('should mark all items as read for specific account', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Article',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      await dataSource.markAllAsRead(accountId: accountId);

      final accountItems = await dataSource.getAll(accountId: accountId);
      expect(accountItems.length, equals(1));
      expect(accountItems[0].isRead, isTrue);

      final otherItems = await dataSource.getAll();
      final unreadItems = otherItems.where((item) => !item.isRead).toList();
      expect(unreadItems.length, equals(1));
    });
  });

  group('markAllAsReadForFeed', () {
    test('should mark all items for a feed as read', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Feed 1 Article',
          url: 'https://example.com/feed1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Feed 2 Article',
          url: 'https://example.com/feed2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      await dataSource.markAllAsReadForFeed(1);

      final feed1Items = await dataSource.getByFeedId(1);
      for (final item in feed1Items) {
        expect(item.isRead, isTrue);
      }

      final feed2Items = await dataSource.getByFeedId(2);
      for (final item in feed2Items) {
        expect(item.isRead, isFalse);
      }
    });

    test('should mark all items for a feed as read for specific account',
        () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Article',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      await dataSource.markAllAsReadForFeed(1, accountId: accountId);

      final accountItems =
          await dataSource.getByFeedId(1, accountId: accountId);
      expect(accountItems.length, equals(1));
      expect(accountItems[0].isRead, isTrue);

      final otherItems = await dataSource.getByFeedId(1);
      final unreadItems = otherItems.where((item) => !item.isRead).toList();
      expect(unreadItems.length, equals(1));
    });
  });

  group('delete', () {
    test('should delete item by ID', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      final id = await dataSource.upsert(item);

      final deleted = await dataSource.delete(id);
      expect(deleted, isTrue);

      final retrieved = await dataSource.getById(id);
      expect(retrieved, isNull);
    });

    test('should return false when deleting non-existent item', () async {
      final deleted = await dataSource.delete(99999);
      expect(deleted, isFalse);
    });
  });

  group('deleteByFeedId', () {
    test('should delete all items for a feed', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Feed 1 Article',
          url: 'https://example.com/feed1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Feed 2 Article',
          url: 'https://example.com/feed2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      await dataSource.deleteByFeedId(1);

      final feed1Items = await dataSource.getByFeedId(1);
      expect(feed1Items, isEmpty);

      final feed2Items = await dataSource.getByFeedId(2);
      expect(feed2Items.length, equals(1));
    });
  });

  group('search', () {
    test('should search items by title', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Flutter Development',
          url: 'https://example.com/flutter',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Dart Programming',
          url: 'https://example.com/dart',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Mobile Development',
          url: 'https://example.com/mobile',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final results = await dataSource.search('Development');
      expect(results.length, equals(2));
    });

    test('should limit search results', () async {
      final items = List.generate(
        10,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Test Article $index',
          url: 'https://example.com/article$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );

      await dataSource.upsertAll(items);

      final results = await dataSource.search('Test', limit: 5);
      expect(results.length, lessThanOrEqualTo(5));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Flutter Development',
          url: 'https://example.com/flutter',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Dart Programming',
          url: 'https://example.com/dart',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      final results = await dataSource.search('Flutter', accountId: accountId);
      expect(results.length, equals(1));
      expect(results[0].accountId, equals(accountId));
    });
  });

  group('exists', () {
    test('should return true when item exists', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      await dataSource.upsert(item);

      final exists = await dataSource.exists('https://example.com/article1');
      expect(exists, isTrue);
    });

    test('should return false when item does not exist', () async {
      final exists = await dataSource.exists('https://example.com/nonexistent');
      expect(exists, isFalse);
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      const url = 'https://example.com/article1';

      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: url,
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );

      await dataSource.upsert(item, accountId: accountId);

      final exists = await dataSource.exists(url, accountId: accountId);
      expect(exists, isTrue);

      final notExists = await dataSource.exists(url, accountId: 999);
      expect(notExists, isFalse);
    });
  });

  group('existingUrls', () {
    Future<void> seed(String url) => dataSource.upsert(
          FeedItemsCompanion.insert(
            feedId: 1,
            title: 'T',
            url: url,
            publishedAt: DateTime(2024, 1, 1),
            fetchedAt: DateTime(2024, 1, 1),
            createdAt: DateTime(2024, 1, 1),
          ),
        );

    test('returns only the URLs that already exist', () async {
      await seed('https://example.com/a');
      await seed('https://example.com/b');

      final result = await dataSource.existingUrls([
        'https://example.com/a',
        'https://example.com/b',
        'https://example.com/c',
      ]);

      expect(result, {'https://example.com/a', 'https://example.com/b'});
    });

    test('returns empty set for empty input', () async {
      expect(await dataSource.existingUrls([]), isEmpty);
    });

    test('returns empty set when none exist', () async {
      final result = await dataSource.existingUrls(['https://none.example/x']);
      expect(result, isEmpty);
    });
  });

  group('count', () {
    test('should return total count of items', () async {
      final items = List.generate(
        5,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article $index',
          url: 'https://example.com/article$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );

      await dataSource.upsertAll(items);

      final count = await dataSource.count();
      expect(count, equals(5));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Article',
          url: 'https://example.com/article3',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(
          items[1].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[2]);

      final totalCount = await dataSource.count();
      expect(totalCount, equals(3));

      final accountCount = await dataSource.count(accountId: accountId);
      expect(accountCount, equals(2));
    });
  });

  group('unreadCountForFeed', () {
    test('should return count of unread items for a feed', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Read Article',
          url: 'https://example.com/read',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unread Article 1',
          url: 'https://example.com/unread1',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unread Article 2',
          url: 'https://example.com/unread2',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      final unreadCount = await dataSource.unreadCountForFeed(1);
      expect(unreadCount, equals(2));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Unread',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Unread',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      final accountUnreadCount =
          await dataSource.unreadCountForFeed(1, accountId: accountId);
      expect(accountUnreadCount, equals(1));

      final totalUnreadCount = await dataSource.unreadCountForFeed(1);
      expect(totalUnreadCount, equals(2));
    });
  });

  group('unreadCountsByContentType', () {
    FeedItemsCompanion item(
      String url,
      ContentType type, {
      bool isRead = false,
      int? accountId,
    }) {
      return FeedItemsCompanion.insert(
        feedId: 1,
        title: url,
        url: url,
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        contentType: Value(type),
        isRead: Value(isRead),
        accountId: Value(accountId),
      );
    }

    test('returns an empty map when nothing is unread', () async {
      expect(await dataSource.unreadCountsByContentType(), isEmpty);
    });

    test('groups unread items by content type', () async {
      await dataSource.upsertAll([
        item('https://e.com/a1', ContentType.article),
        item('https://e.com/a2', ContentType.article),
        item('https://e.com/a3', ContentType.article, isRead: true),
        item('https://e.com/p1', ContentType.audio),
        item('https://e.com/p2', ContentType.audio, isRead: true),
        item('https://e.com/v1', ContentType.video),
      ]);

      final counts = await dataSource.unreadCountsByContentType();

      expect(counts[ContentType.article], 2);
      expect(counts[ContentType.audio], 1);
      expect(counts[ContentType.video], 1);
      // Fully read types are omitted rather than reported as 0.
      expect(counts.containsKey(ContentType.image), isFalse);
    });

    test('scopes counts to the given account', () async {
      await dataSource.upsertAll([
        item('https://e.com/a1', ContentType.article, accountId: 1),
        item('https://e.com/a2', ContentType.article),
        item('https://e.com/v1', ContentType.video, accountId: 1),
      ]);

      final scoped = await dataSource.unreadCountsByContentType(accountId: 1);
      expect(scoped[ContentType.article], 1);
      expect(scoped[ContentType.video], 1);

      final all = await dataSource.unreadCountsByContentType();
      expect(all[ContentType.article], 2);
    });
  });

  group('markMultipleAsRead / markMultipleAsUnread', () {
    test('should mark multiple items as read', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 3',
          url: 'https://example.com/article3',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      final ids = [1, 2];
      await dataSource.markMultipleAsRead(ids);

      final item1 = await dataSource.getById(1);
      final item2 = await dataSource.getById(2);
      final item3 = await dataSource.getById(3);

      expect(item1!.isRead, isTrue);
      expect(item2!.isRead, isTrue);
      expect(item3!.isRead, isFalse);
    });

    test('should mark multiple items as unread', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 1',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article 2',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(true),
        ),
      ];

      await dataSource.upsertAll(items);

      final ids = [1, 2];
      await dataSource.markMultipleAsUnread(ids);

      final item1 = await dataSource.getById(1);
      final item2 = await dataSource.getById(2);

      expect(item1!.isRead, isFalse);
      expect(item2!.isRead, isFalse);
    });
  });

  group('toggleStarred', () {
    test('should toggle starred state from false to true', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isStarred: const Value(false),
      );

      final id = await dataSource.upsert(item);

      await dataSource.toggleStarred(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isStarred, isTrue);
    });

    test('should toggle starred state from true to false', () async {
      final item = FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Test Article',
        url: 'https://example.com/article1',
        publishedAt: DateTime(2024, 1, 1),
        fetchedAt: DateTime.now(),
        createdAt: DateTime.now(),
        isStarred: const Value(true),
      );

      final id = await dataSource.upsert(item);

      await dataSource.toggleStarred(id);

      final retrieved = await dataSource.getById(id);
      expect(retrieved!.isStarred, isFalse);
    });
  });

  group('getStarred', () {
    test('should retrieve all starred items', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Starred Article',
          url: 'https://example.com/starred',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unstarred Article',
          url: 'https://example.com/unstarred',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      final starredItems = await dataSource.getStarred();
      expect(starredItems.length, equals(1));
      expect(starredItems[0].title, equals('Starred Article'));
    });

    test('should support pagination', () async {
      final items = List.generate(
        5,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Starred Article $index',
          url: 'https://example.com/starred$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
      );

      await dataSource.upsertAll(items);

      final page1 = await dataSource.getStarred(limit: 3, offset: 0);
      expect(page1.length, equals(3));

      final page2 = await dataSource.getStarred(limit: 3, offset: 3);
      expect(page2.length, equals(2));
    });

    test('should filter by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Starred',
          url: 'https://example.com/starred1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Starred',
          url: 'https://example.com/starred2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      final accountStarred = await dataSource.getStarred(accountId: accountId);
      expect(accountStarred.length, equals(1));
      expect(accountStarred[0].accountId, equals(accountId));
    });
  });

  group('getUnreadIds / getStarredIds', () {
    test('should get all unread item IDs', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Read Article',
          url: 'https://example.com/read',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unread Article 1',
          url: 'https://example.com/unread1',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unread Article 2',
          url: 'https://example.com/unread2',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsertAll(items);

      final unreadIds = await dataSource.getUnreadIds();
      expect(unreadIds.length, equals(2));
    });

    test('should get all starred item IDs', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Starred Article 1',
          url: 'https://example.com/starred1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Unstarred Article',
          url: 'https://example.com/unstarred',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Starred Article 2',
          url: 'https://example.com/starred2',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isStarred: const Value(true),
        ),
      ];

      await dataSource.upsertAll(items);

      final starredIds = await dataSource.getStarredIds();
      expect(starredIds.length, equals(2));
    });

    test('should filter unread IDs by accountId', () async {
      const accountId = 1;
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Unread',
          url: 'https://example.com/article1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'No Account Unread',
          url: 'https://example.com/article2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          isRead: const Value(false),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(items[1]);

      final accountUnreadIds =
          await dataSource.getUnreadIds(accountId: accountId);
      expect(accountUnreadIds.length, equals(1));
    });
  });

  group('getByContentType', () {
    test('should retrieve items by content type', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Article',
          url: 'https://example.com/article',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          contentType: const Value(ContentType.article),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Audio',
          url: 'https://example.com/audio',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          contentType: const Value(ContentType.audio),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Video',
          url: 'https://example.com/video',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          contentType: const Value(ContentType.video),
        ),
      ];

      await dataSource.upsertAll(items);

      final articles = await dataSource.getByContentType(ContentType.article);
      expect(articles.length, equals(1));
      expect(articles[0].contentType, equals(ContentType.article));

      final audios = await dataSource.getByContentType(ContentType.audio);
      expect(audios.length, equals(1));
      expect(audios[0].contentType, equals(ContentType.audio));

      final videos = await dataSource.getByContentType(ContentType.video);
      expect(videos.length, equals(1));
      expect(videos[0].contentType, equals(ContentType.video));
    });

    test('should support pagination', () async {
      final items = List.generate(
        5,
        (index) => FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Audio $index',
          url: 'https://example.com/audio$index',
          publishedAt: DateTime(2024, 1, index + 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
          contentType: const Value(ContentType.audio),
        ),
      );

      await dataSource.upsertAll(items);

      final page1 = await dataSource.getByContentType(ContentType.audio,
          limit: 3, offset: 0);
      expect(page1.length, equals(3));

      final page2 = await dataSource.getByContentType(ContentType.audio,
          limit: 3, offset: 3);
      expect(page2.length, equals(2));
    });
  });

  group('getByFeedIds', () {
    test('should retrieve items for multiple feed IDs', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Feed 1 Article',
          url: 'https://example.com/feed1',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Feed 2 Article',
          url: 'https://example.com/feed2',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 3,
          title: 'Feed 3 Article',
          url: 'https://example.com/feed3',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final itemsForFeeds = await dataSource.getByFeedIds([1, 2]);
      expect(itemsForFeeds.length, equals(2));

      final titles = itemsForFeeds.map((item) => item.title).toList();
      expect(titles, contains('Feed 1 Article'));
      expect(titles, contains('Feed 2 Article'));
      expect(titles, isNot(contains('Feed 3 Article')));
    });

    test('should support pagination', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Feed 1 Article 1',
          url: 'https://example.com/feed1a',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Feed 1 Article 2',
          url: 'https://example.com/feed1b',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 2,
          title: 'Feed 2 Article',
          url: 'https://example.com/feed2',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final page1 = await dataSource.getByFeedIds([1, 2], limit: 2, offset: 0);
      expect(page1.length, equals(2));

      final page2 = await dataSource.getByFeedIds([1, 2], limit: 2, offset: 2);
      expect(page2.length, equals(1));
    });
  });

  group('deleteByAccountId', () {
    test('should delete all items for a specific account', () async {
      const accountId = 1;
      const otherAccountId = 2;

      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article 1',
          url: 'https://example.com/account1a',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 1 Article 2',
          url: 'https://example.com/account1b',
          publishedAt: DateTime(2024, 1, 2),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account 2 Article',
          url: 'https://example.com/account2',
          publishedAt: DateTime(2024, 1, 3),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsert(
          items[0].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(
          items[1].copyWith(accountId: const Value(accountId)),
          accountId: accountId);
      await dataSource.upsert(
          items[2].copyWith(accountId: const Value(otherAccountId)),
          accountId: otherAccountId);

      await dataSource.deleteByAccountId(accountId);

      final account1Items = await dataSource.getAll(accountId: accountId);
      expect(account1Items, isEmpty);

      final account2Items = await dataSource.getAll(accountId: otherAccountId);
      expect(account2Items.length, equals(1));
    });
  });

  group('deleteOlderThan', () {
    test('should delete items older than specified date', () async {
      final items = [
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Old Article',
          url: 'https://example.com/old',
          publishedAt: DateTime(2023, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'New Article',
          url: 'https://example.com/new',
          publishedAt: DateTime(2024, 1, 1),
          fetchedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ];

      await dataSource.upsertAll(items);

      final cutoffDate = DateTime(2023, 6, 1);
      await dataSource.deleteOlderThan(cutoffDate);

      final allItems = await dataSource.getAll();
      expect(allItems.length, equals(1));
      expect(allItems[0].title, equals('New Article'));
    });
  });

  group('getNextArticleId', () {
    Future<int> addFeed(String name, FeedType type) {
      return testDb.into(testDb.feeds).insert(FeedsCompanion.insert(
            title: name,
            feedUrl: 'https://example.com/$name.xml',
            type: Value(type),
            createdAt: DateTime(2024, 1, 1),
            updatedAt: DateTime(2024, 1, 1),
          ));
    }

    Future<int> addItem(int feedId, String title, DateTime publishedAt) {
      return dataSource.upsert(FeedItemsCompanion.insert(
        feedId: feedId,
        title: title,
        url: 'https://example.com/$title',
        publishedAt: publishedAt,
        fetchedAt: DateTime(2024, 1, 2),
        createdAt: DateTime(2024, 1, 2),
      ));
    }

    test('next follows timestamp ties, visibility and both sort orders',
        () async {
      final date = DateTime(2024, 1, 1);
      final first = await addItem(1, 'A', date);
      final second = await addItem(1, 'B', date);
      final last = await addItem(1, 'C', date.add(const Duration(days: 1)));
      await dataSource.markAsRead(second);
      Future<int?> next(int id,
              {bool oldest = false, bool unread = false, DateTime? since}) =>
          dataSource.getNextArticleId(id,
              timelineId: 'all',
              accountId: null,
              oldestFirst: oldest,
              unreadOnly: unread,
              since: since);
      expect(await next(second), first);
      expect(await next(first, oldest: true), second);
      expect(await next(first, oldest: true, unread: true), last);
      expect(
          await next(last, since: date.add(const Duration(hours: 1))), isNull);
    });

    test('empty selections and unknown media types cannot mark everything read',
        () async {
      final id = await addItem(1, 'A', DateTime(2024));
      await dataSource.markAllAsRead(itemIds: []);
      await expectLater(
          dataSource.markAllAsRead(contentType: 'typo'), throwsArgumentError);
      expect((await dataSource.getById(id))!.isRead, isFalse);
    });

    test('title search treats LIKE operators as text and skips article bodies',
        () async {
      final id = await addItem(1, '100%!_done', DateTime(2024));
      await addItem(1, '100 records done', DateTime(2024));
      await (testDb.update(testDb.feedItems)
            ..where((item) => item.id.equals(id)))
          .write(const FeedItemsCompanion(
              content: Value('body'), imageUrls: Value('[]')));
      for (final term in ['%', '_', '!_']) {
        final result = (await dataSource.search(term)).single;
        expect(result.id, id);
        expect(result.content, isNull);
        expect(result.imageUrls, isNull);
      }
    });

    test('stays inside the filter timeline instead of jumping account-wide',
        () async {
      final feedId = await addFeed('feed', FeedType.blog);
      // Newest first: "Match A" (10:00), "Other" (09:00), "Match B" (08:00).
      final newest = await addItem(feedId, 'Match A', DateTime(2024, 1, 1, 10));
      await addItem(feedId, 'Other', DateTime(2024, 1, 1, 9));
      final matchB = await addItem(feedId, 'Match B', DateTime(2024, 1, 1, 8));

      final filterId = await testDb.into(testDb.filters).insert(
            FiltersCompanion.insert(
              name: 'Only matches',
              includeKeywords: const Value('["match"]'),
              createdAt: DateTime(2024, 1, 1),
              updatedAt: DateTime(2024, 1, 1),
            ),
          );

      final next = await dataSource.getNextArticleId(
        newest,
        timelineId: 'filter_$filterId',
        accountId: null,
      );

      // "Other" does not match, so the next article must skip it.
      expect(next, equals(matchB));
    });

    test('returns null when no older article matches the filter', () async {
      final feedId = await addFeed('feed2', FeedType.blog);
      final older = await addItem(feedId, 'Match', DateTime(2024, 1, 1, 8));
      final newer = await addItem(feedId, 'Other', DateTime(2024, 1, 1, 9));

      final filterId = await testDb.into(testDb.filters).insert(
            FiltersCompanion.insert(
              name: 'Only matches',
              includeKeywords: const Value('["match"]'),
              createdAt: DateTime(2024, 1, 1),
              updatedAt: DateTime(2024, 1, 1),
            ),
          );

      expect(
        await dataSource.getNextArticleId(
          older,
          timelineId: 'filter_$filterId',
          accountId: null,
        ),
        isNull,
      );
      expect(
        await dataSource.getNextArticleId(
          newer,
          timelineId: 'filter_$filterId',
          accountId: null,
        ),
        equals(older),
      );
    });

    test('unknown filter id yields no next article', () async {
      final feedId = await addFeed('feed3', FeedType.blog);
      final id = await addItem(feedId, 'A', DateTime(2024, 1, 1, 8));

      expect(
        await dataSource.getNextArticleId(
          id,
          timelineId: 'filter_9999',
          accountId: null,
        ),
        isNull,
      );
    });
  });

  group('getByTagId', () {
    late int tagId;
    late List<int> taggedIds;

    setUp(() async {
      tagId = await testDb.into(testDb.tags).insert(
            TagsCompanion.insert(
                name: 'Saved', createdAt: DateTime(2024, 1, 1)),
          );
      taggedIds = [];
      for (var i = 0; i < 5; i++) {
        final id = await dataSource.upsert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Tagged $i',
          url: 'https://example.com/tagged-$i',
          publishedAt: DateTime(2024, 1, i + 1),
          fetchedAt: DateTime(2024, 1, 1),
          createdAt: DateTime(2024, 1, 1),
        ));
        taggedIds.add(id);
        await testDb.into(testDb.taggedItems).insert(
              TaggedItemsCompanion.insert(
                tagId: tagId,
                itemId: id,
                taggedAt: DateTime(2024, 1, 1),
              ),
            );
      }
      // An untagged item must never show up.
      await dataSource.upsert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Untagged',
        url: 'https://example.com/untagged',
        publishedAt: DateTime(2024, 1, 9),
        fetchedAt: DateTime(2024, 1, 1),
        createdAt: DateTime(2024, 1, 1),
      ));
    });

    test('scopes by the article account, not the association', () async {
      // Association rows written before the account was inherited are stored
      // with accountId = null. Scoping by the association made such timelines
      // come back empty while the sidebar badge counted their rows.
      final accountItem = await dataSource.upsert(
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Account article',
          url: 'https://example.com/account-tagged',
          publishedAt: DateTime(2024, 1, 20),
          fetchedAt: DateTime(2024, 1, 1),
          createdAt: DateTime(2024, 1, 1),
        ),
        accountId: 42,
      );
      final foreignItem = await dataSource.upsert(
        FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Other account article',
          url: 'https://example.com/other-tagged',
          publishedAt: DateTime(2024, 1, 21),
          fetchedAt: DateTime(2024, 1, 1),
          createdAt: DateTime(2024, 1, 1),
        ),
        accountId: 43,
      );
      for (final itemId in [accountItem, foreignItem]) {
        await testDb.into(testDb.taggedItems).insert(
              TaggedItemsCompanion.insert(
                tagId: tagId,
                itemId: itemId,
                taggedAt: DateTime(2024, 1, 1),
              ),
            );
      }

      final scoped =
          await dataSource.getByTagId(tagId, accountId: 42, limit: 10);
      expect(scoped.map((i) => i.id), [accountItem]);
      final unscoped = await dataSource.getByTagId(tagId, limit: 10);
      expect(unscoped.map((i) => i.id), contains(accountItem));
      expect(unscoped.map((i) => i.id), contains(foreignItem));
    });

    test('returns only tagged items, newest first, paginated', () async {
      final firstPage = await dataSource.getByTagId(tagId, limit: 2, offset: 0);
      expect(firstPage.map((i) => i.title), ['Tagged 4', 'Tagged 3']);

      final secondPage =
          await dataSource.getByTagId(tagId, limit: 2, offset: 2);
      expect(secondPage.map((i) => i.title), ['Tagged 2', 'Tagged 1']);
    });

    test('oldestFirst reverses the order', () async {
      final page =
          await dataSource.getByTagId(tagId, limit: 5, oldestFirst: true);
      expect(page.map((i) => i.title), [
        'Tagged 0',
        'Tagged 1',
        'Tagged 2',
        'Tagged 3',
        'Tagged 4',
      ]);
    });

    test('paging through everything yields each item exactly once', () async {
      final seen = <int>[];
      for (var offset = 0; offset < taggedIds.length; offset += 2) {
        final page =
            await dataSource.getByTagId(tagId, limit: 2, offset: offset);
        seen.addAll(page.map((i) => i.id));
      }
      expect(seen.toSet(), taggedIds.toSet());
      expect(seen.length, taggedIds.length);
    });
  });

  group('Favorites tag timeline', () {
    // The 收藏 (heart) action only sets `isStarred` — Favorites has no
    // taggedItems rows of its own — so its timeline must read the star flag.
    late int favoritesTagId;

    setUp(() async {
      favoritesTagId = await testDb.into(testDb.tags).insert(
            TagsCompanion.insert(
              name: 'Favorites',
              isBuiltIn: const Value(true),
              createdAt: DateTime(2024, 1, 1),
            ),
          );
    });

    Future<int> addItem(String title, int day,
        {int? accountId, bool starred = false}) {
      return dataSource.upsert(
        FeedItemsCompanion.insert(
          feedId: 1,
          title: title,
          url: 'https://example.com/$title',
          publishedAt: DateTime(2024, 1, day),
          fetchedAt: DateTime(2024, 1, 1),
          createdAt: DateTime(2024, 1, 1),
        ).copyWith(isStarred: Value(starred)),
        accountId: accountId,
      );
    }

    test('returns starred articles, newest first, and nothing else', () async {
      final starred = await addItem('starred', 2, starred: true);
      await addItem('plain', 3);
      final older = await addItem('starred older', 1, starred: true);

      final items = await dataSource.getByTagId(favoritesTagId, limit: 10);
      expect(items.map((i) => i.id), [starred, older]);
    });

    test('ignores taggedItems rows written for the favorites tag', () async {
      final plain = await addItem('plain', 1);
      await testDb.into(testDb.taggedItems).insert(
            TaggedItemsCompanion.insert(
              tagId: favoritesTagId,
              itemId: plain,
              taggedAt: DateTime(2024, 1, 1),
            ),
          );

      expect(await dataSource.getByTagId(favoritesTagId, limit: 10), isEmpty);
    });

    test('scopes by the article account when asked', () async {
      final mine = await addItem('mine', 2, accountId: 42, starred: true);
      final theirs = await addItem('theirs', 3, accountId: 43, starred: true);

      final scoped =
          await dataSource.getByTagId(favoritesTagId, accountId: 42, limit: 10);
      expect(scoped.map((i) => i.id), [mine]);
      final unscoped = await dataSource.getByTagId(favoritesTagId, limit: 10);
      expect(unscoped.map((i) => i.id), [theirs, mine]);
    });

    test('picks the next starred article inside tag_Favorites', () async {
      final newest = await addItem('newest', 3, starred: true);
      await addItem('plain', 2);
      final older = await addItem('older', 1, starred: true);

      final next = await dataSource.getNextArticleId(
        newest,
        timelineId: 'tag_$favoritesTagId',
        accountId: null,
      );
      expect(next, older);
    });
  });
}
