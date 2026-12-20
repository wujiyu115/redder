import 'package:flutter/widgets.dart';

/// Actions available from an article row swipe.
enum ArticleSwipeAction { none, toggleRead, toggleStar, later }

extension ArticleSwipeActionCodec on ArticleSwipeAction {
  String get value => switch (this) {
        ArticleSwipeAction.none => 'none',
        ArticleSwipeAction.toggleRead => 'toggle_read',
        ArticleSwipeAction.toggleStar => 'toggle_star',
        ArticleSwipeAction.later => 'later',
      };

  static ArticleSwipeAction fromValue(String value) => switch (value) {
        'toggle_read' => ArticleSwipeAction.toggleRead,
        'toggle_star' => ArticleSwipeAction.toggleStar,
        'later' => ArticleSwipeAction.later,
        _ => ArticleSwipeAction.none,
      };
}

class ArticleSwipeItem extends StatelessWidget {
  final Widget child;
  final ArticleSwipeAction leftAction;
  final ArticleSwipeAction rightAction;
  final String leftLabel;
  final String rightLabel;
  final Future<void> Function(ArticleSwipeAction action) onAction;

  const ArticleSwipeItem({
    super.key,
    required this.child,
    required this.leftAction,
    required this.rightAction,
    required this.leftLabel,
    required this.rightLabel,
    required this.onAction,
  });

  DismissDirection get _direction {
    if (leftAction == ArticleSwipeAction.none &&
        rightAction == ArticleSwipeAction.none) {
      return DismissDirection.none;
    }
    if (leftAction == ArticleSwipeAction.none) {
      return DismissDirection.endToStart;
    }
    if (rightAction == ArticleSwipeAction.none) {
      return DismissDirection.startToEnd;
    }
    return DismissDirection.horizontal;
  }

  Widget _background(String label, Color color, Alignment alignment) =>
      Container(
        color: color,
        alignment: alignment,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(label, style: const TextStyle(color: Color(0xFFFFFFFF))),
      );

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: key ?? ValueKey(child.hashCode),
      direction: _direction,
      dismissThresholds: const {DismissDirection.horizontal: 0.35},
      confirmDismiss: (direction) async {
        final action =
            direction == DismissDirection.startToEnd ? rightAction : leftAction;
        if (action == ArticleSwipeAction.none) return false;
        await onAction(action);
        return false;
      },
      background: _background(
        rightLabel,
        const Color(0xFF4C8D5A),
        Alignment.centerLeft,
      ),
      secondaryBackground: _background(
        leftLabel,
        const Color(0xFFB26A35),
        Alignment.centerRight,
      ),
      child: child,
    );
  }
}
