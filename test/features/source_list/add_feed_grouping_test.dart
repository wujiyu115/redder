import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/datasources/remote/rss_remote_ds.dart';
import 'package:reeder/data/models/feed.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/features/source_list/widgets/add_feed_dialog.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  final now = DateTime(2026);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    container = ProviderContainer();
  });
  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<Feed> add(String slug, FeedType type, {bool autoGroup = true}) {
    final url = 'https://example.test/$slug';
    final feed = ParsedFeed()
      ..feedUrl = url
      ..type = type;
    return container.read(sourceListControllerProvider.notifier).addFeed(
          url,
          parsed: FeedParseResult(feed: feed, items: const []),
          autoGroup: autoGroup,
        );
  }

  test('addFeed groups only the new local feed and reuses its type folder',
      () async {
    final remoteId = await db.into(db.folders).insert(FoldersCompanion.insert(
        name: 'Blogs',
        accountId: const Value(1),
        createdAt: now,
        updatedAt: now));
    final old = await add('old', FeedType.blog, autoGroup: false);
    expect(old.folderId, isNull);
    for (final entry in {
      FeedType.blog: 'Blogs',
      FeedType.podcast: 'Podcasts',
      FeedType.video: 'Videos',
      FeedType.mixed: 'Mixed',
    }.entries) {
      final feed = await add(entry.value, entry.key);
      final folder = (await db.select(db.folders).get())
          .singleWhere((f) => f.id == feed.folderId);
      expect(folder.accountId, isNull);
      expect(folder.name, entry.value);
      expect(folder.id, isNot(remoteId));
      final second = await add('${entry.value}2', entry.key);
      expect(second.folderId, folder.id);
    }
    await expectLater(add('old', FeedType.blog), throwsException);
    final state = container.read(sourceListControllerProvider).requireValue;
    expect(state.feeds.singleWhere((f) => f.id == old.id).folderId, isNull);
    expect(state.folders, hasLength(4));
  });

  test('autoGroupFeeds preserves explicit folders and skips singletons',
      () async {
    final folder = await db.into(db.folders).insert(FoldersCompanion.insert(
        name: 'Manual', createdAt: now, updatedAt: now));
    final manual = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Manual',
        feedUrl: 'https://example.test/manual',
        folderId: Value(folder),
        createdAt: now,
        updatedAt: now));
    await add('a', FeedType.blog, autoGroup: false);
    await add('b', FeedType.blog, autoGroup: false);
    await add('c', FeedType.video, autoGroup: false);
    await container
        .read(sourceListControllerProvider.notifier)
        .autoGroupFeeds();
    final feeds = await db.select(db.feeds).get();
    expect(feeds.singleWhere((f) => f.id == manual).folderId, folder);
    expect(feeds.singleWhere((f) => f.type == FeedType.video).folderId, isNull);
    final blogs = (await db.select(db.folders).get())
        .singleWhere((f) => f.name == 'Blogs');
    expect(feeds.where((f) => f.folderId == blogs.id), hasLength(2));
  });

  test('addFeed keeps the subscription if folder assignment fails', () async {
    await db.customStatement('''
      CREATE TRIGGER reject_grouping BEFORE UPDATE OF folder_id ON feeds
      BEGIN SELECT RAISE(ABORT, 'assignment failed'); END
    ''');
    final feed = await add('saved', FeedType.video);
    expect((await db.select(db.feeds).getSingle()).id, feed.id);
    expect(feed.folderId, isNull);
    expect(await db.select(db.folders).get(), isEmpty);
  });

  test('addFeed and autoGroupFeeds leave sync account grouping alone',
      () async {
    final account = await db.into(db.syncAccounts).insert(
        SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.reader.index,
            isActive: const Value(true),
            createdAt: now));
    for (final slug in ['a', 'b']) {
      final feed = await add(slug, FeedType.podcast);
      expect(feed.accountId, account);
      expect(feed.folderId, isNull);
    }
    await container
        .read(sourceListControllerProvider.notifier)
        .autoGroupFeeds();
    expect(await db.select(db.folders).get(), isEmpty);
    expect((await db.select(db.feeds).get()).map((f) => f.folderId),
        everyElement(isNull));
  });

  for (final autoGroup in [true, false]) {
    testWidgets(
        'showAddFeedDialog prefills without fetching and applies autoGroup=$autoGroup',
        (tester) async {
      const url = 'https://example.test/rss';
      final requests = <String>[];
      final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options.path);
        handler.resolve(Response<String>(
            requestOptions: options,
            data:
                '<rss version="2.0"><channel><title>Sample feed</title></channel></rss>'));
      });
      final dio = DioClient.instance.dio;
      dio.interceptors.add(interceptor);
      addTearDown(() => dio.interceptors.remove(interceptor));
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
          data: lightTheme,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
                builder: (context) => TextButton(
                    onPressed: () =>
                        showAddFeedDialog(context, initialUrl: url),
                    child: const Text('Open'))),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text(url), findsOneWidget);
      expect(requests, isEmpty);
      final toggle = find.byType(ReederSwitch);
      expect(tester.widget<ReederSwitch>(toggle).value, isTrue);
      if (!autoGroup) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<ReederSwitch>(toggle).value, isFalse);
      }
      await tester.tap(find.text('Discover Feeds'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sample feed'));
      await tester.pumpAndSettle();
      expect(requests, [url]);
      final feed = await db.select(db.feeds).getSingle();
      final folders = await db.select(db.folders).get();
      if (autoGroup) {
        expect(folders.single.name, 'Blogs');
        expect(feed.folderId, folders.single.id);
      } else {
        expect(feed.folderId, isNull);
        expect(folders, isEmpty);
      }
    });
  }
}
