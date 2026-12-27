import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show GestureDetector, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/data/services/incoming_share.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_detail/article_detail_page.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/widgets/reeder_dialog.dart';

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

  Future<void> disposeApp(WidgetTester tester) async {
    // Drift schedules stream cleanup after the provider scope is disposed.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  Future<void> sendReedLink(WidgetTester tester, String url) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      IncomingShareService.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(IncomingShareService.reedLink, {'url': url}),
      ),
      (_) {},
    );
    await settle(tester);
  }

  List<String> recordDiscoveryRequests() {
    final requests = <String>[];
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options.path);
      handler.resolve(Response<String>(
        requestOptions: options,
        data:
            '<rss version="2.0"><channel><title>First feed</title></channel></rss>',
      ));
    });
    final interceptors = DioClient.instance.dio.interceptors;
    interceptors.add(interceptor);
    addTearDown(() => interceptors.remove(interceptor));
    return requests;
  }

  for (final cold in [true, false]) {
    testWidgets(
        'reed link only prefills discovery on ${cold ? 'cold' : 'warm'} start',
        (tester) async {
      final requests = recordDiscoveryRequests();
      const url = 'reed://feed-url.com/rss';
      initial = {
        'kind': IncomingShareService.reedLink,
        'url': cold ? url : 'reed://'
      };
      await tester.pumpWidget(const ProviderScope(child: ReederApp()));
      await settle(tester);
      if (!cold) {
        expect(find.byType(ReederDialog), findsNothing);
        await sendReedLink(tester, url);
      }
      expect(find.text('https://feed-url.com/rss'), findsOneWidget);
      expect(requests, isEmpty);
      expect(await db.select(db.feeds).get(), isEmpty);
      expect(await db.select(db.feedItems).get(), isEmpty);
      await disposeApp(tester);
    });
  }

  testWidgets('finishing a subscription leaves a newer reed link open',
      (tester) async {
    final requests = recordDiscoveryRequests();
    initial = {
      'kind': IncomingShareService.reedLink,
      'url': 'reed://first.test'
    };
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await settle(tester);
    await tester.tap(find.text('Discover Feeds'));
    await settle(tester);

    // Dispatch the second link before the first subscription can finish.
    final subscribe = find
        .ancestor(
          of: find.text('First feed'),
          matching: find.byType(GestureDetector),
        )
        .first;
    tester.widget<GestureDetector>(subscribe).onTap!();
    await sendReedLink(tester, 'reed://second.test');

    expect(find.text('https://second.test'), findsOneWidget);
    expect(find.byType(ReederDialog), findsOneWidget);
    expect(
        (await db.select(db.feeds).getSingle()).feedUrl, 'https://first.test');
    expect(requests, ['https://first.test']);
    await disposeApp(tester);
  });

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

  test('iOS clears the previous account count before publishing zero',
      () async {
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
    await disposeApp(tester);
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
    await disposeApp(tester);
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
    await disposeApp(tester);
  });
}
