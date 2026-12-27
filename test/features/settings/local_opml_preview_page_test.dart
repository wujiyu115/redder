import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/datasources/remote/rss_remote_ds.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/settings/local_opml_preview_page.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

import '../../test_mocks.mocks.dart';

const _existing = 'https://example.org/existing';
const _news = 'https://example.org/news';
const _extra = 'http://example.org/extra';
const _broken = 'https://example.org/broken';
const _content = '''<opml><body>
  <outline title="Existing" xmlUrl="$_existing"/>
  <outline title="News folder">
    <outline title="News" xmlUrl="$_news"/>
  </outline>
  <outline title="Unused">
    <outline title="Copy" xmlUrl=" HTTPS://EXAMPLE.ORG/news#fragment "/>
    <outline title="Extra" xmlUrl="$_extra"/>
    <outline title="Invalid" xmlUrl="file:///tmp/news"/>
  </outline>
  <outline title="Failed folder">
    <outline title="Broken" xmlUrl="$_broken"/>
  </outline>
</body></opml>''';

class _Source extends RssRemoteDataSource {
  final requests = <String>[];
  final started = Completer<void>();
  Completer<void>? pause;

  @override
  Future<FeedParseResult> fetchFeed(String feedUrl) async {
    requests.add(feedUrl);
    if (!started.isCompleted) started.complete();
    if (pause != null) await pause!.future;
    if (feedUrl == _broken) throw const FormatException();
    return FeedParseResult(
      feed: ParsedFeed()
        ..title = 'Feed'
        ..feedUrl = feedUrl,
      items: [],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  late _Source source;
  final now = DateTime(2026);
  late MockSyncService reader;
  LocalOpmlImport importer() => container.read(localOpmlImportProvider);
  const news = SyncFeed(
      remoteId: 'feed/$_news',
      title: 'News',
      feedUrl: _news,
      folderId: 'folder/News folder');

  Future<int> addAccount() =>
      db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
          serviceType: SyncServiceType.reader.index, createdAt: now));
  Future<int> addFeed(String url, {int? account}) =>
      db.into(db.feeds).insert(FeedsCompanion.insert(
          accountId: Value(account),
          title: 'Saved',
          feedUrl: url,
          createdAt: now,
          updatedAt: now));

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    source = _Source();
    final registry = MockSyncServiceRegistry();
    reader = MockSyncService();
    when(registry.activeService).thenReturn(reader);
    when(reader.serviceType).thenReturn(SyncServiceType.reader);
    when(reader.isAuthenticated).thenReturn(true);
    when(reader.getFeeds()).thenAnswer((_) async => []);
    when(reader.getFolders()).thenAnswer((_) async => []);
    container = ProviderContainer(overrides: [
      opmlFeedSourceProvider.overrideWithValue(source),
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  test('invalid or empty files cannot produce an importable preview', () async {
    for (final xml in [
      '<opml>',
      '<opml><body/></opml>',
      '<opml><body><outline xmlUrl="relative"/></body></opml>'
    ]) {
      await expectLater(importer().previewOpml(xml), throwsFormatException);
    }
    expect(source.requests, isEmpty);
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  test(
      'preview is read-only and scoped, import skips duplicates and failed folders',
      () async {
    final other = await addAccount();
    await addFeed('$_existing#old');
    await addFeed(_news, account: other);
    final otherFolder = await db.into(db.folders).insert(
        FoldersCompanion.insert(
            accountId: Value(other),
            name: 'News folder',
            createdAt: now,
            updatedAt: now));
    final preview = await importer().previewOpml(_content);
    expect(preview.feeds.map((feed) => feed.feedUrl),
        [_existing, _news, _extra, _broken]);
    expect(preview.selectableUrls, {_news, _extra, _broken});
    expect(preview.skipped, 2);
    expect(await importer().importOpml(preview, {}), 0);
    expect(source.requests, isEmpty);
    expect(await db.select(db.folders).get(), hasLength(1));
    expect(await db.select(db.feeds).get(), hasLength(2));

    // A subscription added while the picker is open must also be skipped.
    await addFeed('$_extra#saved');
    final selected = {
      _existing,
      _news,
      _extra,
      _broken,
      'https://outside.org/rss'
    };
    expect(await importer().importOpml(preview, selected), 1);
    expect(source.requests, [_news, _broken]);
    final folders = await db.select(db.folders).get();
    expect(folders, hasLength(2));
    final folder = folders.singleWhere((f) => f.accountId == null);
    expect(folder.name, 'News folder');
    expect(folder.id, isNot(otherFolder));
    final feeds = await db.select(db.feeds).get();
    expect(feeds, hasLength(4));
    expect(feeds.singleWhere((f) => f.folderId == folder.id).feedUrl, _news);
    expect(feeds.singleWhere((f) => f.accountId == other).folderId, isNull);
  });

  test('signed-in import reuses only that account’s folder', () async {
    final id = await addAccount();
    await addFeed(_news);
    await addFeed(_existing, account: id);
    final folder = await db.into(db.folders).insert(FoldersCompanion.insert(
        accountId: Value(id),
        name: 'News folder',
        createdAt: now,
        updatedAt: now));
    await container.read(accountSwitchProvider.notifier).switchAccount(id);
    final preview = await importer().previewOpml(_content);
    expect(preview.selectableUrls, {_news, _extra, _broken});
    when(reader.addFeed(_news, title: 'News', folderId: 'folder/News folder'))
        .thenAnswer((_) async {
      container.invalidate(sourceListControllerProvider);
      return news;
    });
    expect(await importer().importOpml(preview, {_news}), 1);
    expect(source.requests, isEmpty);
    final mappings = container.read(syncLocalDataSourceProvider);
    expect(await mappings.getRemoteId(id, 'folder', folder), news.folderId);
    final localId = await mappings.getLocalId(id, 'feed', news.remoteId);
    expect(localId, isNotNull);
    verifyNever(reader.moveFeed(any, any));
    final feeds = await db.select(db.feeds).get();
    expect(feeds.singleWhere((f) => f.folderId == folder).accountId, id);
    expect(feeds.singleWhere((f) => f.accountId == null).folderId, isNull);
    expect(await db.select(db.folders).get(), hasLength(1));
  });

  test(
      'root OPML accepts the Reader server’s default folder only for root feeds',
      () async {
    final id = await addAccount();
    await container.read(accountSwitchProvider.notifier).switchAccount(id);
    final preview = await importer().previewOpml('''<opml><body>
      <outline title="News" xmlUrl="$_news"/>
      <outline text="Chosen"><outline title="Extra" xmlUrl="$_extra"/></outline>
    </body></opml>''');
    when(reader.addFeed(_news, title: 'News')).thenAnswer((_) async => news);
    when(reader.addFeed(_extra, title: 'Extra', folderId: 'folder/Chosen'))
        .thenAnswer((_) async => const SyncFeed(
              remoteId: 'feed/2',
              title: 'Extra',
              feedUrl: _extra,
              folderId: 'folder/News folder',
            ));
    expect(await importer().importOpml(preview, {_news, _extra}), 1);
    final feed = await db.select(db.feeds).getSingle();
    expect(feed.feedUrl, _news);
    final folder = await db.select(db.folders).getSingle();
    expect(folder.name, 'News folder');
    expect(feed.folderId, folder.id);
    expect(
        await container
            .read(syncLocalDataSourceProvider)
            .getRemoteId(id, 'folder', folder.id),
        news.folderId);
  });

  test('switching accounts during a remote subscription stops the batch',
      () async {
    final first = await addAccount();
    final second = await addAccount();
    final accounts = container.read(accountSwitchProvider.notifier);
    await accounts.switchAccount(first);
    final preview = await importer().previewOpml(_content);
    when(reader.addFeed(_news, title: 'News', folderId: 'folder/News folder'))
        .thenAnswer((_) async {
      await accounts.switchAccount(second);
      await accounts.switchAccount(first);
      return news;
    });
    expect(await importer().importOpml(preview, {_news, _extra}), 0);
    verifyNever(
        reader.addFeed(_extra, title: 'Extra', folderId: 'folder/Unused'));
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.remoteIdMappings).get(), isEmpty);
    expect(await db.select(db.syncQueueItems).get(), isEmpty);
  });

  test('failed remote subscriptions never become unmapped successes', () async {
    final id = await addAccount();
    await container.read(accountSwitchProvider.notifier).switchAccount(id);
    final preview = await importer().previewOpml(_content);
    when(reader.addFeed(_news, title: 'News', folderId: 'folder/News folder'))
        .thenThrow(StateError('Offline'));
    expect(await importer().importOpml(preview, {_news}), 0);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.folders).get(), isEmpty);
    expect(await db.select(db.remoteIdMappings).get(), isEmpty);
    expect(await db.select(db.syncQueueItems).get(), isEmpty);
  });

  test('remote success followed by a failed mapping is not blindly retried',
      () async {
    final id = await addAccount();
    await container.read(accountSwitchProvider.notifier).switchAccount(id);
    final preview = await importer().previewOpml(_content);
    final subscriptions = <SyncFeed>[];
    when(reader.getFeeds()).thenAnswer((_) async => subscriptions);
    when(reader.addFeed(_news, title: 'News', folderId: 'folder/News folder'))
        .thenAnswer((_) async {
      subscriptions.add(news);
      return news;
    });
    await db.customStatement(
        "CREATE TRIGGER fail_mapping BEFORE INSERT ON remote_id_mappings BEGIN SELECT RAISE(ABORT, 'mapping failed'); END");
    expect(await importer().importOpml(preview, {_news}), 0);
    await db.customStatement('DROP TRIGGER fail_mapping');
    expect(await importer().importOpml(preview, {_news}), 0);
    expect(subscriptions, [news]);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.folders).get(), isEmpty);
    expect(await db.select(db.syncQueueItems).get(), isEmpty);
  });

  test(
      'same-account list reloads preserve picker, preview and in-flight selections',
      () async {
    final current = importer();
    container.read(sourceListControllerProvider);
    container.invalidate(sourceListControllerProvider);
    final preview = await current.previewOpml(_content);
    container.invalidate(sourceListControllerProvider);
    expect(importer(), same(current));
    source.pause = Completer<void>();
    final importing = current.importOpml(preview, {_news, _extra});
    await source.started.future;
    container.invalidate(sourceListControllerProvider);
    source.pause!.complete();
    expect(await importing, 2);
    expect(source.requests, [_news, _extra]);
  });

  test('switch during fetch invalidates the preview even after switching back',
      () async {
    final id = await addAccount();
    final previous = importer();
    final preview = await previous.previewOpml(_content);
    source.pause = Completer<void>();
    final importing = previous.importOpml(preview, {_news, _extra});
    await source.started.future;
    final accounts = container.read(accountSwitchProvider.notifier);
    await accounts.switchAccount(id);
    await accounts.clearActiveAccount();
    source.pause!.complete();
    expect(await importing, 0);
    expect(await importer().importOpml(preview, {_news}), 0);
    expect(source.requests, [_news]);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.folders).get(), isEmpty);
  });

  testWidgets('all subscribed rows are disabled and stale previews are hidden',
      (tester) async {
    final id = await addAccount();
    await addFeed(_existing, account: id);
    final accounts = container.read(accountSwitchProvider.notifier);
    await accounts.switchAccount(id);
    final preview = await importer().previewOpml(
        '<opml><body><outline title="Existing" xmlUrl="$_existing"/></body></opml>');
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
            data: lightTheme,
            child: CupertinoApp(
              locale: const Locale('zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: LocalOpmlPreviewPage(preview: preview),
            ))));
    await tester.pumpAndSettle();
    expect(find.textContaining('将在当前账号的同步服务上订阅所选源'), findsOneWidget);
    expect(find.text('已订阅 · $_existing'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.tap(find.text('确认导入（0）'));
    await tester.pumpAndSettle();
    expect(find.text('确认导入（0）'), findsOneWidget);
    await accounts.clearActiveAccount();
    await tester.pumpAndSettle();
    expect(find.text('Existing'), findsNothing);
    expect(find.text('确认导入（0）'), findsNothing);
    expect(find.text('取消'), findsOneWidget);
    expect(source.requests, isEmpty);
  });

  testWidgets('cancel, toggle all, choose one and confirm before fetching',
      (tester) async {
    await addFeed(_existing);
    final preview = await importer().previewOpml(_content);
    OpmlImportResult? result;
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
            data: lightTheme,
            child: CupertinoApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(
                  builder: (context) => CupertinoButton(
                        onPressed: () async {
                          result = await Navigator.of(context).push(
                              CupertinoPageRoute<OpmlImportResult>(
                                  builder: (_) =>
                                      LocalOpmlPreviewPage(preview: preview)));
                        },
                        child: const Text('Open'),
                      )),
            ))));
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('Open');
    expect(find.text('Already subscribed · $_existing'), findsOneWidget);
    expect(find.text('News folder · $_news'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    await tap('Existing');
    expect(find.text('Confirm import (3)'), findsOneWidget);
    await tap('Cancel');
    expect(result, isNull);
    await tap('Open');
    await tap('News');
    expect(find.text('Confirm import (2)'), findsOneWidget);
    await tap('Select all');
    expect(find.text('Confirm import (3)'), findsOneWidget);
    await tap('Select all');
    await tap('Confirm import (0)');
    await tap('News');
    expect(source.requests, isEmpty);
    expect(await db.select(db.folders).get(), isEmpty);
    source.pause = Completer<void>();
    await tap('Confirm import (1)');
    expect(source.started.isCompleted, isTrue);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
        CupertinoPageRoute<void>(builder: (_) => const Text('Another page')));
    await tester.pumpAndSettle();
    source.pause!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Another page'), findsOneWidget);
    expect(result, (count: 1, total: 1));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(source.requests, [_news]);
    expect((await db.select(db.folders).get()).single.name, 'News folder');
  });
}
