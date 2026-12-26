import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart' show ContentType;
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/feed_repository.dart';
import 'package:reeder/features/search/search_controller.dart';
import 'package:reeder/features/search/search_page.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

class _NoFeedRepository extends FeedRepository {
  @override
  Future<Map<int, Feed>> getFeedsByIds(Set<int> ids, {int? accountId}) async =>
      const {};
}

class _PagingRepository extends ArticleRepository {
  _PagingRepository(this.pages, {this.pending = 0});
  final List<List<FeedItem>> pages;
  final int pending;
  final afterIds = <int?>[];

  @override
  Future<List<FeedItem>> searchArticles(String query,
      {int limit = 50,
      int? accountId,
      SearchOptions options = const SearchOptions(),
      FeedItem? after}) async {
    afterIds.add(after?.id);
    return afterIds.length <= pages.length ? pages[afterIds.length - 1] : [];
  }

  @override
  Future<int> pendingSearchCount({int? accountId}) async => pending;
}

FeedItem _item(int id) => FeedItem(
      id: id,
      feedId: 1,
      title: 'Item $id',
      url: 'https://example.com/$id',
      publishedAt: DateTime(2024, 1, 1).subtract(Duration(minutes: id)),
      fetchedAt: DateTime(2024, 1, 1),
      createdAt: DateTime(2024, 1, 1),
      contentType: ContentType.article,
      isRead: false,
      isStarred: false,
    );

void main() {
  testWidgets('a full page offers more results and says the index is behind',
      (tester) async {
    final repo = _PagingRepository([
      [for (var id = 1; id <= 100; id++) _item(id)],
      [_item(101)],
    ], pending: 12);
    final container = ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) => null),
      articleRepositoryProvider.overrideWithValue(repo),
      feedRepositoryProvider.overrideWithValue(_NoFeedRepository()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: ReederTheme(
        data: lightTheme,
        child: CupertinoApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SearchPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await container.read(searchControllerProvider.notifier).search('关键词');
    await tester.pumpAndSettle();

    expect(find.text('Some articles are still being indexed'), findsOneWidget);

    // Scrolling to the end pulls the next page in.
    for (var i = 0; i < 30; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(repo.afterIds, [null, 100]);
    expect(container.read(searchControllerProvider).results, hasLength(101));
    expect(find.text('Load more results'), findsNothing);
  });
}
