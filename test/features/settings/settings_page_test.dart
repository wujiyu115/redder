import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/repositories/settings_repository.dart';
import 'package:reeder/data/services/background_refresh_service.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/shared/providers/sync_provider.dart';
import 'package:reeder/shared/widgets/sync_icon_button.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/settings/data_settings_page.dart';
import 'package:reeder/features/settings/settings_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/reeder_dialog.dart';
import 'package:reeder/shared/widgets/reeder_slider.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';

class _TestAuth extends AuthService {
  int clears = 0;
  @override
  Future<SyncCredentials?> getCredentials(int accountId) async => null;
  @override
  Future<void> deleteAllCredentials() async => clears++;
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

  setUp(() async {
    await AppDatabase.initializeForTesting();
    repository = _CountingSettings();
    auth = _TestAuth();
    container = ProviderContainer(overrides: [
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
    await tap(tester, t.wifiPrefetch);
    await tap(tester, t.prefetchCount(25));
    expect(find.text(t.prefetchCount(25)), findsOneWidget);
    await tap(tester, t.wifiPrefetch);
    await tap(tester, t.never);
    expect(find.text(t.prefetchCount(25)), findsNothing);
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
    expect(
        (await db.customSelect('SELECT * FROM article_cache').getSingle())
            .read<String>('html'),
        'other');
    final first = (await db.select(db.feedItems).get()).first;
    expect(first.content, 'original');
    expect(first.isStarred, isTrue);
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
    expect(await db.select(db.feeds).get(), hasLength(1));
    await tap(tester, l10n.clearAllData);
    await tap(tester, l10n.clearAll);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    BackgroundRefreshService.dispose();
    expect(find.byType(DataSettingsPage), findsOneWidget);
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
