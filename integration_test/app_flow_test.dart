import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/feed_local_ds.dart';
import 'package:reeder/features/article_detail/article_detail_page.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/search/search_page.dart';
import 'package:reeder/features/settings/settings_page.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const articleTitle = 'MuMu sample article';
  const feedTitle = 'MuMu sample feed';

  setUp(() async {
    await AppDatabase.initializeForTesting();
    final now = DateTime.now();
    final feedId = await FeedLocalDataSource().upsert(FeedsCompanion.insert(
      title: feedTitle,
      feedUrl: 'https://example.com/feed.xml',
      createdAt: now,
      updatedAt: now,
    ));
    await ArticleLocalDataSource().upsert(FeedItemsCompanion.insert(
      feedId: feedId,
      title: articleTitle,
      url: 'https://example.com/article',
      publishedAt: now,
      fetchedAt: now,
      createdAt: now,
    ));
  });

  tearDown(AppDatabase.shutdown);

  Future<AppLocalizations> launch(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await tester.pumpAndSettle();
    final sources = find.byType(SourceListPage);
    expect(sources, findsOneWidget);
    return AppLocalizations.of(tester.element(sources))!;
  }

  testWidgets('opens settings and returns to subscriptions', (tester) async {
    await launch(tester);
    await tester.tap(find.text('⚙'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SourceListPage), findsOneWidget);
  });

  testWidgets('searches, reads, and finds a starred article in Favorites',
      (tester) async {
    final l10n = await launch(tester);
    await tester.tap(find.text('🔍'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'MuMu sample');
    await tester.pumpAndSettle();
    final result = find.text(articleTitle, findRichText: true);
    expect(result, findsOneWidget);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleDetailPage), findsOneWidget);

    await tester.tap(find.text(l10n.favorite));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SourceListPage), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text(l10n.favorite),
      180,
      scrollable: find.byType(Scrollable),
    );
    await tester.tap(find.text(l10n.favorite));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleListPage), findsOneWidget);
    expect(find.text(articleTitle), findsOneWidget);
  });
}
