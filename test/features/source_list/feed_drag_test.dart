import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/sync/subscription_move.dart';
import 'package:reeder/data/services/sync/sync_bridge.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/feed_drag.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

class _RejectedMove extends Fake implements SyncBridge {
  @override
  Future<void> moveFeedWithSync(int feedId, int? folderId,
      {int? accountId}) async {
    throw SubscriptionMoveFailure.multipleFolders;
  }
}

void main() {
  late AppDatabase db;
  late int folder;
  late int collapsed;
  final now = DateTime(2026);

  Future<void> showPage(WidgetTester tester,
      {int extra = 0,
      Locale locale = const Locale('en'),
      SyncBridge? bridge}) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    db = AppDatabase.instance;
    Future<int> createFolder(String name, bool expanded) =>
        db.into(db.folders).insert(FoldersCompanion.insert(
              name: name,
              isExpanded: Value(expanded),
              createdAt: now,
              updatedAt: now,
            ));
    folder = await createFolder('Open folder', true);
    collapsed = await createFolder('Closed folder', false);
    await db.batch((batch) {
      batch.insertAll(db.feeds, [
        for (var i = 0; i < extra + 2; i++)
          FeedsCompanion.insert(
            title: 'Feed $i',
            feedUrl: 'https://example.org/feed/$i',
            folderId: Value(i == 0 ? folder : null),
            sortOrder: Value(i),
            createdAt: now,
            updatedAt: now,
          ),
      ]);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        if (bridge != null) syncBridgeProvider.overrideWithValue(bridge)
      ],
      child: ReederTheme(
        data: lightTheme,
        child: CupertinoApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SourceListPage(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<Feed> feed(int index) =>
      (db.select(db.feeds)..where((f) => f.title.equals('Feed $index')))
          .getSingle();

  Finder handle(int index) => find.byWidgetPredicate(
      (w) => w is FeedDragHandle && w.feed.title == 'Feed $index');

  Future<TestGesture> start(WidgetTester tester, int index) async {
    final gesture = await tester.startGesture(tester.getCenter(handle(index)));
    await gesture.moveBy(const Offset(35, 0));
    await tester.pump();
    return gesture;
  }

  Future<void> drop(
      WidgetTester tester, TestGesture gesture, String title) async {
    await gesture.moveTo(tester.getCenter(find.text(title)));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'source list moves a root feed into a collapsed folder without opening it',
      (tester) async {
    await showPage(tester);
    await drop(tester, await start(tester, 1), 'Closed folder');
    expect((await feed(1)).folderId, collapsed);
    expect(find.text('Feed 1'), findsNothing);
    expect(find.text('Closed folder'), findsOneWidget);
  });

  testWidgets('folder feed can move to root and back to an expanded folder',
      (tester) async {
    await showPage(tester);
    await drop(tester, await start(tester, 0), 'Move out of folder');
    expect((await feed(0)).folderId, isNull);
    expect(find.text('Move out of folder'), findsNothing);
    await drop(tester, await start(tester, 0), 'Open folder');
    expect((await feed(0)).folderId, folder);
  });

  testWidgets('dragging between folders keeps the destination collapsed',
      (tester) async {
    await showPage(tester);
    await drop(tester, await start(tester, 0), 'Closed folder');
    expect((await feed(0)).folderId, collapsed);
    expect(find.text('Feed 0'), findsNothing);
    expect(find.text('Move out of folder'), findsNothing);
  });

  testWidgets('a stale drag cannot overwrite a newer folder assignment',
      (tester) async {
    await showPage(tester);
    final gesture = await start(tester, 1);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(SourceListPage)),
        listen: false);
    await (db.update(db.feeds)..where((f) => f.title.equals('Feed 1')))
        .write(FeedsCompanion(folderId: Value(folder)));
    await container.read(sourceListControllerProvider.notifier).reload();
    await tester.pumpAndSettle();
    await drop(tester, gesture, 'Closed folder');
    expect((await feed(1)).folderId, folder);
    expect(find.text('Feed 1'), findsOneWidget);
  });

  testWidgets('cancel and same-folder drop leave the subscription unchanged',
      (tester) async {
    await showPage(tester);
    final drag = await start(tester, 0);
    await drag.moveTo(tester.getCenter(find.text('Closed folder')));
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(find.text('Move out of folder'), findsNothing);
    await drop(tester, await start(tester, 0), 'Open folder');
    expect((await feed(0)).updatedAt, now);
    expect((await feed(0)).folderId, folder);
  });

  testWidgets('row long press and accessible handle both offer the move menu',
      (tester) async {
    await showPage(tester);
    await tester.longPress(find.text('Feed 0'));
    await tester.pumpAndSettle();
    expect(find.text('Move to Folder'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Move to Folder · Feed 0'));
    await tester.pumpAndSettle();
    expect(find.text('No Folder'), findsOneWidget);
    await tester.tap(find.text('No Folder'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect((await feed(0)).folderId, isNull);
  });

  testWidgets('Chinese handle and root target fit a narrow screen',
      (tester) async {
    await showPage(tester, locale: const Locale('zh'));
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(handle(0), 220,
        scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('移动到文件夹 · Feed 0'), findsOneWidget);
    await drop(tester, await start(tester, 0), '移出文件夹');
    expect((await feed(0)).folderId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a rejected remote move explains why and leaves the local feed intact',
      (tester) async {
    await showPage(tester, bridge: _RejectedMove());
    final gesture = await start(tester, 0);
    await gesture.moveTo(tester.getCenter(find.text('Move out of folder')));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('Feeds in multiple folders cannot be moved to the root.'),
        findsOneWidget);
    expect((await feed(0)).folderId, folder);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('switching accounts cancels the active drag', (tester) async {
    await showPage(tester);
    final account = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(serviceType: 0, createdAt: now),
        );
    final container = ProviderScope.containerOf(
        tester.element(find.byType(SourceListPage)),
        listen: false);
    final gesture = await start(tester, 0);
    await gesture.moveTo(tester.getCenter(find.text('Move out of folder')));
    await container.read(accountSwitchProvider.notifier).switchAccount(account);
    await tester.pumpAndSettle();
    expect(find.text('Move out of folder'), findsNothing);
    expect(find.text('Feed 0'), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect((await feed(0)).folderId, folder);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'normal row swipes scroll and dragging at the edge reaches off-screen folders',
      (tester) async {
    await showPage(tester, extra: 60);
    final scrollable = find.byType(Scrollable);
    final position = tester.state<ScrollableState>(scrollable).position;
    await tester.drag(find.text('Feed 1'), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(find.text('Move out of folder'), findsNothing);
    await tester.scrollUntilVisible(handle(32), 300, scrollable: scrollable);
    await tester.pumpAndSettle();
    final gesture = await start(tester, 32);
    await gesture.moveTo(tester.getTopLeft(scrollable) + const Offset(80, 4));
    for (var i = 0;
        i < 130 && find.text('Closed folder').hitTestable().evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.moveTo(tester.getCenter(scrollable));
    await tester.pumpAndSettle();
    await drop(tester, gesture, 'Closed folder');
    expect((await feed(32)).folderId, collapsed);
  });
}
