import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_list/swipe_action.dart';

void main() {
  testWidgets('runs the configured action and keeps the row in the list',
      (tester) async {
    ArticleSwipeAction? action;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: ArticleSwipeItem(
          key: const ValueKey('article-swipe-1'),
          leftAction: ArticleSwipeAction.toggleRead,
          rightAction: ArticleSwipeAction.toggleStar,
          leftLabel: 'read',
          rightLabel: 'star',
          onAction: (value) async => action = value,
          child: const SizedBox(width: 300, height: 80, child: Text('article')),
        ),
      ),
    ));

    await tester.drag(find.text('article'), const Offset(-220, 0));
    await tester.pumpAndSettle();

    expect(action, ArticleSwipeAction.toggleRead);
    expect(find.text('article'), findsOneWidget);
  });

  testWidgets('short and long swipes pick their own actions per direction',
      (tester) async {
    final actions = <ArticleSwipeAction>[];
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: ArticleSwipeItem(
          leftAction: ArticleSwipeAction.toggleRead,
          rightAction: ArticleSwipeAction.toggleStar,
          leftLongAction: ArticleSwipeAction.nextArticle,
          rightLongAction: ArticleSwipeAction.later,
          leftLabel: 'read',
          rightLabel: 'star',
          leftLongLabel: 'next',
          rightLongLabel: 'later',
          onAction: (value) async => actions.add(value),
          child: const SizedBox(width: 300, height: 80, child: Text('article')),
        ),
      ),
    ));

    await tester.drag(find.text('article'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.text('article'), const Offset(-220, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.text('article'), const Offset(120, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.text('article'), const Offset(220, 0));
    await tester.pumpAndSettle();

    expect(actions, [
      ArticleSwipeAction.toggleRead,
      ArticleSwipeAction.nextArticle,
      ArticleSwipeAction.toggleStar,
      ArticleSwipeAction.later,
    ]);
  });

  testWidgets('long action stays silent on a short swipe when short is off',
      (tester) async {
    final actions = <ArticleSwipeAction>[];
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: ArticleSwipeItem(
          leftAction: ArticleSwipeAction.none,
          rightAction: ArticleSwipeAction.none,
          leftLongAction: ArticleSwipeAction.nextArticle,
          leftLabel: 'off',
          rightLabel: 'off',
          leftLongLabel: 'next',
          onAction: (value) async => actions.add(value),
          child: const SizedBox(width: 300, height: 80, child: Text('article')),
        ),
      ),
    ));

    await tester.drag(find.text('article'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);

    await tester.drag(find.text('article'), const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(actions, [ArticleSwipeAction.nextArticle]);
  });

  test('codec round-trips next article', () {
    expect(ArticleSwipeActionCodec.fromValue('next_article'),
        ArticleSwipeAction.nextArticle);
    expect(ArticleSwipeAction.nextArticle.value, 'next_article');
  });
}
