import 'dart:developer' as developer;
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../../data/models/feed.dart';
import '../../data/models/feed_item.dart';
import '../../data/models/folder.dart';
import '../../data/models/tag.dart';
import '../../data/models/filter.dart';
import '../../data/models/home_entry.dart';
import '../../data/datasources/local/article_search.dart';
import '../../data/models/podcast_preference.dart';
import '../../data/models/queued_episode.dart';
import '../../data/models/listening_position.dart';
import '../../data/models/reading_history.dart';
import '../../data/models/reading_position.dart';
import '../../data/models/scroll_position.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/sync_account.dart';
import '../../data/models/sync_queue_item.dart';
import '../../data/models/remote_id_mapping.dart';

part 'app_database.g.dart';

/// Manages Drift (SQLite) database initialization and access.
///
/// Call [initialize] once at app startup before using the database.
/// Access the database instance via [instance].
///
/// Performance targets:
/// - All queries should complete in < 50ms
/// - Database initialization should complete in < 500ms
@DriftDatabase(tables: [
  Feeds,
  FeedItems,
  Tags,
  TaggedItems,
  Folders,
  Filters,
  HomeEntries,
  ScrollPositions,
  ReadingPositions,
  ReadingHistory,
  ListeningPositions,
  QueuedEpisodes,
  PodcastPreferences,
  AppSettingsTable,
  SyncAccounts,
  SyncQueueItems,
  RemoteIdMappings,
])
class AppDatabase extends _$AppDatabase {
  static AppDatabase? _instance;

  AppDatabase._() : super(_openConnection());

  /// Reuse the open Drift connection in a sync worker.
  AppDatabase.connect(DatabaseConnection super.e);

  /// Returns the database instance.
  ///
  /// Throws if [initialize] has not been called.
  static AppDatabase get instance {
    assert(_instance != null, 'AppDatabase.initialize() must be called first');
    return _instance!;
  }

  /// Whether the database has been initialized.
  static bool get isInitialized => _instance != null;

  @override
  int get schemaVersion => 39;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _createIndexes();
          await customStatement(_pendingEstimates);
          await customStatement(_clearReadingPosition);
          await customStatement(_clearHistory);
          await customStatement(_clearListening);
          await customStatement(_clearQueue);
          await _createPodcastTriggers();
          await ArticleSearch.create(this);
          await _createFavoriteDates();
          await _createArticleCache();
          await _createDownloads();
          await _createExcerpts();
          await _createUsage();
          await _createReadingUsage();
          await _createPrunedArticles();
          await _createPinCleanupTriggers();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await m.createTable(syncAccounts);
            await m.createTable(syncQueueItems);
            await m.createTable(remoteIdMappings);
          }
          if (from < 3) {
            // Add accountId column to all core tables for multi-account data isolation
            await customStatement(
                'ALTER TABLE feeds ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE feed_items ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE folders ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE tags ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE tagged_items ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE filters ADD COLUMN account_id INTEGER');
            await customStatement(
                'ALTER TABLE scroll_positions ADD COLUMN account_id INTEGER');

            // Recreate tables that had unique constraints removed
            // For folders: remove unique constraint on name
            // For tags: remove unique constraint on name
            // For filters: remove unique constraint on name
            // For scroll_positions: remove unique constraint on timeline_id
            // Note: SQLite doesn't support DROP CONSTRAINT, so we recreate tables

            // Recreate folders table without unique constraint on name
            await customStatement(
                'CREATE TABLE folders_new (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon_name TEXT, account_id INTEGER, sort_order INTEGER NOT NULL DEFAULT 0, is_expanded INTEGER NOT NULL DEFAULT 1, unread_count INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
            await customStatement(
                'INSERT INTO folders_new SELECT id, name, icon_name, account_id, sort_order, is_expanded, unread_count, created_at, updated_at FROM folders');
            await customStatement('DROP TABLE folders');
            await customStatement('ALTER TABLE folders_new RENAME TO folders');

            // Recreate tags table without unique constraint on name
            await customStatement(
                'CREATE TABLE tags_new (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon_name TEXT, account_id INTEGER, is_built_in INTEGER NOT NULL DEFAULT 0, is_shared INTEGER NOT NULL DEFAULT 0, shared_feed_url TEXT, item_count INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)');
            await customStatement(
                'INSERT INTO tags_new SELECT id, name, icon_name, account_id, is_built_in, is_shared, shared_feed_url, item_count, sort_order, created_at FROM tags');
            await customStatement('DROP TABLE tags');
            await customStatement('ALTER TABLE tags_new RENAME TO tags');

            // Recreate filters table without unique constraint on name
            await customStatement(
                'CREATE TABLE filters_new (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, account_id INTEGER, include_keywords TEXT NOT NULL DEFAULT \'[]\', exclude_keywords TEXT NOT NULL DEFAULT \'[]\', media_types TEXT NOT NULL DEFAULT \'[]\', feed_types TEXT NOT NULL DEFAULT \'[]\', match_whole_word INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
            await customStatement(
                'INSERT INTO filters_new SELECT id, name, account_id, include_keywords, exclude_keywords, media_types, feed_types, match_whole_word, sort_order, created_at, updated_at FROM filters');
            await customStatement('DROP TABLE filters');
            await customStatement('ALTER TABLE filters_new RENAME TO filters');

            // Recreate scroll_positions table without unique constraint on timeline_id
            await customStatement(
                'CREATE TABLE scroll_positions_new (id INTEGER PRIMARY KEY AUTOINCREMENT, timeline_id TEXT NOT NULL, account_id INTEGER, last_item_id INTEGER, scroll_offset REAL NOT NULL DEFAULT 0.0, saved_at INTEGER NOT NULL)');
            await customStatement(
                'INSERT INTO scroll_positions_new SELECT id, timeline_id, account_id, last_item_id, scroll_offset, saved_at FROM scroll_positions');
            await customStatement('DROP TABLE scroll_positions');
            await customStatement(
                'ALTER TABLE scroll_positions_new RENAME TO scroll_positions');
          }
          if (from < 4) {
            await customStatement(
                'ALTER TABLE app_settings_table ADD COLUMN hide_read_feeds INTEGER NOT NULL DEFAULT 0');
          }
          if (from < 5) {
            await customStatement(
                'ALTER TABLE app_settings_table ADD COLUMN hide_read_articles INTEGER NOT NULL DEFAULT 1');
          }
          if (from < 6) {
            await customStatement(
                'ALTER TABLE app_settings_table ADD COLUMN default_fullscreen_reading INTEGER NOT NULL DEFAULT 0');
          }
          if (from < 7) {
            // Recreate scroll_positions with a UNIQUE constraint on timeline_id
            // (matches the Drift table definition). Dedupe first, keeping the
            // latest row per timeline_id (max id as a tiebreak-free proxy for
            // recency), so the UNIQUE copy below does not fail.
            await customStatement(
              'DELETE FROM scroll_positions WHERE id NOT IN '
              '(SELECT MAX(id) FROM scroll_positions GROUP BY timeline_id)',
            );
            await customStatement(
              'CREATE TABLE scroll_positions_new '
              '(id INTEGER PRIMARY KEY AUTOINCREMENT, '
              'timeline_id TEXT NOT NULL UNIQUE, '
              'account_id INTEGER, '
              'last_item_id INTEGER, '
              'scroll_offset REAL NOT NULL DEFAULT 0.0, '
              'saved_at INTEGER NOT NULL)',
            );
            await customStatement(
              'INSERT INTO scroll_positions_new '
              '(id, timeline_id, account_id, last_item_id, scroll_offset, saved_at) '
              'SELECT id, timeline_id, account_id, last_item_id, scroll_offset, saved_at '
              'FROM scroll_positions',
            );
            await customStatement('DROP TABLE scroll_positions');
            await customStatement(
              'ALTER TABLE scroll_positions_new RENAME TO scroll_positions',
            );
          }
          if (from < 8) {
            // Per-feed + app-level notifications toggles. Commit 03bc53b added
            // the Drift columns without bumping the schema version, so
            // databases created on that build (recorded as version 7) already
            // have them — guard each ALTER or startup fails with
            // "duplicate column name".
            Future<bool> hasColumn(String table) async {
              final info =
                  await customSelect('PRAGMA table_info($table)').get();
              return info.any(
                  (row) => row.read<String>('name') == 'notifications_enabled');
            }

            if (!await hasColumn('feeds')) {
              await customStatement(
                  'ALTER TABLE feeds ADD COLUMN notifications_enabled INTEGER NOT NULL DEFAULT 0');
            }
            if (!await hasColumn('app_settings_table')) {
              await customStatement(
                  'ALTER TABLE app_settings_table ADD COLUMN notifications_enabled INTEGER NOT NULL DEFAULT 0');
            }
          }
          if (from < 9) {
            await _createIndexes();
          }
          if (from < 10) {
            // v10: one mapping row per local entity.
            //
            // `remote_id_mappings` had no unique key, and `upsertMapping` used
            // `insertOnConflictUpdate`, which only matches the auto-increment
            // primary key — so every sync appended another row per feed /
            // article / folder (seen on device: 3 and 6 duplicates for the same
            // remote id). Lookups then returned an arbitrary row.
            //
            // Collapse the duplicates, then let the unique index make the
            // upsert in SyncLocalDataSource work as intended.
            await customStatement(
              'DELETE FROM remote_id_mappings WHERE id NOT IN '
              '(SELECT MAX(id) FROM remote_id_mappings '
              'GROUP BY account_id, local_type, local_id)',
            );
            final index = allSchemaEntities.whereType<Index>().firstWhere(
                (i) => i.entityName == 'idx_remote_id_mappings_entity');
            await m.create(index);
          }
          if (from < 11) {
            // v11: feed / article URLs are unique *per account*.
            //
            // `feeds.feed_url` and `feed_items.url` carried a global UNIQUE, so
            // a second account subscribing to the same feed died during its
            // full sync with "UNIQUE constraint failed: feeds.feed_url" — and
            // the rows it left behind then broke the first account's
            // incremental sync as well (reproduced on device). Recreate both
            // tables from the current Drift definition (no inline UNIQUE) and
            // add per-account unique indexes; local-mode rows (NULL account)
            // keep their uniqueness through the partial indexes created in
            // [_createIndexes].
            //
            // `TableMigration` is flagged experimental, but it is the supported
            // way to change constraints without hand-copying 20+ columns.
            // ignore: experimental_member_use
            await m.alterTable(TableMigration(feeds));
            // ignore: experimental_member_use
            await m.alterTable(TableMigration(feedItems));

            // Recreating the tables dropped their secondary indexes; this also
            // creates the partial unique indexes for local-mode rows.
            await _createIndexes();
          } else if (from < 12) {
            await customStatement(_unreadIndex);
          }
          if (from < 13) {
            await m.createTable(homeEntries);
            await _createPinCleanupTriggers();
          }
          if (from < 14) {
            // Legacy whitespace counts misclassified unspaced Chinese as one word.
            await customStatement('UPDATE feed_items SET word_count = NULL, '
                'reading_time_minutes = NULL WHERE word_count IS NOT NULL '
                'OR reading_time_minutes IS NOT NULL');
            await customStatement(_pendingEstimates);
          }
          if (from < 15) {
            await m.createTable(readingPositions);
            await customStatement(_clearReadingPosition);
          }
          if (from < 16) {
            await m.addColumn(scrollPositions, scrollPositions.itemOffset);
            await m.addColumn(scrollPositions, scrollPositions.itemDate);
          }
          if (from < 17) {
            await m.createTable(readingHistory);
            await customStatement(_clearHistory);
          }
          if (from < 18) {
            await m.createTable(listeningPositions);
            await customStatement(_clearListening);
          }
          if (from < 19) {
            // Reader previously stored audio enclosures with the default article type.
            await customStatement("UPDATE feed_items SET content_type = 1 WHERE content_type = 0 AND audio_url <> ''");
          }
          if (from < 20) {
            await m.createTable(queuedEpisodes);
            await customStatement(_clearQueue);
          }
          if (from < 21) {
            await m.createTable(podcastPreferences);
            await _createPodcastTriggers();
          }
          if (from < 22) await ArticleSearch.create(this);
          if (from < 23) {
            final columns = await customSelect('PRAGMA table_info(filters)').get();
            if (columns.isNotEmpty && !columns.any((c) => c.read<String>('name') == 'saved_search')) {
              await m.addColumn(filters, filters.savedSearch);
            }
          }
          if (from < 24) await _createFavoriteDates();
          if (from < 25) {
            await customStatement('DROP INDEX IF EXISTS idx_feed_items_account_url');
            await customStatement('DROP INDEX IF EXISTS idx_feed_items_local_url');
            await _createIndexes();
          }
          if (from < 26) await _createArticleCache();
          if (from < 27) await _createDownloads();
          if (from >= 21 && from < 34) {
            final columns = await customSelect('PRAGMA table_info(podcast_preferences)').get();
            final names = columns.map((r) => r.read<String>('name')).toSet();
            for (final column in [podcastPreferences.downloadLimit, podcastPreferences.cleanPlayed,
              podcastPreferences.skipSilence, podcastPreferences.enhanceVoice, podcastPreferences.levelVolume]) {
              if (!names.contains(column.$name)) await m.addColumn(podcastPreferences, column);
            }
          }
          if (from < 29) await _createExcerpts();
          if (from == 29) await _addTimestamps();
          if (from >= 29 && from < 31) await _addExcerptTags();
          if (from < 32) await _createUsage();
          if (from < 35) await _createPrunedArticles();
          if (from < 36) {
            final columns = await customSelect('PRAGMA table_info(app_settings_table)').get();
            if (columns.isNotEmpty && !columns.any((c) => c.data['name'] == 'reading_layout')) {
              await m.addColumn(appSettingsTable, appSettingsTable.readingLayout);
            }
          }
          if (from < 37) {
            final columns = await customSelect('PRAGMA table_info(app_settings_table)').get();
            final names = columns.map((row) => row.read<String>('name')).toSet();
            if (!names.contains('swipe_left_action')) {
              await customStatement(
                  "ALTER TABLE app_settings_table ADD COLUMN swipe_left_action TEXT NOT NULL DEFAULT 'toggle_read'");
            }
            if (!names.contains('swipe_right_action')) {
              await customStatement(
                  "ALTER TABLE app_settings_table ADD COLUMN swipe_right_action TEXT NOT NULL DEFAULT 'toggle_star'");
            }
          }
          if (from < 38) {
            final columns = await customSelect('PRAGMA table_info(app_settings_table)').get();
            final names = columns.map((row) => row.read<String>('name')).toSet();
            if (!names.contains('swipe_left_long_action')) {
              await customStatement(
                  "ALTER TABLE app_settings_table ADD COLUMN swipe_left_long_action TEXT NOT NULL DEFAULT 'none'");
            }
            if (!names.contains('swipe_right_long_action')) {
              await customStatement(
                  "ALTER TABLE app_settings_table ADD COLUMN swipe_right_long_action TEXT NOT NULL DEFAULT 'none'");
            }
          }
          if (from < 39) await _createReadingUsage();
          if (from < 33) {
            final columns = await customSelect('PRAGMA table_info(feed_items)').get();
            if (!columns.any((r) => r.read<String>('name') == 'transcript_url')) {
              await m.addColumn(feedItems, feedItems.transcriptUrl);
            }
          }
        },
      );

  Future<void> _createPrunedArticles() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS pruned_articles(
      feed_id INTEGER NOT NULL, url TEXT NOT NULL, PRIMARY KEY(feed_id,url)) WITHOUT ROWID''');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS forget_pruned_feed AFTER DELETE ON feeds
      BEGIN DELETE FROM pruned_articles WHERE feed_id=OLD.id; END''');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS restore_pruned_article AFTER INSERT ON feed_items
      BEGIN DELETE FROM pruned_articles WHERE feed_id=NEW.feed_id AND url=NEW.url; END''');
  }

  Future<void> _createUsage() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS usage_totals(
      scope INTEGER NOT NULL, feed_id INTEGER NOT NULL, day TEXT NOT NULL,
      read_ms INTEGER NOT NULL DEFAULT 0, listen_ms INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(scope,feed_id,day))''');
    if (await customSelect("SELECT 1 FROM sqlite_master WHERE type='table' AND name='sync_accounts'").getSingleOrNull() == null) return;
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_account_usage AFTER DELETE ON sync_accounts
      BEGIN DELETE FROM usage_totals WHERE scope=OLD.id; END''');
  }

  Future<void> _createReadingUsage() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS reading_usage(
      scope INTEGER NOT NULL, article_id INTEGER NOT NULL, read_ms INTEGER NOT NULL,
      fraction REAL NOT NULL, PRIMARY KEY(scope, article_id))''');
    await customStatement('''CREATE TABLE IF NOT EXISTS reading_hourly(
      scope INTEGER NOT NULL, hour INTEGER NOT NULL, read_ms INTEGER NOT NULL,
      PRIMARY KEY(scope, hour))''');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS clear_article_usage AFTER DELETE ON feed_items
      BEGIN DELETE FROM reading_usage WHERE article_id=OLD.id AND scope=COALESCE(OLD.account_id,0); END''');
    if (await customSelect("SELECT 1 FROM sqlite_master WHERE type='table' AND name='sync_accounts'").getSingleOrNull() == null) return;
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_account_reading AFTER DELETE ON sync_accounts
      BEGIN DELETE FROM reading_usage WHERE scope=OLD.id;
        DELETE FROM reading_hourly WHERE scope=OLD.id; END''');
  }

  Future<void> _createExcerpts() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS excerpts(
      id INTEGER PRIMARY KEY AUTOINCREMENT, scope INTEGER NOT NULL, article_id INTEGER NOT NULL,
      title TEXT NOT NULL, source TEXT NOT NULL, url TEXT NOT NULL, quote TEXT NOT NULL,
      context TEXT NOT NULL, note TEXT NOT NULL, reader INTEGER NOT NULL, saved_ms INTEGER NOT NULL)''');
    await _addTimestamps();
    await _addExcerptTags();
    await customStatement('CREATE INDEX IF NOT EXISTS excerpts_article ON excerpts(scope, article_id)');
    if (await customSelect("SELECT 1 FROM sqlite_master WHERE type='table' AND name='sync_accounts'").getSingleOrNull() == null) return;
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_account_excerpts AFTER DELETE ON sync_accounts
        BEGIN DELETE FROM excerpts WHERE scope=OLD.id; END''');
  }

  Future<void> _addExcerptTags() async {
    final columns = await customSelect('PRAGMA table_info(excerpts)').get();
    if (!columns.any((r) => r.read<String>('name') == 'labels')) {
      await customStatement("ALTER TABLE excerpts ADD COLUMN labels TEXT NOT NULL DEFAULT ''");
    }
  }

  Future<void> _addTimestamps() async {
    final columns = await customSelect('PRAGMA table_info(excerpts)').get();
    if (!columns.any((r) => r.read<String>('name') == 'second')) {
      await customStatement('ALTER TABLE excerpts ADD COLUMN second INTEGER');
    }
    await customStatement('CREATE UNIQUE INDEX IF NOT EXISTS excerpt_second ON excerpts(scope,article_id,second)');
  }

  Future<void> _createDownloads() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS episode_downloads(
      article_id INTEGER PRIMARY KEY, url TEXT NOT NULL, validator TEXT,
      bytes INTEGER, manual INTEGER NOT NULL DEFAULT 1)''');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_episode_download AFTER DELETE ON feed_items
      BEGIN DELETE FROM episode_downloads WHERE article_id=OLD.id; END''');
  }

  Future<void> _createArticleCache() async {
    await customStatement('CREATE TABLE IF NOT EXISTS article_cache(article_id INTEGER PRIMARY KEY, html TEXT NOT NULL)');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_article_cache AFTER DELETE ON feed_items
      BEGIN DELETE FROM article_cache WHERE article_id=OLD.id; END''');
  }

  Future<void> _createFavoriteDates() async {
    await customStatement('CREATE TABLE IF NOT EXISTS favorite_dates(article_id INTEGER PRIMARY KEY, saved_at INTEGER NOT NULL)');
    for (final event in ['INSERT', 'UPDATE OF is_starred']) {
      await customStatement('''CREATE TRIGGER IF NOT EXISTS star_${event.split(' ').first} AFTER $event ON feed_items
        WHEN NEW.is_starred=1 ${event == 'INSERT' ? '' : 'AND OLD.is_starred=0'}
        BEGIN INSERT OR REPLACE INTO favorite_dates VALUES (NEW.id, strftime('%s','now')); END''');
    }
    await customStatement('''CREATE TRIGGER IF NOT EXISTS unstar_item AFTER UPDATE OF is_starred ON feed_items
      WHEN NEW.is_starred=0 AND OLD.is_starred=1 BEGIN DELETE FROM favorite_dates WHERE article_id=OLD.id; END''');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS delete_favorite AFTER DELETE ON feed_items
      BEGIN DELETE FROM favorite_dates WHERE article_id=OLD.id; END''');
  }

  Future<void> _createPodcastTriggers() async {
    await customStatement('''
      CREATE TRIGGER clear_show_preferences AFTER DELETE ON feeds
      BEGIN DELETE FROM podcast_preferences WHERE feed_id = OLD.id; END
    ''');
    // An update to an old episode must not put it back after manual removal.
    await customStatement('''
      CREATE TRIGGER enqueue_new_episode AFTER INSERT ON feed_items
      WHEN NEW.audio_url <> '' AND EXISTS (
        SELECT 1 FROM podcast_preferences p JOIN feeds f ON f.id = p.feed_id
        WHERE p.feed_id = NEW.feed_id AND p.auto_queue = 1 AND f.account_id IS NEW.account_id
      )
      BEGIN
        INSERT INTO queued_episodes (article_id, sort_order)
        SELECT NEW.id, COALESCE(MAX(sort_order), 0) + 1 FROM queued_episodes;
      END
    ''');
  }

  static const _clearQueue = '''
    CREATE TRIGGER IF NOT EXISTS clear_queue AFTER DELETE ON feed_items
    BEGIN DELETE FROM queued_episodes WHERE article_id = OLD.id; END
  ''';

  static const _clearListening = '''
    CREATE TRIGGER IF NOT EXISTS clear_listening AFTER DELETE ON feed_items
    BEGIN DELETE FROM listening_positions WHERE article_id = OLD.id; END
  ''';

  static const _clearHistory = '''
    CREATE TRIGGER IF NOT EXISTS clear_history AFTER DELETE ON feed_items
    BEGIN DELETE FROM reading_history WHERE article_id = OLD.id; END
  ''';

  static const _clearReadingPosition = '''
    CREATE TRIGGER IF NOT EXISTS clear_reading_position AFTER DELETE ON feed_items
    BEGIN DELETE FROM reading_positions WHERE article_id = OLD.id; END
  ''';

  // Sync and bulk deletions bypass the home screen. Remove pins atomically.
  Future<void> _createPinCleanupTriggers() async {
    for (final type in ['feed', 'folder', 'filter']) {
      await customStatement('''
        CREATE TRIGGER unpin_$type AFTER DELETE ON ${type}s
        BEGIN
          DELETE FROM home_entries WHERE name = 'pin:${type}_' || OLD.id;
        END
      ''');
    }
  }

  static const _pendingEstimates = 'CREATE INDEX IF NOT EXISTS idx_pending_estimates '
      'ON feed_items(id) WHERE word_count IS NULL AND content IS NOT NULL '
      'AND content_type = 0 AND audio_url IS NULL AND video_url IS NULL';

  // Cover the home badge query without loading article bodies or sorting.
  static const _unreadIndex = 'CREATE INDEX IF NOT EXISTS idx_feed_items_unread_summary '
      'ON feed_items (account_id, feed_id, content_type, is_read, published_at)';

  /// Secondary indexes for the timeline queries.
  ///
  /// `feed_items` had no index beyond the primary key, so every timeline page
  /// ("全部" / "文章" / feed / folder / tag) was a full table scan + sort — and
  /// with `OFFSET` the scan grew with the page number. Bench (5000 items,
  /// ~4 KB bodies): "全部" unread page 1 went from 57 ms to 0.29 ms, page 31
  /// (offset 900) from 122 ms to 0.31 ms; the plan flips from SCAN + temp
  /// b-tree to `SEARCH ... USING INDEX`. Indexes cost a few hundred bytes per
  /// item on insert, which a feed reader amortises by reading each item at
  /// least once.
  Future<void> _createIndexes() async {
    const statements = <String>[
      _unreadIndex,
      // Home / media tabs: account-scoped, unread only, newest first.
      'CREATE INDEX IF NOT EXISTS idx_feed_items_account_read_published '
          'ON feed_items (account_id, is_read, published_at DESC)',
      // Same timeline with "show read articles" enabled.
      'CREATE INDEX IF NOT EXISTS idx_feed_items_account_published '
          'ON feed_items (account_id, published_at DESC)',
      // No account filter (single-account databases, first launch, tests).
      'CREATE INDEX IF NOT EXISTS idx_feed_items_published '
          'ON feed_items (published_at DESC)',
      // feed_* timelines.
      'CREATE INDEX IF NOT EXISTS idx_feed_items_feed_published '
          'ON feed_items (feed_id, published_at DESC)',
      // tag_* timelines: join tagged_items, then order by published_at.
      'CREATE INDEX IF NOT EXISTS idx_tagged_items_tag_item '
          'ON tagged_items (tag_id, item_id)',
      // Feeds and articles are unique per account, not globally: two accounts
      // can subscribe to the same feed / store the same article link.
      // SQLite treats NULLs as distinct, so local-mode rows (NULL account) need
      // their own partial indexes or a re-fetch would duplicate them.
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_feeds_account_feed_url '
          'ON feeds (account_id, feed_url) WHERE account_id IS NOT NULL',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_feeds_local_feed_url '
          'ON feeds (feed_url) WHERE account_id IS NULL',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_feed_items_account_url '
          'ON feed_items (account_id, url, feed_id) WHERE account_id IS NOT NULL',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_feed_items_local_url '
          'ON feed_items (url, feed_id) WHERE account_id IS NULL',
    ];
    for (final sql in statements) {
      await customStatement(sql);
    }
  }

  /// Creates an in-memory database for testing.
  AppDatabase.forTesting() : super(NativeDatabase.memory());

  /// Creates a database over [executor] for tests needing a file-backed
  /// fixture (e.g. migration regressions).
  AppDatabase.forTestingOn(super.executor);

  /// Initializes the database with an in-memory backend for testing.
  ///
  /// This avoids file system dependencies in test environments.
  static Future<void> initializeForTesting() async {
    if (_instance != null) return;
    _instance = AppDatabase.forTesting();
    await _instance!.customSelect('SELECT 1').get();
  }

  /// Initializes the database.
  ///
  /// Must be called once at app startup (in main.dart).
  static Future<void> initialize() async {
    if (_instance != null) return;

    final stopwatch = Stopwatch()..start();

    _instance = AppDatabase._();

    // Ensure tables are created by running a simple query
    await _instance!.customSelect('SELECT 1').get();

    stopwatch.stop();
    developer.log(
      'Database initialized in ${stopwatch.elapsedMilliseconds}ms',
      name: 'Reeder.Database',
    );
  }

  /// Closes the database connection and resets the singleton.
  ///
  /// Named `shutdown` to avoid conflict with [GeneratedDatabase.close].
  static Future<void> shutdown() async {
    await _instance?.close();
    _instance = null;
  }

  /// Clears all data from the database.
  /// Use with caution - this is irreversible.
  Future<void> clearAll() async {
    await transaction(() async {
      await customStatement('DELETE FROM pruned_articles');
      await customStatement('DELETE FROM usage_totals');
      await customStatement('DELETE FROM reading_usage');
      await customStatement('DELETE FROM reading_hourly');
      await customStatement('DELETE FROM excerpts');
      await delete(homeEntries).go();
      await delete(feedItems).go();
      await delete(taggedItems).go();
      await delete(feeds).go();
      await delete(tags).go();
      await delete(folders).go();
      await delete(filters).go();
      await delete(podcastPreferences).go();
      await delete(queuedEpisodes).go();
      await delete(listeningPositions).go();
      await delete(readingHistory).go();
      await delete(readingPositions).go();
      await delete(scrollPositions).go();
      await delete(appSettingsTable).go();
      await delete(syncAccounts).go();
      await delete(syncQueueItems).go();
      await delete(remoteIdMappings).go();
    });
  }

  /// Executes a query with performance logging.
  ///
  /// Logs a warning if the query takes longer than [warnThresholdMs].
  static Future<T> timedQuery<T>(
    String queryName,
    Future<T> Function() query, {
    int warnThresholdMs = 50,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final result = await query();
      stopwatch.stop();

      final elapsed = stopwatch.elapsedMilliseconds;
      if (elapsed > warnThresholdMs) {
        developer.log(
          'SLOW QUERY [$queryName]: ${elapsed}ms (threshold: ${warnThresholdMs}ms)',
          name: 'Reeder.Database',
          level: 900,
        );
      }

      return result;
    } catch (e) {
      stopwatch.stop();
      developer.log(
        'FAILED QUERY [$queryName]: ${stopwatch.elapsedMilliseconds}ms - $e',
        name: 'Reeder.Database',
        level: 1000,
        error: e,
      );
      rethrow;
    }
  }

  /// Returns database statistics for debugging.
  Future<Map<String, int>> getStats() async {
    return {
      'feeds': (await (selectOnly(feeds)..addColumns([feeds.id.count()]))
              .getSingle())
          .read(feeds.id.count())!,
      'feedItems': (await (selectOnly(feedItems)
                ..addColumns([feedItems.id.count()]))
              .getSingle())
          .read(feedItems.id.count())!,
      'tags':
          (await (selectOnly(tags)..addColumns([tags.id.count()])).getSingle())
              .read(tags.id.count())!,
      'taggedItems': (await (selectOnly(taggedItems)
                ..addColumns([taggedItems.id.count()]))
              .getSingle())
          .read(taggedItems.id.count())!,
      'folders': (await (selectOnly(folders)..addColumns([folders.id.count()]))
              .getSingle())
          .read(folders.id.count())!,
      'filters': (await (selectOnly(filters)..addColumns([filters.id.count()]))
              .getSingle())
          .read(filters.id.count())!,
    };
  }
}

/// Opens a native SQLite connection for the database.
LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'reeder.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
