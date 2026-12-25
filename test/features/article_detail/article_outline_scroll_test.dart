import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  testWidgets('opening the outline follows scrolling past unmounted headings',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    final content = ['First', 'Second'].map((section) {
      final paragraphs = List.generate(60, (i) => '<p>$section paragraph $i</p>');
      return '<h2>$section</h2>${paragraphs.join()}';
    }).join();
    final id = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Story',
          content: Value(content),
          url: 'https://example.com/story',
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
        ));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.read(appRouterProvider).push('/timeline/feed_1/article/$id');
    await tester.pumpAndSettle();
    final progress = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(progress))!;
    final theme =
        ReederTheme.of(tester.element(find.bySemanticsLabel(t.articleOutline)));
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    final body = find.byType(ArticleContentView);
    for (final (fraction, expected) in [(0.8, 'Second'), (0.2, 'First')]) {
      scroll.jumpTo(scroll.position.maxScrollExtent * fraction);
      await tester.pumpAndSettle();
      expect(tester.widget<ArticleContentView>(body).content, content);
      expect(find.text(expected, findRichText: true), findsNothing);
      await tester.tap(find.bySemanticsLabel(t.articleOutline));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text(expected)).style?.color,
          theme.accentColor);
      await tester.tap(find.text(t.close));
      await tester.pumpAndSettle();
    }
  });
}
