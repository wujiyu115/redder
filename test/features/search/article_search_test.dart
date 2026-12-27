import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/article_search.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/features/filter/filter_controller.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/search/search_controller.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

void main() {
  late AppDatabase db;
  late ArticleLocalDataSource source;
  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    source = ArticleLocalDataSource(db: db);
    final now = DateTime.now();
    await db.into(db.folders).insert(
        FoldersCompanion.insert(name: 'Tech', createdAt: now, updatedAt: now));
    for (final i in [1, 2]) {
      await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Feed $i',
          feedUrl: 'feed$i',
          folderId: Value(i == 1 ? 1 : null),
          createdAt: now,
          updatedAt: now));
    }
    for (final i in [1, 2, 3]) {
      await source.upsert(
          FeedItemsCompanion.insert(
              feedId: i == 1 ? 1 : 2,
              title: 'Post $i',
              url: 'post$i',
              summary: Value('About $i'),
              content:
                  Value('<p>${'x' * 210} Flutter数据库 100%_off &amp; More</p>'),
              isRead: Value(i == 2),
              isStarred: Value(i == 1),
              publishedAt: now.subtract(Duration(days: i == 2 ? 40 : 0)),
              fetchedAt: now,
              createdAt: now),
          accountId: i == 3 ? 2 : null);
    }
    await db.customStatement(
        "INSERT INTO tags(id,name,created_at,is_built_in) VALUES (1,'Later',1,1)");
    await db.customStatement(
        'INSERT INTO tagged_items(tag_id,item_id,tagged_at) VALUES(1,1,1)');
  });
  tearDown(AppDatabase.shutdown);
  test('matchingIds merges pending and indexed matches in bounded ID order',
      () async {
    final search = ArticleSearch(db);
    await search.indexBatch();
    await db.customStatement(
        "UPDATE feed_items SET content='Flutter new' WHERE id=2");
    const options = SearchOptions(field: SearchField.content);
    Future<List<int>> page(int after, int through, int limit) =>
        search.matchingIds('flutter', null, options,
            insertedAfter: after, throughId: through, limit: limit);
    expect(await page(0, 3, 5), [1, 2]);
    expect(await page(0, 3, 1), [1]);
    expect(await page(1, 3, 5), [2]);
    expect(await page(0, 1, 5), [1]);
    expect(await page(2, 3, 5), isEmpty);
    expect(await search.pendingCount(), 1);
  });

  test('full text snippets, literal operators, scope, changes and isolation',
      () async {
    for (final term in [
      '库',
      '数据',
      '数据库',
      'fLuTTeR数据',
      '100%_',
      '%',
      '_',
      '& More'
    ]) {
      final rows = await source.search(term);
      expect(rows.map((e) => e.id), [1, 2], reason: term);
      expect(rows.first.summary, contains('数据库'));
      expect(rows.first.summary, isNot(contains('<p>')));
      expect(rows.first.content, isNull);
    }
    expect(await source.search('100XXoff'), isEmpty);
    expect(await source.search('" OR *'), isEmpty);
    expect((await source.search('数据库', accountId: 2)).single.id, 3);
    expect(
        await source.search('数据库',
            options: const SearchOptions(field: SearchField.title)),
        isEmpty);
    expect(
        (await source.search('About 2',
                options: const SearchOptions(field: SearchField.summary)))
            .single
            .id,
        2);
    for (final scope in const [
      SearchOptions(field: SearchField.content, feedId: 1),
      SearchOptions(tagId: 1),
      SearchOptions(starred: true),
      SearchOptions(unread: true),
      SearchOptions(folderId: 1),
      SearchOptions(days: 7)
    ]) {
      expect((await source.search('数据库', options: scope)).single.id, 1);
    }
    await (db.update(db.feedItems)..where((r) => r.id.equals(1)))
        .write(const FeedItemsCompanion(content: Value('new body')));
    expect((await source.search('数据库')).single.id, 2);
    expect((await source.search('new body')).single.id, 1);
    await db.delete(db.feedItems).go();
    expect(
        await db.customSelect('SELECT * FROM article_search').get(), isEmpty);
  });
  testWidgets('save and edit this week’s unread search, page and open next',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel(text.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '数据库');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(text.searchFilters));
    await tester.pumpAndSettle();
    for (final label in [
      text.searchDates,
      text.thisWeek,
      text.unread,
      text.ok
    ]) {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.bySemanticsLabel(text.saveSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Weekly');
    await tester.tap(find.text(text.save));
    await tester.pumpAndSettle();
    final filter = await db.select(db.filters).getSingle();
    expect(filter.name, 'Weekly');
    final saved = SavedSearch.decode(filter.savedSearch!);
    expect(saved.options.unread, isTrue);
    expect(saved.options.since(DateTime(2026, 1, 1)), DateTime(2025, 12, 29));
    final now = DateTime.now();
    for (var i = 0; i < 40; i++) {
      await source.upsert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'New $i',
          url: 'url$i',
          content: const Value('数据库'),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now));
    }
    final key = 'filter_${filter.id}';
    final provider = articleListControllerProvider(key);
    container.listen(provider, (_, __) {});
    await tester.pumpAndSettle();
    final first = container.read(provider).requireValue.items;
    expect(first.length, lessThan(41));
    await source.markAsRead(first.first.id);
    await container.read(provider.notifier).loadMore();
    await tester.pumpAndSettle();
    final rows = container.read(provider).requireValue.items;
    expect(rows.map((e) => e.id).toSet(), hasLength(41));
    expect(
        await source.getNextArticleId(first.first.id,
            timelineId: key, accountId: null),
        first[1].id);
    expect(
        await source.getNextArticleId(rows.last.id,
            timelineId: key, accountId: null),
        isNull);
    final filters = container.read(filtersProvider.notifier);
    await filters.updateFilter(filter.id,
        name: 'Changed',
        search: const SavedSearch(
            'About 2', SearchOptions(field: SearchField.summary)));
    await tester.pumpAndSettle();
    expect(container.read(provider).requireValue.items.single.id, 2);
    await filters.deleteFilter(filter.id);
    await tester.pumpAndSettle();
    expect(container.read(provider).requireValue.items, isEmpty);
  });

  testWidgets(
      'search result scope picker and switching account clear prior results',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel(text.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '数据库');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(container.read(searchControllerProvider).results, hasLength(2));
    await tester.tap(find.bySemanticsLabel(text.searchFilters));
    await tester.pumpAndSettle();
    for (final label in [text.tags, text.later, text.ok]) {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(container.read(searchControllerProvider).results.single.id, 1);
    await db.customStatement(
        "INSERT INTO sync_accounts (id, service_type, is_active, created_at) VALUES (2,0,0,1)");
    await container.read(accountSwitchProvider.notifier).switchAccount(2);
    await tester.pumpAndSettle();
    expect(container.read(searchControllerProvider).results, isEmpty);
    expect(container.read(searchOptionsProvider).active, isFalse);
    expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty);
  });
}
