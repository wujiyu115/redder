import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/models/tag.dart';
import 'package:reeder/data/services/article_duplicates.dart';
import 'package:reeder/features/article_list/article_highlights.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/article_list/article_list_strings.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/providers/theme_provider.dart';

FeedItem _item(int id, int feedId, String title, DateTime publishedAt) =>
    FeedItem(
      id: id,
      feedId: feedId,
      title: title,
      url: 'https://example.org/$id',
      publishedAt: publishedAt,
      fetchedAt: publishedAt,
      createdAt: publishedAt,
      contentType: ContentType.article,
      isRead: false,
      isStarred: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DateTime now;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime.utc(2026, 12, 26, 12);
    await db.delete(db.feedItems).go();
    await db.delete(db.feeds).go();
    await db.delete(db.homeEntries).go();
    await db.delete(db.appSettingsTable).go();
  });

  tearDown(AppDatabase.shutdown);

  group('near-duplicate grouping', () {
    test('similar titles use latin words and cjk bigrams', () {
      expect(
          similarDuplicateTitles(
              'OpenAI releases GPT-5', 'OpenAI Releases GPT-5 - The Verge'),
          isTrue);
      expect(
          similarDuplicateTitles('央行宣布降准释放流动性', '央行宣布降准 释放流动性'),
          isTrue);
      expect(similarDuplicateTitles('Flutter update', 'Rust release'), isFalse);
    });

    test('groups only the same folder inside the time window and keeps order',
        () {
      final items = [
        _item(1, 1, 'OpenAI releases GPT-5', now),
        _item(2, 2, 'OpenAI Releases GPT-5 - The Verge',
            now.add(const Duration(hours: 1))),
        _item(3, 3, 'OpenAI releases GPT-5',
            now.add(const Duration(hours: 1))),
        _item(4, 4, 'OpenAI releases GPT-5',
            now.add(const Duration(hours: 72))),
        _item(5, 2, 'OpenAI releases new model',
            now.add(const Duration(hours: 1))),
      ];
      final groups = DuplicateArticleGroups.build(items, {1: 10, 2: 10, 3: 20, 4: 10});
      expect(groups.groups.keys, [1]);
      expect(groups.groups[1]!.map((item) => item.id), [1, 2]);
      expect(groups.byItem, {1: 1, 2: 1});
    });

    test('folded group ids are stored per account', () async {
      await DuplicateFoldStore.setFolded(7, 3, folded: true);
      await DuplicateFoldStore.setFolded(null, 4, folded: true);
      expect(await DuplicateFoldStore.list(7), {3});
      expect(await DuplicateFoldStore.list(8), isEmpty);
      expect(await DuplicateFoldStore.list(null), {4});
      await DuplicateFoldStore.setFolded(7, 3, folded: false);
      expect(await DuplicateFoldStore.list(7), isEmpty);
    });
  });

  group('article list', () {
    late ProviderContainer container;

    Future<void> start({int? accountId, Future<HighlightRules>? highlights}) async {
      container = ProviderContainer(overrides: [
        activeAccountIdProvider.overrideWith((ref) async => accountId),
        if (highlights != null)
          articleHighlightsProvider(accountId).overrideWith((ref) => highlights),
      ]);
      addTearDown(container.dispose);
      container.listen(articleListControllerProvider('all'), (_, __) {});
      container.listen(settingsProvider, (_, __) {});
      container.listen(sourceListControllerProvider, (_, __) {});
      for (var i = 0;
          i < 100 && container.read(settingsProvider).isLoading;
          i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    AsyncValue<ArticleListState> read(String timelineId) =>
        container.read(articleListControllerProvider(timelineId));

    Future<ArticleListState> settle(String timelineId) async {
      for (var i = 0; i < 200; i++) {
        final state = read(timelineId);
        if (state.valueOrNull != null) return state.valueOrNull!;
        if (state.hasError) fail('load failed: ${state.error}');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('timed out waiting for article list state');
    }

    Future<int> addFeed({
      int? accountId,
      int? folderId,
      String? title,
    }) =>
        db.into(db.feeds).insert(FeedsCompanion.insert(
              title: title ?? 'Feed',
              feedUrl: 'https://example.org/feed/${title ?? 'x'}',
              folderId: folderId == null ? const Value(null) : Value(folderId),
              accountId: Value(accountId),
              createdAt: now,
              updatedAt: now,
            ));

    Future<int> addItem(
      int feedId,
      String title, {
      required DateTime publishedAt,
      int? accountId,
      bool read = false,
      bool starred = false,
    }) =>
        db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feedId,
              title: title,
              url: 'https://example.org/$feedId-${publishedAt.microsecondsSinceEpoch}',
              publishedAt: publishedAt,
              fetchedAt: now,
              createdAt: now,
              accountId: Value(accountId),
              isRead: Value(read),
              isStarred: Value(starred),
            ));

    test('cross-page near duplicates group, fold and reopen from disk',
        () async {
      final feedA = await addFeed(folderId: 10, title: 'A');
      final feedB = await addFeed(folderId: 10, title: 'B');
      for (var i = 5; i <= 33; i++) {
        await addItem(feedA, 'Unique story $i',
            publishedAt: now.add(Duration(minutes: i)));
      }
      await addItem(feedA, 'OpenAI releases GPT-5',
          publishedAt: now.add(const Duration(minutes: 4)));
      await addItem(feedB, 'OpenAI Releases GPT-5 - The Verge',
          publishedAt: now.add(const Duration(minutes: 3)));
      await addItem(feedA, 'Old story 1',
          publishedAt: now.add(const Duration(minutes: 2)));

      await start();
      final first = await settle('all');
      expect(first.items, hasLength(30));
      expect(first.items.any((item) => item.title == 'OpenAI releases GPT-5'),
          isTrue);
      expect(first.feedFolders[feedA], 10);
      expect(
          first.items
              .any((item) => item.title == 'OpenAI Releases GPT-5 - The Verge'),
          isFalse,
          reason: 'the older duplicate is on the next page');

      final controller =
          container.read(articleListControllerProvider('all').notifier);
      await controller.loadMore();
      final loaded = read('all').requireValue.items;
      final groups =
          DuplicateArticleGroups.build(loaded, read('all').requireValue.feedFolders);
      final group = groups.groups.values
          .singleWhere((members) => members.length == 2);
      expect(group.map((item) => item.feedId), [feedA, feedB]);
      final rep = group.first.id;

      await controller.toggleDuplicateGroup(rep);
      expect(read('all').requireValue.foldedGroups, {rep});
      expect((await db.select(db.homeEntries).getSingle()).name, 'dupfold:$rep');
      expect((await db.select(db.feedItems).get()).where((row) => row.isRead),
          isEmpty,
          reason: 'folding must not link read state');
      final below = await controller.unreadRange(rep, above: false);
      expect(below, isNot(contains(group.last.id)),
          reason: 'folded members must not be marked read by range actions');

      container.dispose();
      await start();
      final reopened = await settle('all');
      expect(reopened.foldedGroups, {rep});

      await container
          .read(articleListControllerProvider('all').notifier)
          .toggleDuplicateGroup(rep);
      expect(read('all').requireValue.foldedGroups, isEmpty);
      expect(await db.select(db.homeEntries).get(), isEmpty);
    });

    test('folded range waits for highlights and keeps highlighted anchors', () async {
      final a = await addFeed(folderId: 10, title: 'A');
      final b = await addFeed(folderId: 10, title: 'B');
      final rep = await addItem(a, 'OpenAI releases GPT-5', publishedAt: now);
      final highlighted = await addItem(b, 'OpenAI releases GPT-5',
          publishedAt: now.subtract(const Duration(minutes: 1)));
      final hidden = await addItem(a, 'OpenAI releases GPT-5',
          publishedAt: now.subtract(const Duration(minutes: 2)));
      final end = await addItem(a, 'Other story',
          publishedAt: now.subtract(const Duration(minutes: 3)));
      final highlights = Completer<HighlightRules>();
      await start(highlights: highlights.future);
      final state = await settle('all');
      final controller = container.read(articleListControllerProvider('all').notifier);
      await controller.toggleDuplicateGroup(rep);
      final below = controller.unreadRange(rep, above: false);
      await Future<void>.delayed(Duration.zero);
      final rules = HighlightRules(feedIds: {b});
      highlights.complete(rules);
      expect(await below, [highlighted, end]);
      expect(await controller.unreadRange(highlighted, above: true), [rep]);
      expect(await controller.unreadRange(hidden, above: false), isEmpty);
      final groups = DuplicateArticleGroups.build(state.items, state.feedFolders);
      final visibility = DuplicateVisibility(groups, {rep}, rules);
      expect(visibility.anchorFor(highlighted), highlighted);
      expect(visibility.anchorFor(hidden), rep);
      expect(visibility.foldableGroupSizes, {rep: 2});
      expect(DuplicateVisibility(groups, {rep}, HighlightRules(feedIds: {a, b}))
          .foldableGroupSizes, isEmpty);
    });

    test('folded groups stay isolated per account', () async {
      final sync = SyncLocalDataSource();
      final account =
          await sync.upsertAccount(SyncAccountsCompanion.insert(serviceType: 0, createdAt: now));
      final feed = await addFeed(accountId: account, folderId: 10, title: 'Remote');
      for (final minute in [2, 1]) {
        await addItem(feed, 'OpenAI releases GPT-5',
            publishedAt: now.add(Duration(minutes: minute)),
            accountId: account);
      }
      await start(accountId: account);
      await container.read(accountSwitchProvider.notifier).switchAccount(account);
      final state = await settle('all');
      expect(state.items, hasLength(2));
      final rep = state.items.first.id;
      await container
          .read(articleListControllerProvider('all').notifier)
          .toggleDuplicateGroup(rep);
      expect(await DuplicateFoldStore.list(account), {rep});
      expect(await DuplicateFoldStore.list(null), isEmpty);
    });

    test('retains the opened article after reload but not after leaving',
        () async {
      final feed = await addFeed(title: 'Daily');
      for (var i = 0; i < 5; i++) {
        await addItem(feed, 'Story $i',
            publishedAt: now.add(Duration(minutes: i)));
      }
      await start();
      final key = 'feed_$feed';
      final provider = articleListControllerProvider(key);
      final visit = container.listen(provider, (_, __) {});
      final first = await settle(key);
      final target = first.items[2];
      final controller = container.read(provider.notifier);
      controller.openedArticle(target.id);
      await (db.update(db.feedItems)..where((t) => t.id.equals(target.id)))
          .write(const FeedItemsCompanion(isRead: Value(true)));

      await controller.reload();
      final reloaded = read(key).requireValue;
      expect(reloaded.items, hasLength(5));
      expect(reloaded.items[2].id, target.id);
      expect(reloaded.items[2].isRead, isTrue);
      expect(
          reloaded.items
              .where((item) => item.id != target.id)
              .every((item) => !item.isRead),
          isTrue,
          reason: 'retention must not change other rows');
      expect((await db.select(db.feedItems).get()).where((row) => row.isRead),
          hasLength(1));

      visit.close();
      await Future<void>.delayed(Duration.zero);
      container.listen(provider, (_, __) {});
      final reopened = await settle(key);
      expect(reopened.items.any((item) => item.id == target.id), isFalse);
      expect(reopened.items, hasLength(4));
    });

    test('unstarring the opened favorites article keeps the row until leaving',
        () async {
      final tagId = await db.into(db.tags).insert(TagsCompanion.insert(
            name: TagNames.favoritesName,
            isBuiltIn: const Value(true),
            createdAt: now,
          ));
      final feed = await addFeed(title: 'Daily');
      final id = await addItem(feed, 'Starred story',
          publishedAt: now, starred: true);
      await start();
      final key = 'tag_$tagId';
      final provider = articleListControllerProvider(key);
      final visit = container.listen(provider, (_, __) {});
      final first = await settle(key);
      expect(first.items.map((item) => item.id), [id]);
      final controller = container.read(provider.notifier);
      controller.openedArticle(id);
      await (db.update(db.feedItems)..where((t) => t.id.equals(id))).write(
          const FeedItemsCompanion(isStarred: Value(false)));

      await controller.finishReading();
      final afterFinish = read(key).requireValue;
      expect(afterFinish.items.map((item) => item.id), [id]);
      expect(afterFinish.items.single.isStarred, isFalse);
      expect(afterFinish.items.single.isRead, isFalse);

      await controller.reload();
      expect(read(key).requireValue.items.map((item) => item.id), [id]);

      visit.close();
      await Future<void>.delayed(Duration.zero);
      container.listen(provider, (_, __) {});
      expect(await settle(key), isA<ArticleListState>().having(
          (state) => state.items, 'items', isEmpty));
    });

    Future<void> openList(WidgetTester tester, {Future<HighlightRules>? rules}) async {
      final local = ProviderContainer(overrides: [
        activeAccountIdProvider.overrideWith((ref) async => null),
        if (rules != null)
          articleHighlightsProvider(null).overrideWith((ref) => rules),
      ]);
      addTearDown(local.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: local,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => ReederTheme(
              data: ProviderScope.containerOf(context, listen: false)
                  .read(currentThemeProvider),
              child: const ArticleListPage(timelineId: 'all'),
            ),
          ),
        ),
      ));
    }

    testWidgets('a saved fold waits for rules and has no button if all members stay visible',
        (tester) async {
      final feedA = await addFeed(folderId: 10, title: 'A');
      final feedB = await addFeed(folderId: 10, title: 'B');
      final rep = await addItem(feedA, 'OpenAI releases GPT-5', publishedAt: now);
      await addItem(feedB, 'OpenAI Releases GPT-5 - The Verge',
          publishedAt: now.subtract(const Duration(minutes: 1)));
      await DuplicateFoldStore.setFolded(null, rep, folded: true);
      final pending = Completer<HighlightRules>();
      await openList(tester, rules: pending.future);
      await tester.pump();
      await tester.pump();
      expect(find.text('OpenAI releases GPT-5'), findsNothing);
      expect(find.textContaining('similar'), findsNothing);
      pending.complete(HighlightRules(feedIds: {feedB}));
      await tester.pumpAndSettle();
      expect(find.text('OpenAI releases GPT-5'), findsOneWidget);
      expect(find.text('OpenAI Releases GPT-5 - The Verge'), findsOneWidget);
      expect(find.textContaining('similar'), findsNothing);
    });

    testWidgets('tapping fold hides the duplicate and expand restores it',
        (tester) async {
      final feedA = await addFeed(folderId: 10, title: 'A');
      final feedB = await addFeed(folderId: 10, title: 'B');
      await addItem(feedA, 'OpenAI releases GPT-5',
          publishedAt: now.add(const Duration(minutes: 2)));
      await addItem(feedB, 'OpenAI Releases GPT-5 - The Verge',
          publishedAt: now.add(const Duration(minutes: 1)));
      await openList(tester);
      await tester.pumpAndSettle();
      final strings = ArticleListStrings.of(
          tester.element(find.byType(ArticleListPage)));
      expect(find.text('OpenAI releases GPT-5'), findsOneWidget);
      expect(find.text('OpenAI Releases GPT-5 - The Verge'), findsOneWidget);

      await tester.tap(find.text(strings.foldDuplicates(2)));
      await tester.pumpAndSettle();
      expect(find.text('OpenAI releases GPT-5'), findsOneWidget);
      expect(find.text('OpenAI Releases GPT-5 - The Verge'), findsNothing);
      expect((await db.select(db.feedItems).get()).where((row) => row.isRead),
          isEmpty);

      await tester.tap(find.text(strings.unfoldDuplicates(2)));
      await tester.pumpAndSettle();
      expect(find.text('OpenAI Releases GPT-5 - The Verge'), findsOneWidget);
      expect((await db.select(db.feedItems).get()).where((row) => row.isRead),
          isEmpty);
    });
  });
}
