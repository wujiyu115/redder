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
}
