import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/incoming_share.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_detail/article_detail_page.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/shared/providers/account_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late List<MethodCall> calls;
  Map<String, Object?>? initial;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    calls = [];
    initial = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(IncomingShareService.channel, (call) async {
      calls.add(call);
      if (call.method == 'getInitial') return initial;
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(IncomingShareService.channel, null);
    await AppDatabase.shutdown();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('shortcut update publishes the real unread count', () async {
    await IncomingShareService.updateShortcuts(7);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'updateShortcuts');
    expect(calls.single.arguments, {'unreadCount': 7});
  });

  List<Object?> unreadUpdates() => calls
      .where((call) => call.method == 'updateShortcuts')
      .map((call) => call.arguments)
      .toList();

  test('iOS clears the previous account count before publishing zero', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await IncomingShareService.updateShortcuts(null);
    await IncomingShareService.updateShortcuts(0);
    expect(unreadUpdates(), [
      {'unreadCount': null},
      {'unreadCount': 0},
    ]);
  });

  testWidgets('Android distinguishes an unloaded count from zero',
      (tester) async {
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await settle(tester);

    expect(unreadUpdates().first, {'unreadCount': null});
    expect(unreadUpdates().last, {'unreadCount': 0});
  });

  testWidgets(
      'cold unread shortcut opens unread and clears count on account switch',
      (tester) async {
    final now = DateTime(2026);
    final active = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.feedbin.index,
            isActive: const Value(true),
            createdAt: now,
          ),
        );
    final other = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.feedbin.index,
            isActive: const Value(false),
            createdAt: now,
          ),
        );
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Active feed',
          feedUrl: 'https://example.org/active',
          accountId: Value(active),
          createdAt: now,
          updatedAt: now,
        ));
    final otherFeed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Other feed',
          feedUrl: 'https://example.org/other',
          accountId: Value(other),
          createdAt: now,
          updatedAt: now,
        ));
    for (var i = 0; i < 3; i++) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: feed,
            accountId: Value(active),
            title: 'Active $i',
            url: 'https://example.org/active/$i',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ));
    }
    for (var i = 0; i < 5; i++) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: otherFeed,
            accountId: Value(other),
            title: 'Other $i',
            url: 'https://example.org/other/$i',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ));
    }
    initial = {'kind': IncomingShareService.openUnread};

    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await settle(tester);

    final page = tester.widget<ArticleListPage>(find.byType(ArticleListPage));
    expect(page.timelineId, 'unread');
    expect(unreadUpdates().last, {'unreadCount': 3});

    calls.clear();
    final container = ProviderScope.containerOf(
        tester.element(find.byType(ReederApp)),
        listen: false);
    await container.read(accountSwitchProvider.notifier).switchAccount(other);
    await settle(tester);

    expect(unreadUpdates().first, {'unreadCount': null});
    expect(unreadUpdates().last, {'unreadCount': 5});
  });

  testWidgets(
      'warm continue reading shortcut opens latest position in active account',
      (tester) async {
    final now = DateTime(2026);
    final active = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.feedbin.index,
            isActive: const Value(true),
            createdAt: now,
          ),
        );
    final other = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.feedbin.index,
            isActive: const Value(false),
            createdAt: now,
          ),
        );
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Active feed',
          feedUrl: 'https://example.org/active',
          accountId: Value(active),
          createdAt: now,
          updatedAt: now,
        ));
    final otherFeed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Other feed',
          feedUrl: 'https://example.org/other',
          accountId: Value(other),
          createdAt: now,
          updatedAt: now,
        ));
    Future<int> add(int feedId, int? account, String title) =>
        db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feedId,
              accountId: Value(account),
              title: title,
              url: 'https://example.org/$title',
              content: const Value('<p>Body</p>'),
              publishedAt: now,
              fetchedAt: now,
              createdAt: now,
            ));
    final older = await add(feed, active, 'Older');
    final latest = await add(feed, active, 'Latest');
    final otherArticle = await add(otherFeed, other, 'Other');
    for (final (articleId, updatedMs, readerView) in [
      (older, 100, false),
      (latest, 300, true),
      (otherArticle, 900, false),
    ]) {
      await db.into(db.readingPositions).insert(ReadingPosition(
            articleId: articleId,
            fraction: .4,
            anchorOffset: 0,
            readerView: readerView,
            updatedMs: updatedMs,
          ));
    }

    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await settle(tester);
    expect(find.byType(ArticleListPage), findsNothing);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      IncomingShareService.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall(IncomingShareService.openContinueReading),
      ),
      (_) {},
    );
    await settle(tester);

    final detail =
        tester.widget<ArticleDetailPage>(find.byType(ArticleDetailPage));
    expect(detail.articleId, latest);
    expect(detail.forceReader, isTrue);
  });
}
