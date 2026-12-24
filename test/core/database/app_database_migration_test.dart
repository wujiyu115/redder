import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/services/reading_estimates.dart';
import 'package:sqlite3/sqlite3.dart';

/// Regression tests for the v7 -> v8 migration (notifications_enabled).
///
/// Commit 03bc53b added the notifications_enabled columns to the Drift schema
/// without bumping schemaVersion, so databases created on that build already
/// contain the columns while still being recorded as user_version = 7. The v8
/// migration must skip the ALTER in that case instead of crashing with
/// "duplicate column name".
void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('reeder_db_migration');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  const oldScrollPositions = 'CREATE TABLE scroll_positions (id INTEGER PRIMARY KEY, '
      'timeline_id TEXT NOT NULL UNIQUE, account_id INTEGER, last_item_id INTEGER, '
      'scroll_offset REAL NOT NULL DEFAULT 0, saved_at INTEGER NOT NULL)';

  /// Real v7-era DDL (copied from a device database).
  ///
  /// The v11 migration recreates `feeds` / `feed_items` from the Drift
  /// definition, so the fixture has to carry every column the real schema had —
  /// a minimal stub would fail the NOT NULL columns the migration copies.
  File createVersion7Database({required bool withNotificationsColumns}) {
    final file = File('${tempDir.path}/reeder.sqlite');
    final db = sqlite3.open(file.path);
    addTearDown(db.dispose);
    db.execute(
      'CREATE TABLE feeds (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'title TEXT NOT NULL, description TEXT NULL, '
      // Global UNIQUE on the URL: what v11 removes.
      'feed_url TEXT NOT NULL UNIQUE, site_url TEXT NULL, icon_url TEXT NULL, '
      'type INTEGER NOT NULL DEFAULT 0, folder_id INTEGER NULL, '
      'sort_order INTEGER NOT NULL DEFAULT 0, last_fetched INTEGER NULL, '
      'fetch_duration_ms INTEGER NULL, default_viewer INTEGER NOT NULL DEFAULT 0, '
      'auto_reader_view INTEGER NOT NULL DEFAULT 0, '
      '${withNotificationsColumns ? 'notifications_enabled INTEGER NOT NULL DEFAULT 0, ' : ''}'
      'account_id INTEGER NULL, unread_count INTEGER NOT NULL DEFAULT 0, '
      'total_count INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, '
      'updated_at INTEGER NOT NULL)',
    );
    db.execute(
        'CREATE TABLE app_settings_table (id INTEGER PRIMARY KEY, theme TEXT NOT NULL)');
    // Present in every real v7 database; the v9 migration creates indexes on
    // them, so the fixture has to carry the columns those indexes need.
    db.execute(
      'CREATE TABLE feed_items (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'feed_id INTEGER NOT NULL, title TEXT NOT NULL, summary TEXT NULL, '
      'content TEXT NULL, '
      // Global UNIQUE on the URL: what v11 removes.
      'url TEXT NOT NULL UNIQUE, image_url TEXT NULL, image_urls TEXT NULL, '
      'audio_url TEXT NULL, video_url TEXT NULL, audio_duration INTEGER NULL, '
      'author TEXT NULL, published_at INTEGER NOT NULL, '
      'fetched_at INTEGER NOT NULL, content_type INTEGER NOT NULL DEFAULT 0, '
      'is_read INTEGER NOT NULL DEFAULT 0, is_starred INTEGER NOT NULL DEFAULT 0, '
      'reading_time_minutes INTEGER NULL, account_id INTEGER NULL, '
      'word_count INTEGER NULL, created_at INTEGER NOT NULL)',
    );
    db.execute(
      'CREATE TABLE tagged_items (id INTEGER PRIMARY KEY, tag_id INTEGER NOT NULL, '
      'item_id INTEGER NOT NULL, account_id INTEGER, tagged_at INTEGER NOT NULL)',
    );
    // Presented in every real v7 database (added by the v2 migration).
    db.execute(
      'CREATE TABLE remote_id_mappings (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'account_id INTEGER NOT NULL, local_type TEXT NOT NULL, '
      'local_id INTEGER NOT NULL, remote_id TEXT NOT NULL)',
    );
    if (withNotificationsColumns) {
      // `feeds` already got the column from its DDL above (the real v7 build
      // that shipped both columns without bumping the version); settings does
      // not carry it yet.
      db.execute(
          'ALTER TABLE app_settings_table ADD COLUMN notifications_enabled INTEGER NOT NULL DEFAULT 0');
    }
    db.execute(oldScrollPositions);
    db.execute('CREATE TABLE folders (id INTEGER PRIMARY KEY)');
    db.execute('CREATE TABLE filters (id INTEGER PRIMARY KEY)');
    db.execute('PRAGMA user_version = 7');
    return file;
  }

  /// Minimal v9 database carrying duplicate `remote_id_mappings` rows, which
  /// the v10 migration has to collapse before it can add the unique index.
  File createVersion9DatabaseWithDuplicateMappings() {
    final file = createVersion7Database(withNotificationsColumns: true);
    final db = sqlite3.open(file.path);
    addTearDown(db.dispose);
    // The same feed mapping appended three times, like `insertOnConflictUpdate`
    // did on every sync (it only matched the auto-increment primary key).
    for (var i = 0; i < 3; i++) {
      db.execute(
        "INSERT INTO remote_id_mappings (account_id, local_type, local_id, remote_id) "
        "VALUES (1, 'feed', 7, 'feed/http://example.com/rss')",
      );
    }
    db.execute(
      "INSERT INTO remote_id_mappings (account_id, local_type, local_id, remote_id) "
      "VALUES (1, 'article', 8, 'tag:google.com,2005:reader/item/abc')",
    );
    db.execute('PRAGMA user_version = 9');
    return file;
  }

  AppDatabase openDatabase(File file) =>
      AppDatabase.forTestingOn(NativeDatabase(file));

  Future<int> userVersion(AppDatabase db) async =>
      (await db.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version');

  test(
      'v7 database already having notifications_enabled migrates to v8 without crashing',
      () async {
    final file = createVersion7Database(withNotificationsColumns: true);
    final db = openDatabase(file);
    addTearDown(db.close);

    // Opening runs the migration; before the fix this threw
    // SqliteException(1): duplicate column name: notifications_enabled.
    expect(await userVersion(db), db.schemaVersion);
  });

  test('v7 database lacking notifications_enabled gets the columns added',
      () async {
    final file = createVersion7Database(withNotificationsColumns: false);
    final db = openDatabase(file);
    addTearDown(db.close);

    expect(await userVersion(db), db.schemaVersion);

    final feedsColumns =
        await db.customSelect('PRAGMA table_info(feeds)').get();
    expect(
      feedsColumns.map((row) => row.read<String>('name')),
      contains('notifications_enabled'),
    );

    final settingsColumns =
        await db.customSelect('PRAGMA table_info(app_settings_table)').get();
    expect(
      settingsColumns.map((row) => row.read<String>('name')),
      contains('notifications_enabled'),
    );
  });

  test('v9 migration adds the timeline indexes', () async {
    final file = createVersion7Database(withNotificationsColumns: true);
    final db = openDatabase(file);
    addTearDown(db.close);

    expect(await userVersion(db), db.schemaVersion);
    expect(
      await indexNames(db),
      containsAll([
        'idx_feed_items_unread_summary',
        'idx_feed_items_account_read_published',
        'idx_feed_items_account_published',
        'idx_feed_items_published',
        'idx_feed_items_feed_published',
        'idx_tagged_items_tag_item',
      ]),
    );
  });

  test('the "all" timeline plan uses an index instead of a table scan',
      () async {
    final file = createVersion7Database(withNotificationsColumns: true);
    final db = openDatabase(file);
    addTearDown(db.close);

    final plan = await db
        .customSelect(
          'EXPLAIN QUERY PLAN SELECT * FROM feed_items '
          'WHERE account_id = 1 AND is_read = 0 '
          'ORDER BY published_at DESC LIMIT 30',
        )
        .get();
    final detail = plan.map((row) => row.read<String>('detail')).join(' | ');
    expect(
        detail, contains('USING INDEX idx_feed_items_account_read_published'));
    expect(detail, isNot(contains('TEMP B-TREE')));
  });

  Future<void> removePodcastPreferences(AppDatabase db) async {
    await db.customStatement('DROP TRIGGER enqueue_new_episode');
    await db.customStatement('DROP TRIGGER clear_show_preferences');
    await db.customStatement('DROP TABLE podcast_preferences');
  }

  Future<void> removeQueueSchema(AppDatabase db) async {
    await removePodcastPreferences(db);
    await db.customStatement('DROP TRIGGER clear_queue');
    await db.customStatement('DROP TABLE queued_episodes');
  }

  Future<void> removeListeningSchema(AppDatabase db) async {
    await removeQueueSchema(db);
    await db.customStatement('DROP TRIGGER clear_listening');
    await db.customStatement('DROP TABLE listening_positions');
  }

  Future<void> removeHistorySchema(AppDatabase db) async {
    await removeListeningSchema(db);
    await db.customStatement('DROP TRIGGER clear_history');
    await db.customStatement('DROP TABLE reading_history');
  }

  Future<void> removeAnchorSchema(AppDatabase db) async {
    await removeHistorySchema(db);
    await db.customStatement('DROP TABLE scroll_positions');
    await db.customStatement(oldScrollPositions);
  }

  Future<void> removeReadingSchema(AppDatabase db) async {
    await removeAnchorSchema(db);
    await db.customStatement('DROP TRIGGER clear_reading_position');
    await db.customStatement('DROP TABLE reading_positions');
  }

  Future<void> removeHomeSchema(AppDatabase db) async {
    await removeReadingSchema(db);
    for (final type in ['feed', 'folder', 'filter']) {
      await db.customStatement('DROP TRIGGER unpin_$type');
    }
    await db.customStatement('DROP TABLE home_entries');
  }

  test('v12 keeps subscriptions and ordered home pins survive reopening',
      () async {
    final file = File('${tempDir.path}/reeder.sqlite');
    final db = openDatabase(file);
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Daily',
          feedUrl: 'https://example.com/rss',
          createdAt: now,
          updatedAt: now,
        ));
    await db.into(db.folders).insert(FoldersCompanion.insert(
          name: 'Tech',
          createdAt: now,
          updatedAt: now,
        ));
    await removeHomeSchema(db);
    await db.customStatement('PRAGMA user_version = 12');
    await db.close();

    final upgraded = openDatabase(file);
    expect(await userVersion(upgraded), upgraded.schemaVersion);
    expect((await upgraded.select(upgraded.feeds).getSingle()).title, 'Daily');
    expect(await upgraded.select(upgraded.homeEntries).get(), isEmpty);
    for (final name in ['pin:folder_1', 'feeds', 'pin:feed_1', 'hideCounts']) {
      await upgraded.into(upgraded.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: 0, name: name),
          );
    }
    await upgraded.close();

    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    Future<List<String>> names() async => (await reopened
            .customSelect('SELECT name FROM home_entries ORDER BY id')
            .get())
        .map((row) => row.read<String>('name'))
        .toList();
    expect(
        await names(), ['pin:folder_1', 'feeds', 'pin:feed_1', 'hideCounts']);
    await reopened.delete(reopened.feeds).go();
    await reopened.delete(reopened.folders).go();
    expect(await names(), ['feeds', 'hideCounts']);
    await reopened.clearAll();
    expect(await names(), isEmpty);
  });

  test('v11 upgrade covers the home badge query without a sort', () async {
    final file = createVersion7Database(withNotificationsColumns: true);
    final db = openDatabase(file);
    await db.customStatement('DROP INDEX idx_feed_items_unread_summary');
    await removeHomeSchema(db);
    await db.customStatement('PRAGMA user_version = 11');
    await db.close();
    final upgraded = openDatabase(file);
    addTearDown(upgraded.close);
    expect(await userVersion(upgraded), upgraded.schemaVersion);
    final plan = await upgraded
        .customSelect(
          'EXPLAIN QUERY PLAN SELECT feed_id, content_type, count(id) FROM feed_items '
          'WHERE is_read = 0 GROUP BY account_id, feed_id, content_type',
        )
        .get();
    final details = plan.map((r) => r.read<String>('detail')).join();
    expect(details, contains('COVERING INDEX idx_feed_items_unread_summary'));
    expect(details, isNot(contains('TEMP B-TREE')));
  });

  test('v13 recalculates old Chinese and missing Reader estimates once', () async {
    final file = File('${tempDir.path}/estimates.sqlite');
    final legacy = openDatabase(file);
    for (final (id, body) in ['中' * 1000, 'word ' * 3000, '<img>', '短'].indexed) {
      await legacy.customStatement('''
        INSERT INTO feed_items(id, feed_id, url, title, content, published_at, fetched_at,
          created_at, word_count, reading_time_minutes, is_starred, account_id)
        VALUES (?, 1, ?, 'Title', ?, 1, 1, 1, ?, ?, 1, ?)
      ''', [id + 1, 'url$id', body, id == 0 ? 1 : null, id == 0 ? 1 : null, id == 1 ? 8 : null]);
    }
    await removeReadingSchema(legacy);
    await legacy.customStatement('DROP INDEX idx_pending_estimates');
    await legacy.customStatement('PRAGMA user_version = 13');
    await legacy.close();
    final upgraded = openDatabase(file);
    await backfillReadingEstimates(upgraded);
    await upgraded.close();
    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    await backfillReadingEstimates(reopened);
    final rows = await reopened.select(reopened.feedItems).get();
    expect(rows.map((row) => row.readingTimeMinutes), [5, 15, null, null]);
    expect(rows.map((row) => row.wordCount), [1000, 3000, 0, 1]);
    expect(rows[1].accountId, 8);
    expect(rows.every((row) => row.isStarred), isTrue);
  });

  test('v14 upgrade retains reading positions on reopen and deletes with article', () async {
    final file = File('${tempDir.path}/progress.sqlite');
    final legacy = openDatabase(file);
    final now = DateTime.now();
    final id = await legacy.into(legacy.feedItems).insert(FeedItemsCompanion.insert(
      title: 'Story', feedId: 1, url: 'local', publishedAt: now, fetchedAt: now, createdAt: now,
    ));
    await removeReadingSchema(legacy);
    await legacy.customStatement('PRAGMA user_version = 14');
    await legacy.close();
    final upgraded = openDatabase(file);
    final position = ReadingPosition(articleId: id, fraction: .35, anchor: 'Paragraph',
        anchorOffset: -8, readerView: false, updatedMs: 2000);
    await upgraded.into(upgraded.readingPositions).insert(position);
    await upgraded.close();
    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    expect(await reopened.select(reopened.readingPositions).getSingle(), position);
    await reopened.delete(reopened.feedItems).go();
    expect(await reopened.select(reopened.readingPositions).get(), isEmpty);
  });

  test('v15 unscoped pixels do not become a new account anchor', () async {
    final file = File('${tempDir.path}/anchor.sqlite');
    final legacy = openDatabase(file);
    await removeAnchorSchema(legacy);
    await legacy.customStatement("INSERT INTO scroll_positions (timeline_id, scroll_offset, saved_at) VALUES ('articles', 900, 1)");
    await legacy.customStatement('PRAGMA user_version = 15');
    await legacy.close();
    final upgraded = openDatabase(file);
    addTearDown(upgraded.close);
    final old = await upgraded.select(upgraded.scrollPositions).getSingle();
    expect(old.itemOffset, isNull);
    expect(old.itemDate, isNull);
    expect(old.scrollOffset, 900);
  });

  test('v16 creates history, retains visits on reopen and removes deleted items', () async {
    final file = File('${tempDir.path}/history.sqlite');
    final legacy = openDatabase(file);
    final now = DateTime.now();
    final id = await legacy.into(legacy.feedItems).insert(FeedItemsCompanion.insert(
      title: 'Story', feedId: 1, url: 'local', publishedAt: now, fetchedAt: now, createdAt: now,
    ));
    await removeHistorySchema(legacy);
    await legacy.customStatement('PRAGMA user_version = 16');
    await legacy.close();
    final upgraded = openDatabase(file);
    await upgraded.into(upgraded.readingHistory).insert(HistoryVisit(articleId: id, day: '2026-12-16', openedMs: 1));
    await upgraded.close();
    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    expect((await reopened.select(reopened.readingHistory).getSingle()).articleId, id);
    await reopened.delete(reopened.feedItems).go();
    expect(await reopened.select(reopened.readingHistory).get(), isEmpty);
  });

  test('v17 upgrades and reopens per-episode progress, with article cleanup', () async {
    final file = File('${tempDir.path}/episode.sqlite');
    final legacy = openDatabase(file);
    final now = DateTime.now();
    final id = await legacy.into(legacy.feedItems).insert(FeedItemsCompanion.insert(
      title: 'Episode', feedId: 1, url: 'episode', publishedAt: now, fetchedAt: now, createdAt: now,
    ));
    await removeListeningSchema(legacy);
    await legacy.customStatement('PRAGMA user_version = 17');
    await legacy.close();
    final upgraded = openDatabase(file);
    final saved = EpisodeProgress(articleId: id, positionMs: 1338000, durationMs: 2400000, completed: false, updatedMs: 1);
    await upgraded.into(upgraded.listeningPositions).insert(saved);
    await upgraded.close();
    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    expect(await reopened.select(reopened.listeningPositions).getSingle(), saved);
    await reopened.delete(reopened.feedItems).go();
    expect(await reopened.select(reopened.listeningPositions).get(), isEmpty);
  });

  test('v18 Reader enclosures enter the podcast timeline without losing read status', () async {
    final file = File('${tempDir.path}/enclosures.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement("INSERT INTO feed_items (feed_id, title, url, audio_url, published_at, fetched_at, created_at, is_read) VALUES (1, 'Show', 'show', 'audio.mp3', 1, 1, 1, 1)");
    await removeQueueSchema(legacy);
    await legacy.customStatement('PRAGMA user_version = 18');
    await legacy.close();
    final upgraded = openDatabase(file);
    addTearDown(upgraded.close);
    final audio = await upgraded.select(upgraded.feedItems).getSingle();
    expect(audio.contentType.name, 'audio');
    expect(audio.isRead, isTrue);
  });

  test('v19 queue order survives reopening and deletion removes queued entries', () async {
    final file = File('${tempDir.path}/queue.sqlite');
    final legacy = openDatabase(file);
    await removeQueueSchema(legacy);
    await legacy.customStatement('PRAGMA user_version = 19');
    await legacy.close();
    final upgraded = openDatabase(file);
    for (final id in [1, 2]) {
      await upgraded.customStatement("INSERT INTO feed_items (id,feed_id,title,url,published_at,fetched_at,created_at) VALUES (?,1,'audio',?,1,1,1)", [id,'url$id']);
      await upgraded.into(upgraded.queuedEpisodes).insert(QueuedEpisode(articleId: id, sortOrder: -id));
    }
    await upgraded.close();
    final reopened = openDatabase(file);
    addTearDown(reopened.close);
    expect(await reopened.customSelect('SELECT article_id FROM queued_episodes ORDER BY sort_order').map((r) => r.read<int>('article_id')).get(), [2, 1]);
    await reopened.delete(reopened.feedItems).go();
    expect(await reopened.select(reopened.queuedEpisodes).get(), isEmpty);
  });

  test('v20 retains queue and clears podcast preferences on unsubscribe', () async {
    final file = File('${tempDir.path}/prefs.sqlite');
    final legacy = openDatabase(file);
    await removePodcastPreferences(legacy);
    await legacy.customStatement("INSERT INTO feeds (id,title,feed_url,created_at,updated_at) VALUES (1,'Show','feed',1,1)");
    await legacy.into(legacy.queuedEpisodes).insert(const QueuedEpisode(articleId: 1, sortOrder: 0));
    await legacy.customStatement('PRAGMA user_version = 20');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.select(db.queuedEpisodes).getSingle()).articleId, 1);
    await db.customStatement('INSERT INTO podcast_preferences (feed_id) VALUES (1)');
    await db.delete(db.feeds).go();
    expect(await db.select(db.podcastPreferences).get(), isEmpty);
  });

  test('v21 keeps title search working while old bodies are indexed', () async {
    final file = File('${tempDir.path}/search.sqlite');
    final legacy = openDatabase(file);
    for (final name in ['search_insert', 'search_update', 'search_delete']) {
      await legacy.customStatement('DROP TRIGGER $name');
    }
    await legacy.customStatement('DROP TABLE article_search');
    await legacy.customStatement('DROP TABLE search_pending');
    await legacy.customStatement("INSERT INTO feed_items (feed_id,title,url,content,published_at,fetched_at,created_at) VALUES (1,'Test','post','<p>正文关键字</p>',1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 21');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final source = ArticleLocalDataSource(db: db);
    expect(await source.search('Test', options: const SearchOptions(field: SearchField.title)), hasLength(1));
    expect(await db.customSelect('SELECT id FROM search_pending').get(), hasLength(1));
    expect((await source.search('关键字')).single.summary, contains('正文关键字'));
    expect(await db.customSelect('SELECT id FROM search_pending').get(), isEmpty);
    await db.clearAll();
    expect(await db.customSelect('SELECT rowid FROM article_search').get(), isEmpty);
  });

  test('v22 keeps existing filters without saved search conditions', () async {
    final file = File('${tempDir.path}/filter.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement("INSERT INTO filters(name,created_at,updated_at) VALUES ('old',1,1)");
    await legacy.customStatement('''CREATE TABLE old_filters AS SELECT id,name,account_id,
      include_keywords,exclude_keywords,media_types,feed_types,match_whole_word,
      sort_order,created_at,updated_at FROM filters''');
    await legacy.customStatement('DROP TABLE filters');
    await legacy.customStatement('ALTER TABLE old_filters RENAME TO filters');
    await legacy.customStatement('PRAGMA user_version = 22');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final filter = await db.select(db.filters).getSingle();
    expect(filter.name, 'old');
    expect(filter.savedSearch, isNull);
  });

  test('v23 keeps favorites with unknown dates out of recent favorites', () async {
    final file = File('${tempDir.path}/favorites.sqlite');
    final legacy = openDatabase(file);
    for (final trigger in ['star_INSERT','star_UPDATE','unstar_item','delete_favorite']) {
      await legacy.customStatement('DROP TRIGGER $trigger');
    }
    await legacy.customStatement('DROP TABLE favorite_dates');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,is_starred,published_at,fetched_at,created_at) VALUES(1,'old','old',1,1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 23');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.select(db.feedItems).getSingle()).isStarred,isTrue);
    expect(await db.customSelect('SELECT * FROM favorite_dates').get(), isEmpty);
    await db.customStatement('UPDATE feed_items SET is_starred=0');
    await db.customStatement('UPDATE feed_items SET is_starred=1');
    expect(await db.customSelect('SELECT * FROM favorite_dates').get(), hasLength(1));
    await db.clearAll();
    expect(await db.customSelect('SELECT * FROM favorite_dates').get(),isEmpty);
  });

  test('v24 same URL may come from two feeds without losing the original state', () async {
    final file = File('${tempDir.path}/links.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP INDEX idx_feed_items_local_url');
    await legacy.customStatement('CREATE UNIQUE INDEX idx_feed_items_local_url ON feed_items(url) WHERE account_id IS NULL');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,is_starred,published_at,fetched_at,created_at) VALUES(1,'old','link',1,1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 24');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    const sql = "INSERT INTO feed_items(feed_id,title,url,published_at,fetched_at,created_at) VALUES(2,'new','link',2,2,2)";
    await db.customStatement(sql);
    await expectLater(db.customStatement(sql),throwsA(isA<Exception>()));
    expect((await db.select(db.feedItems).get()).singleWhere((i) => i.isStarred).feedId,1);
  });

  test('v25 upgrades with an empty article cache and preserves feed content', () async {
    final file = File('${tempDir.path}/prefetch.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER delete_article_cache');
    await legacy.customStatement('DROP TABLE article_cache');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,content,published_at,fetched_at,created_at) VALUES(1,'old','url','rss',1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 25');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.select(db.feedItems).getSingle()).content,'rss');
    expect(await db.customSelect('SELECT * FROM article_cache').get(),isEmpty);
    await db.customStatement("INSERT INTO article_cache VALUES(1,'cached')");
    await db.delete(db.feedItems).go();
    expect(await db.customSelect('SELECT * FROM article_cache').get(),isEmpty);
  });

  test('v26 upgrades with no downloads and drops download metadata with the episode', () async {
    final file = File('${tempDir.path}/downloads.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER delete_episode_download');
    await legacy.customStatement('DROP TABLE episode_downloads');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,audio_url,published_at,fetched_at,created_at) VALUES(1,'old','url','audio',1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 26');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.select(db.feedItems).getSingle()).audioUrl, 'audio');
    expect(await db.customSelect('SELECT * FROM episode_downloads').get(), isEmpty);
    await db.customStatement("INSERT INTO episode_downloads(article_id,url) VALUES(1,'audio')");
    await db.delete(db.feedItems).go();
    expect(await db.customSelect('SELECT * FROM episode_downloads').get(), isEmpty);
  });

  test('v27 preserves show settings and keeps automatic downloads off', () async {
    final file = File('${tempDir.path}/automatic.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TABLE podcast_preferences');
    await legacy.customStatement('CREATE TABLE podcast_preferences(feed_id INTEGER PRIMARY KEY, speed REAL, intro INTEGER, outro INTEGER, rewind INTEGER, auto_queue INTEGER)');
    await legacy.customStatement('INSERT INTO podcast_preferences VALUES(1,1.5,45,0,0,1)');
    await legacy.customStatement('PRAGMA user_version = 27');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final show = await db.select(db.podcastPreferences).getSingle();
    expect(show.speed, 1.5);
    expect(show.autoQueue, isTrue);
    expect(show.downloadLimit, 0);
    expect(show.cleanPlayed, isFalse);
    expect(show.skipSilence || show.enhanceVoice || show.levelVolume, isFalse);
  });

  test('v28 adds empty private excerpts without modifying the source article', () async {
    final file = File('${tempDir.path}/excerpts.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER delete_account_excerpts');
    await legacy.customStatement('DROP TABLE excerpts');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,content,published_at,fetched_at,created_at) VALUES(1,'old','url','old text',1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 28');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.select(db.feedItems).getSingle()).content,'old text');
    expect(await db.customSelect('SELECT * FROM excerpts').get(),isEmpty);
  });

  test('v29 retains text excerpts and deduplicates only timestamps', () async {
    final file = File('${tempDir.path}/timestamps.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TABLE excerpts');
    await legacy.customStatement('CREATE TABLE excerpts(id INTEGER PRIMARY KEY, scope INTEGER, article_id INTEGER,quote TEXT)');
    await legacy.customStatement("INSERT INTO excerpts VALUES(1,0,1,'text')");
    await legacy.customStatement('PRAGMA user_version = 29');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect((await db.customSelect('SELECT quote FROM excerpts').getSingle()).read<String>('quote'),'text');
    await db.customStatement("INSERT INTO excerpts(scope,article_id,quote) VALUES(0,1,'more')");
    await db.customStatement('INSERT OR IGNORE INTO excerpts(scope,article_id,second) VALUES(0,1,1338),(0,1,1338)');
    expect(await db.customSelect('SELECT id FROM excerpts').get(),hasLength(3));
  });

  test('v30 adds empty labels without changing a timestamp and note', () async {
    final file = File('${tempDir.path}/labels.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TABLE excerpts');
    await legacy.customStatement('CREATE TABLE excerpts(id INTEGER PRIMARY KEY, scope INTEGER, article_id INTEGER, second INTEGER,note TEXT)');
    await legacy.customStatement("INSERT INTO excerpts VALUES(1,0,2,1338,'kept')");
    await legacy.customStatement('PRAGMA user_version = 30');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final row = await db.customSelect('SELECT * FROM excerpts').getSingle();
    expect(row.read<int>('second'),1338);
    expect(row.read<String>('note'),'kept');
    expect(row.read<String>('labels'),isEmpty);
  });

  test('v31 starts usage totals empty and preserves read and starred state', () async {
    final file = File('${tempDir.path}/usage.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER delete_account_usage');
    await legacy.customStatement('DROP TABLE usage_totals');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,is_read,is_starred,published_at,fetched_at,created_at) VALUES(1,'old','url',1,1,1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 31');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect(await db.customSelect('SELECT * FROM usage_totals').get(),isEmpty);
    final article=await db.select(db.feedItems).getSingle();
    expect(article.isRead && article.isStarred,isTrue);
  });

  test('v34 adds empty cleanup records without removing articles', () async {
    final file = File('${tempDir.path}/retention.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER forget_pruned_feed');
    await legacy.customStatement('DROP TRIGGER restore_pruned_article');
    await legacy.customStatement('DROP TABLE pruned_articles');
    await legacy.customStatement("INSERT INTO feed_items(feed_id,title,url,is_read,published_at,fetched_at,created_at) VALUES(1,'old','url',1,1,1,1)");
    await legacy.customStatement('PRAGMA user_version = 34');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect(await db.customSelect('SELECT * FROM pruned_articles').get(), isEmpty);
    expect((await db.select(db.feedItems).getSingle()).title, 'old');
  });

  test('v35 preserves the existing reading settings, including old defaults', () async {
    final file = File('${tempDir.path}/reading.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TABLE app_settings_table');
    await legacy.customStatement('CREATE TABLE app_settings_table (id INTEGER PRIMARY KEY, font_size_level INTEGER, line_height_level INTEGER, max_content_width REAL)');
    await legacy.customStatement('INSERT INTO app_settings_table(id,font_size_level,line_height_level,max_content_width) VALUES (0,3,2,720)');
    await legacy.customStatement('PRAGMA user_version = 35');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final row = await db.customSelect('SELECT * FROM app_settings_table').getSingle();
    expect(row.data, {'id': 0, 'reading_layout': null, 'font_size_level': 3,
      'line_height_level': 2, 'max_content_width': 720,
      'swipe_left_action': 'toggle_read',
      'swipe_right_action': 'toggle_star',
      'swipe_left_long_action': 'none',
      'swipe_right_long_action': 'none'});
  });

  test('v38 preserves visits and daily totals without guessing article progress or hours', () async {
    final file = File('${tempDir.path}/report.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TRIGGER delete_account_reading');
    await legacy.customStatement('DROP TRIGGER clear_article_usage');
    await legacy.customStatement('DROP TABLE reading_usage');
    await legacy.customStatement('DROP TABLE reading_hourly');
    await legacy.customStatement("INSERT INTO usage_totals VALUES (0,1,'2026-12-11',30000,0)");
    await legacy.customStatement("INSERT INTO reading_history VALUES (1,'2026-12-11',1)");
    await legacy.customStatement('PRAGMA user_version = 38');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    expect(await db.customSelect('SELECT * FROM reading_usage').get(), isEmpty);
    expect(await db.customSelect('SELECT * FROM reading_hourly').get(), isEmpty);
    expect((await db.customSelect('SELECT read_ms FROM usage_totals').getSingle()).read<int>('read_ms'), 30000);
    expect((await db.select(db.readingHistory).getSingle()).articleId, 1);
  });

  test('v37 keeps configured short swipes and adds long swipes off', () async {
    final file = File('${tempDir.path}/swipe.sqlite');
    final legacy = openDatabase(file);
    await legacy.customStatement('DROP TABLE app_settings_table');
    await legacy.customStatement('CREATE TABLE app_settings_table (id INTEGER PRIMARY KEY, font_size_level INTEGER, line_height_level INTEGER, max_content_width REAL, swipe_left_action TEXT NOT NULL DEFAULT \'toggle_read\', swipe_right_action TEXT NOT NULL DEFAULT \'toggle_star\')');
    await legacy.customStatement("INSERT INTO app_settings_table(id,font_size_level,line_height_level,max_content_width,swipe_left_action,swipe_right_action) VALUES (0,3,2,720,'later','next_article')");
    await legacy.customStatement('PRAGMA user_version = 37');
    await legacy.close();
    final db = openDatabase(file);
    addTearDown(db.close);
    final row = await db.customSelect(
      'SELECT swipe_left_action, swipe_right_action, swipe_left_long_action, '
      'swipe_right_long_action FROM app_settings_table').getSingle();
    expect(row.data, {
      'swipe_left_action': 'later',
      'swipe_right_action': 'next_article',
      'swipe_left_long_action': 'none',
      'swipe_right_long_action': 'none',
    });
  });

  test('a fresh database ships with the same indexes', () async {
    final db = AppDatabase.forTesting();
    addTearDown(db.close);
    // Force the onCreate migration to run.
    await db.customSelect('SELECT 1').get();

    expect(
      await indexNames(db),
      containsAll([
        'idx_feed_items_account_read_published',
        'idx_feed_items_feed_published',
        'idx_tagged_items_tag_item',
        'idx_remote_id_mappings_entity',
      ]),
    );
  });

  group('v10: remote id mappings', () {
    test('collapses duplicate mappings and adds the unique index', () async {
      final file = createVersion9DatabaseWithDuplicateMappings();
      final db = openDatabase(file);
      addTearDown(db.close);

      expect(await userVersion(db), db.schemaVersion);
      expect(await indexNames(db), contains('idx_remote_id_mappings_entity'));

      final rows = await db
          .customSelect('SELECT local_id, remote_id FROM remote_id_mappings')
          .get();
      expect(rows.length, 2);
      expect(
        rows.map((r) => r.read<String>('remote_id')),
        containsAll([
          'feed/http://example.com/rss',
          'tag:google.com,2005:reader/item/abc',
        ]),
      );
    });

    test('upsertMapping overwrites instead of appending', () async {
      await AppDatabase.initializeForTesting();
      addTearDown(AppDatabase.shutdown);
      final ds = SyncLocalDataSource();

      for (var i = 0; i < 3; i++) {
        await ds.upsertMapping(RemoteIdMappingsCompanion.insert(
          accountId: 1,
          localType: 'feed',
          localId: 7,
          remoteId: 'feed/http://example.com/rss$i',
        ));
      }

      final db = AppDatabase.instance;
      final rows = await db
          .customSelect('SELECT remote_id FROM remote_id_mappings')
          .get();
      expect(rows.length, 1);
      expect(rows.single.read<String>('remote_id'),
          'feed/http://example.com/rss2');
    });
  });

  group('v11: per-account feed / article URLs', () {
    /// A v10 database holding one feed and one article for account 1.
    File createVersion10DatabaseWithRows() {
      final file = createVersion7Database(withNotificationsColumns: true);
      final db = sqlite3.open(file.path);
      addTearDown(db.dispose);
      db.execute(
        "INSERT INTO feeds (id, title, feed_url, account_id, created_at, "
        "updated_at) VALUES (?, ?, ?, ?, ?, ?)",
        [1, '测试日报', 'http://news.example/rss', 1, 1700000000, 1700000000],
      );
      db.execute(
        "INSERT INTO feed_items (id, feed_id, title, url, published_at, "
        "fetched_at, account_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        [
          1,
          1,
          '第一篇',
          'http://news.example/rss/1',
          1700000000,
          1700000000,
          1,
          1700000000
        ],
      );
      db.execute('PRAGMA user_version = 10');
      return file;
    }

    test('drops the global UNIQUE on feed / article URLs, keeping the rows',
        () async {
      final file = createVersion10DatabaseWithRows();
      final db = openDatabase(file);
      addTearDown(db.close);

      expect(await userVersion(db), db.schemaVersion);

      expect(
        await indexNames(db),
        containsAll([
          'idx_feeds_account_feed_url',
          'idx_feeds_local_feed_url',
          'idx_feed_items_account_url',
          'idx_feed_items_local_url',
          // Recreated by the migration after the tables were rebuilt.
          'idx_feed_items_account_read_published',
        ]),
      );

      final feeds = await db.customSelect('SELECT title FROM feeds').get();
      expect(feeds.single.read<String>('title'), '测试日报');
      final items = await db.customSelect('SELECT title FROM feed_items').get();
      expect(items.single.read<String>('title'), '第一篇');
    });

    test('two accounts can keep the same feed and article URL', () async {
      final file = createVersion10DatabaseWithRows();
      final db = openDatabase(file);
      addTearDown(db.close);

      // The point of v11: a second account subscribing to the same feed used to
      // die with "UNIQUE constraint failed: feeds.feed_url".
      await db.customStatement(
        "INSERT INTO feeds (id, title, feed_url, account_id, created_at, "
        "updated_at) VALUES (2, 'dup title', 'http://news.example/rss', 2, "
        "1700000001, 1700000001)",
      );
      await db.customStatement(
        "INSERT INTO feed_items (id, feed_id, title, url, published_at, "
        "fetched_at, account_id, created_at) VALUES "
        "(2, 2, 'dup title', 'http://news.example/rss/1', 1700000000, "
        "1700000000, 2, 1700000001)",
      );

      final feeds =
          await db.customSelect('SELECT count(*) AS c FROM feeds').get();
      expect(feeds.single.read<int>('c'), 2);
      final items =
          await db.customSelect('SELECT count(*) AS c FROM feed_items').get();
      expect(items.single.read<int>('c'), 2);
    });

    test('the same account still cannot duplicate a feed or article URL',
        () async {
      final file = createVersion10DatabaseWithRows();
      final db = openDatabase(file);
      addTearDown(db.close);

      await expectLater(
        db.customStatement(
          "INSERT INTO feeds (id, title, feed_url, account_id, created_at, "
          "updated_at) VALUES (3, 'dup', 'http://news.example/rss', 1, "
          "1700000002, 1700000002)",
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        db.customStatement(
          "INSERT INTO feed_items (id, feed_id, title, url, published_at, "
          "fetched_at, account_id, created_at) VALUES "
          "(3, 1, 'dup', 'http://news.example/rss/1', 1700000000, 1700000000, "
          "1, 1700000002)",
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('local-mode rows (NULL account) keep their own uniqueness', () async {
      final file = createVersion10DatabaseWithRows();
      final db = openDatabase(file);
      addTearDown(db.close);

      // SQLite treats NULLs as distinct, so the partial index has to catch this.
      await db.customStatement(
        "INSERT INTO feeds (id, title, feed_url, account_id, created_at, "
        "updated_at) VALUES (10, 'local', 'http://local.example/rss', NULL, "
        "1700000003, 1700000003)",
      );
      await expectLater(
        db.customStatement(
          "INSERT INTO feeds (id, title, feed_url, account_id, created_at, "
          "updated_at) VALUES (11, 'local2', 'http://local.example/rss', NULL, "
          "1700000004, 1700000004)",
        ),
        throwsA(isA<Exception>()),
      );
    });
  });
}

Future<List<String>> indexNames(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
      )
      .get();
  return rows.map((row) => row.read<String>('name')).toList();
}
