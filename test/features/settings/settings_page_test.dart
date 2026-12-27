import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/repositories/settings_repository.dart';
import 'package:reeder/data/services/podcast_chapter_service.dart';
import 'package:reeder/data/services/storage_cleanup.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:reeder/features/settings/storage_section.dart';
import 'package:reeder/data/services/background_refresh_service.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/shared/providers/sync_provider.dart';
import 'package:reeder/shared/widgets/sync_icon_button.dart';
import 'package:reeder/data/services/sync/local_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/features/settings/data_settings_page.dart';
import 'package:reeder/features/settings/settings_page.dart';
import 'package:reeder/features/settings/webdav_backup_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/reeder_dialog.dart';
import 'package:reeder/shared/widgets/reeder_slider.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';

class _Chapters extends Fake implements PodcastChapterService {
  int clears = 0;
  bool fail = false;

  @override
  Future<void> clearAll() async {
    if (fail) throw StateError('Cannot clear chapter cache');
    clears++;
  }
}

class _Images implements ReederImageCacheManager {
  int clears = 0;
  @override
  Future<void> enforceSizeCap(int maxBytes) async {}
  @override
  Future<void> emptyCache() async => clears++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestAuth extends AuthService {
  int clears = 0;
  @override
  Future<SyncCredentials?> getCredentials(int accountId) async => null;
  @override
  Future<void> saveCredentials(
      int accountId, SyncCredentials credentials) async {}
  @override
  Future<void> deleteAllCredentials() async => clears++;
}

class _DelayedReader extends LocalSyncService {
  final verified = Completer<bool>();
  final imported = Completer<SyncResult>();
  int attempts = 0;

  @override
  SyncServiceType get serviceType => SyncServiceType.reader;
  @override
  Future<bool> authenticate(SyncCredentials credentials) => verified.future;
  @override
  Future<SyncResult> fullSync() =>
      ++attempts == 1 ? imported.future : Future.value(SyncResult.empty());
}

class _CountingSettings extends SettingsRepository {
  int writes = 0;

  @override
  Future<void> setFontSizeLevel(int level) {
    writes++;
    return super.setFontSizeLevel(level);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _CountingSettings repository;
  late _TestAuth auth;
  late _Images images;
  late _Chapters chapters;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => null);
    repository = _CountingSettings();
    auth = _TestAuth();
    images = _Images();
    chapters = _Chapters();
    container = ProviderContainer(overrides: [
      podcastChapterServiceProvider.overrideWithValue(chapters),
      clearExportsProvider
          .overrideWithValue((all) async => expect(all, isTrue)),
      reederImageCacheManagerProvider.overrideWithValue(images),
      storageBytesProvider((StorageKind.temporary, null))
          .overrideWith((ref) async => 0),
      storageBytesProvider((StorageKind.speech, null))
          .overrideWith((ref) async => 512),
      storageBytesProvider((StorageKind.images, null))
          .overrideWith((ref) async => 1024),
      authServiceProvider.overrideWithValue(auth),
      settingsRepositoryProvider.overrideWithValue(repository),
    ]);
  });

  tearDown(() async {
    container.dispose();
    BackgroundRefreshService.dispose();
    await AppDatabase.shutdown();
  });

  Future<AppLocalizations> showSettings(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go('/settings');
    await tester.pumpAndSettle();
    return AppLocalizations.of(tester.element(find.byType(SettingsPage)))!;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test('concurrent toggles preserve both writes', () async {
    await repository.getSettings();
    await Future.wait(
        [repository.toggleCompactMode(), repository.toggleCompactMode()]);
    expect((await repository.getSettings()).compactMode, isFalse);
  });

  testWidgets('font preview changes during a drag and persists once on release',
      (tester) async {
    final l10n = await showSettings(tester);
    await tap(tester, l10n.reading);
    final slider = tester.getRect(find.byType(ReederSlider).first);
    final gesture = await tester.startGesture(slider.center);
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(Offset(slider.width * .2, 0));
    await gesture.moveTo(slider.centerRight);
    await tester.pump();
    expect(find.text('22 pt'), findsOneWidget);
    expect(repository.writes, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(repository.writes, 1);
    expect(container.read(settingsProvider).requireValue.fontSizeLevel, 6);
  });

  testWidgets('reset requires confirmation and keeps the settings page open',
      (tester) async {
    final l10n = await showSettings(tester);
    await container.read(settingsProvider.notifier).toggleCompactMode();
    await tester.pumpAndSettle();
    await tap(tester, l10n.resetAllSettings);
    await tap(tester, l10n.cancel);
    expect(container.read(settingsProvider).requireValue.compactMode, isTrue);
    await tap(tester, l10n.resetAllSettings);
    await tap(tester, l10n.reset);
    BackgroundRefreshService.dispose();
    expect(container.read(settingsProvider).requireValue.compactMode, isFalse);
    expect(find.byType(SettingsPage), findsOneWidget);
  });

  testWidgets(
      'timeline switches respond to label taps and keep disabled preferences',
      (tester) async {
    final l10n = await showSettings(tester);
    await tap(tester, l10n.timeline);
    await tap(tester, l10n.compactMode);
    expect(container.read(settingsProvider).requireValue.compactMode, isTrue);
    expect(
        tester.widget<ReederSwitch>(find.byType(ReederSwitch).at(1)).disabled,
        isTrue);
    await tap(tester, l10n.compactMode);
    expect(tester.widget<ReederSwitch>(find.byType(ReederSwitch).at(1)).value,
        isTrue);
  });

  testWidgets('Wi-Fi prefetch is opt-in and changes can be reversed',
      (tester) async {
    final t = await showSettings(tester);
    await tap(tester, t.dataAndStorage);
    await tester.scrollUntilVisible(find.text(t.wifiPrefetch), 250);
    await tap(tester, t.wifiPrefetch);
    await tap(tester, t.prefetchCount(25));
    expect(find.text(t.prefetchCount(25)), findsOneWidget);
    await tap(tester, t.wifiPrefetch);
    await tap(tester, t.never);
    expect(find.text(t.prefetchCount(25)), findsNothing);
  });

  testWidgets('cache picker estimates selected files and honors cancellation',
      (tester) async {
    final t = await showSettings(tester);
    await tap(tester, t.dataAndStorage);
    await tester.scrollUntilVisible(find.text(t.clearCache), 250);
    await tap(tester, t.clearCache);
    expect(find.text(t.cacheEstimate('1.5 KB')), findsOneWidget);
    await tap(tester, '${t.speechStorage} · 512 B');
    expect(find.text(t.cacheEstimate('1.0 KB')), findsOneWidget);
    await tap(tester, '${t.imageStorage} · 1.0 KB');
    expect(find.text(t.cacheEstimate('0 B')), findsOneWidget);
    expect(find.text(t.clear), findsNothing);
    await tap(tester, t.cancel);
    expect(images.clears, 0);
    await tap(tester, t.clearCache);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.loading), findsNothing);
    expect(find.text(t.cacheEstimate('1.5 KB')), findsOneWidget);
    await tap(tester, t.clear);
    expect(images.clears, 1);
    expect(auth.clears, 0);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('automatic retention requires confirmation and can be turned off',
      (tester) async {
    final t = await showSettings(tester);
    await tap(tester, t.dataAndStorage);
    await tester.scrollUntilVisible(find.text(t.autoRetention), 180);
    expect(find.text(t.cleanupNow), findsNothing);
    await tap(tester, t.autoRetention);
    await tap(tester, t.dayCount(30));
    expect(find.textContaining(t.localRetentionWarning), findsOneWidget);
    await tap(tester, t.cancel);
    expect(find.text(t.keepForever), findsOneWidget);
    await tap(tester, t.autoRetention);
    await tap(tester, t.dayCount(30));
    await tap(tester, t.save);
    expect(find.text(t.dayCount(30)), findsOneWidget);
    await tap(tester, t.autoRetention);
    await tap(tester, t.keepForever);
    expect(find.text(t.keepForever), findsOneWidget);
  });

  testWidgets(
      'cached text cleanup is scoped and compaction preserves original content',
      (tester) async {
    final t = await showSettings(tester);
    final db = AppDatabase.instance;
    await db.customStatement(
        "INSERT INTO feed_items(id,feed_id,title,url,content,is_starred,account_id,published_at,fetched_at,created_at) VALUES(1,1,'A','a','original',1,NULL,1,1,1),(2,2,'B','b','private',0,7,1,1,1)");
    await db.customStatement(
        "INSERT INTO article_cache VALUES(1,'测试!'),(2,'other')");
    await tap(tester, t.dataAndStorage);
    await tester.scrollUntilVisible(find.text(t.articleStorage), 250);
    await tester.pumpAndSettle();
    expect(find.text('7 B'), findsOneWidget);
    await tap(tester, t.articleStorage);
    expect(find.text(t.clearArticleFiles), findsOneWidget);
    await tap(tester, t.cancel);
    expect(find.text('7 B'), findsOneWidget);
    await tap(tester, t.articleStorage);
    await tap(tester, t.clear);
    expect(find.text('7 B'), findsNothing);
    await tap(tester, t.databaseStorage);
    await tap(tester, t.compactDatabase);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(
        (await db.customSelect('SELECT * FROM article_cache').getSingle())
            .read<String>('html'),
        'other');
    final first = (await db.select(db.feedItems).get()).first;
    expect(first.content, 'original');
    expect(first.isStarred, isTrue);
  });

  testWidgets(
      'database cleanup combines age, unread option and protected articles',
      (tester) async {
    final t = await showSettings(tester);
    final db = AppDatabase.instance;
    final old = DateTime.now()
            .subtract(const Duration(days: 400))
            .millisecondsSinceEpoch ~/
        1000;
    final recent = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await db.customStatement(
        "INSERT INTO feeds(id,title,feed_url,created_at,updated_at) VALUES(1,'feed','rss',1,1)");
    await db.customStatement('''
      INSERT INTO feed_items(id,feed_id,title,url,is_read,is_starred,published_at,fetched_at,created_at)
      VALUES(1,1,'read old','u1',1,0,$old,$old,1),
            (2,1,'unread old','u2',0,0,$old,$old,1),
            (3,1,'starred','u3',1,1,$old,$old,1),
            (4,1,'noted','u4',1,0,$old,$old,1),
            (5,1,'recent fetch','u5',1,0,$old,$recent,1),
            (6,1,'queued','u6',1,0,$old,$old,1)
    ''');
    await db.customStatement(
        "INSERT INTO excerpts(scope,article_id,title,source,url,quote,second,context,note,reader,saved_ms) VALUES(0,4,'t','f','u4','q',0,'','',0,1)");
    await db.customStatement(
        "INSERT INTO home_entries(scope,name) VALUES(0,'narration:6')");

    await tap(tester, t.dataAndStorage);
    await tester.scrollUntilVisible(find.text(t.databaseStorage), 250);
    await tap(tester, t.databaseStorage);
    expect(find.text(t.allTime), findsOneWidget);
    expect(find.text(t.compactAfterCleanup), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text(t.pruneCount(1)), findsOneWidget);

    await tap(tester, t.includeUnread);
    await tester.pumpAndSettle();
    expect(find.text(t.pruneCount(2)), findsOneWidget);
    await tap(tester, t.allTime);
    await tester.pumpAndSettle();
    expect(find.text(t.pruneCount(3)), findsOneWidget);

    await tap(tester, t.cleanupNow);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final left = await db
        .customSelect('SELECT id FROM feed_items ORDER BY id')
        .get();
    expect(left.map((row) => row.read<int>('id')), [3, 4, 6]);
  });

  testWidgets(
      'sign-in returns before import and a failed import retries in place',
      (tester) async {
    await repository.setAutoRefreshInterval(0);
    final reader = _DelayedReader();
    container
        .read(syncServiceRegistryProvider)
        .registerFactory(SyncServiceType.reader, () => reader);
    final l10n = await showSettings(tester);
    container.read(appRouterProvider).go('/settings/accounts/login/reader');
    await tester.pumpAndSettle();
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'https://example.org');
    await tester.enterText(fields.at(1), 'user');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(l10n.signIn));
    await tester.pump();
    expect(find.text(l10n.verifyingCredentials), findsOneWidget);
    expect(container.read(syncAccountsProvider).requireValue, isEmpty);
    reader.verified.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text(l10n.verifyingCredentials), findsNothing);
    expect(find.text(l10n.loginSuccess), findsOneWidget);
    expect(find.text(l10n.syncCanLeave), findsOneWidget);
    final account = container.read(syncAccountsProvider).requireValue.single;
    expect(account.lastSyncAt, isNull);
    container.read(syncProgressProvider.notifier).state =
        (accountId: account.id, processed: 1200, total: 10000);
    await tester.pump();
    expect(find.text(l10n.syncProcessed(1200, 10000)), findsOneWidget);
    await tester.tap(find.text('Reader'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text(l10n.noFeedsYet), findsNothing);
    expect(find.text(l10n.syncCanLeave), findsNothing);
    expect(find.text('12%'), findsOneWidget);
    expect(find.text(l10n.syncProcessed(1200, 10000)), findsOneWidget);
    container.read(syncProgressProvider.notifier).state = null;
    reader.imported.completeError(StateError('Connection lost'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.refreshFailed), findsOneWidget);
    await tap(tester, l10n.syncAccounts);
    expect(find.text(l10n.firstSyncFailed), findsOneWidget);
    expect(container.read(syncAccountsProvider).requireValue.single.lastSyncAt,
        isNull);
    await tester.tap(find.byType(SyncIconButton));
    await tester.pumpAndSettle();
    expect(reader.attempts, 2);
    expect(find.text(l10n.firstSyncFailed), findsNothing);
    expect(container.read(syncAccountsProvider).requireValue.single.lastSyncAt,
        isNotNull);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'first import opens a committed page and keeps its window until exit',
      (tester) async {
    await repository.setAutoRefreshInterval(0);
    final reader = _DelayedReader()..verified.complete(true);
    container
        .read(syncServiceRegistryProvider)
        .registerFactory(SyncServiceType.reader, () => reader);
    await showSettings(tester);
    await container.read(syncAccountsProvider.notifier).addAccount(
        SyncServiceType.reader,
        const SyncCredentials(serviceType: SyncServiceType.reader));
    final id = container.read(syncAccountsProvider).requireValue.single.id;
    container.read(appRouterProvider).go('/');
    Future<void> render() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
    }

    await render();
    final db = AppDatabase.instance;
    final now = DateTime.now();
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Preview',
        feedUrl: 'https://example.test/feed',
        createdAt: now,
        updatedAt: now,
        accountId: Value(id)));
    Future<void> add(int i) async {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feed,
          title: 'Item $i',
          url: 'https://example.test/$i',
          accountId: Value(id),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now));
    }

    await add(1);
    final progress = container.read(syncProgressProvider.notifier);
    progress.state = (accountId: id, processed: 1, total: 3);
    await render();
    expect(
        container
            .read(sourceListControllerProvider)
            .requireValue
            .totalUnreadCount,
        1);
    final list = articleListControllerProvider('all');
    container.read(appRouterProvider).go('/timeline/all');
    await render();
    expect(container.read(list).requireValue.items.single.title, 'Item 1');
    final window = container.read(list.notifier).window;
    await add(2);
    progress.state = (accountId: id, processed: 2, total: 3);
    await render();
    await add(3);
    progress.state = null;
    reader.imported.complete(
        SyncResult(newArticles: 3, completedAt: now, duration: Duration.zero));
    await tester.pumpAndSettle();
    expect(container.read(list.notifier).window, same(window));
    container.read(appRouterProvider).go('/');
    await tester.pumpAndSettle();
    expect(
        container
            .read(sourceListControllerProvider)
            .requireValue
            .totalUnreadCount,
        3);
    container.read(appRouterProvider).go('/timeline/all');
    await tester.pumpAndSettle();
    expect(container.read(list).requireValue.items, hasLength(3));
  });

  testWidgets('only the active account offers sync and logout', (tester) async {
    final repo = container.read(syncRepositoryProvider);
    final first =
        await repo.addAccount(SyncServiceType.reader, username: 'first');
    await repo.addAccount(SyncServiceType.reader, username: 'second');
    await repo.setActiveAccount(first);
    await repository.setAutoRefreshInterval(0);
    final l10n = await showSettings(tester);
    await tap(tester, l10n.syncAccounts);
    expect(find.textContaining('first'), findsOneWidget);
    expect(find.textContaining('second'), findsOneWidget);
    expect(find.byType(SyncIconButton), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.logout), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.editAccount), findsNWidgets(2));
    await tester.tap(find.textContaining('second'));
    await tester.pumpAndSettle();
    expect((await repo.getActiveAccount())?.username, 'second');
  });

  testWidgets('WebDAV opens from data settings and returns to the same page',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final l10n = await showSettings(tester);
    await tap(tester, l10n.dataAndStorage);
    await tester.scrollUntilVisible(find.text(l10n.webDavBackup), 300);
    await tap(tester, l10n.webDavBackup);
    expect(find.byType(WebDavBackupPage), findsOneWidget);
    expect(find.text(l10n.webDavBackupNow), findsOneWidget);

    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byType(DataSettingsPage), findsOneWidget);
  });

  testWidgets(
      'clearing data dismisses only the dialog and clears account state',
      (tester) async {
    final l10n = await showSettings(tester);
    final db = AppDatabase.instance;
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Local',
        feedUrl: 'https://example.test/rss',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now()));
    await tap(tester, l10n.dataAndStorage);
    await tester.scrollUntilVisible(find.text(l10n.clearAllData), 300);
    await tap(tester, l10n.clearAllData);
    await tap(tester, l10n.cancel);
    expect(auth.clears, 0);
    expect(images.clears, 0);
    expect(await db.select(db.feeds).get(), hasLength(1));
    await tap(tester, l10n.clearAllData);
    await tap(tester, l10n.clearAll);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    BackgroundRefreshService.dispose();
    expect(find.byType(DataSettingsPage), findsOneWidget);
    expect(auth.clears, 1);
    expect(images.clears, 1);
    expect(chapters.clears, 1);
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  testWidgets('failed local cleanup leaves account data available for retry',
      (tester) async {
    final l10n = await showSettings(tester);
    final db = AppDatabase.instance;
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Local',
        feedUrl: 'https://example.test/rss',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now()));
    chapters.fail = true;
    await tap(tester, l10n.dataAndStorage);
    await tester.scrollUntilVisible(find.text(l10n.clearAllData), 300);
    await tap(tester, l10n.clearAllData);
    await tap(tester, l10n.clearAll);
    await tester.pumpAndSettle();
    expect(await db.select(db.feeds).get(), hasLength(1));
    expect(auth.clears, 0);
    expect(find.text(l10n.dataCleared), findsNothing);
    chapters.fail = false;
    await tap(tester, l10n.clearAllData);
    await tap(tester, l10n.clearAll);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    BackgroundRefreshService.dispose();
    expect(auth.clears, 1);
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  for (final lang in ['zh', 'en']) {
    testWidgets(
        '$lang large text fits small screens and landscape pickers scroll',
        (tester) async {
      tester.platformDispatcher.localesTestValue = [Locale(lang)];
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final l10n = await showSettings(tester);
      expect(l10n.localeName, lang);
      final router = container.read(appRouterProvider);
      for (final path in ['theme', 'reading', 'timeline', 'data']) {
        router.go('/settings/$path');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.scrollUntilVisible(find.text(l10n.contentExpiry), 180);
      await tap(tester, l10n.contentExpiry);
      tester.view.physicalSize = const Size(568, 320);
      await tester.pumpAndSettle();
      await tap(tester, l10n.sixMonths);
      expect(
          container.read(settingsProvider).requireValue.contentExpiryDays, 180);
      expect(find.byType(ReederDialog), findsNothing);
      expect(find.byType(DataSettingsPage), findsOneWidget);
      await container.read(settingsProvider.notifier).setContentExpiryDays(0);
      await tester.pumpAndSettle();
    });
  }
}
