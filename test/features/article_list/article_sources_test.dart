import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/features/article_list/article_sources.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_dialog.dart';

void main() {
  test(
      'link keys drop tracking but retain business parameters, fragments and repeated values',
      () {
    const url = 'https://example.org/a?id=1&id=2#part';
    expect(
        articleLinkKey(
            'https://EXAMPLE.org/a?utm_source=test&id=1&gclid=A&id=2#part'),
        url);
    expect(articleLinkKey('https://example.org/a?id=2#part'), isNot(url));
    expect(articleLinkKey('https://example.org/a?id=1&id=2#other'), isNot(url));
  });
  testWidgets(
      'identical links retain their sources and choosing a copy opens only that article',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final source = ArticleLocalDataSource();
    final now = DateTime.now();
    for (final id in [1, 2]) {
      await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Feed $id',
          feedUrl: 'feed$id',
          createdAt: now,
          updatedAt: now));
    }
    const url = 'https://example.org/link';
    FeedItemsCompanion item(int id) => FeedItemsCompanion.insert(
        feedId: id,
        title: 'Story $id',
        url: url,
        content: Value('<p>Content $id</p>'),
        isStarred: Value(id == 2),
        publishedAt: now,
        fetchedAt: now,
        createdAt: now);
    await source.upsertAll([item(1), item(2)]);
    await source.upsert(item(1));
    await source.upsertAll([item(2), item(1)]);
    expect(await source.count(), 2);
    expect(await source.existingUrls([url], feedId: 3), isEmpty);
    expect(await source.existingUrls([url], feedId: 2), {url});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    container.read(appRouterProvider).push('/timeline/articles');
    await tester.pumpAndSettle();
    expect(find.text('Story 1'), findsNothing);
    for (final select in [false, true]) {
      await tester.tap(find.text(text.sourceCount(2)));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byType(ReederDialog), matching: find.text('Feed 2')),
          findsOneWidget);
      expect((await source.getUnreadIds()).length, 2);
      await tester.tap(find.text(select ? 'Feed 1' : text.cancel));
      await tester.pumpAndSettle();
    }
    final first = await source.getByUrl(url, feedId: 1);
    final second = await source.getByUrl(url, feedId: 2);
    expect(first!.isRead, isTrue);
    expect(second!.isRead, isFalse);
    expect(second.isStarred, isTrue);
  });
}
