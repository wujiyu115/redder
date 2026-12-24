import 'dart:async';

import 'package:flutter/widgets.dart';

/// Actions available from an article row swipe.
enum ArticleSwipeAction { none, toggleRead, toggleStar, later, nextArticle }

extension ArticleSwipeActionCodec on ArticleSwipeAction {
  String get value => switch (this) {
        ArticleSwipeAction.none => 'none',
        ArticleSwipeAction.toggleRead => 'toggle_read',
        ArticleSwipeAction.toggleStar => 'toggle_star',
        ArticleSwipeAction.later => 'later',
        ArticleSwipeAction.nextArticle => 'next_article',
      };

  static ArticleSwipeAction fromValue(String value) => switch (value) {
        'toggle_read' => ArticleSwipeAction.toggleRead,
        'toggle_star' => ArticleSwipeAction.toggleStar,
        'later' => ArticleSwipeAction.later,
        'next_article' => ArticleSwipeAction.nextArticle,
        _ => ArticleSwipeAction.none,
      };
}

/// Horizontal swipe target with separate short and long drag thresholds.
class ArticleSwipeItem extends StatefulWidget {
  final Widget child;
  final ArticleSwipeAction leftAction;
  final ArticleSwipeAction rightAction;
  final ArticleSwipeAction leftLongAction;
  final ArticleSwipeAction rightLongAction;
  final String leftLabel;
  final String rightLabel;
  final String? leftLongLabel;
  final String? rightLongLabel;
  final Future<void> Function(ArticleSwipeAction action) onAction;

  const ArticleSwipeItem({
    super.key,
    required this.child,
    required this.leftAction,
    required this.rightAction,
    this.leftLongAction = ArticleSwipeAction.none,
    this.rightLongAction = ArticleSwipeAction.none,
    required this.leftLabel,
    required this.rightLabel,
    this.leftLongLabel,
    this.rightLongLabel,
    required this.onAction,
  });

  @override
  State<ArticleSwipeItem> createState() => _ArticleSwipeItemState();
}

class _ArticleSwipeItemState extends State<ArticleSwipeItem> {
  static const _shortThreshold = 0.35;
  static const _longThreshold = 0.65;

  double _offset = 0;
  double _width = 0;
  bool _dragging = false;

  double get _currentWidth => context.size?.width ?? _width;

  bool get _hasLeft =>
      widget.leftAction != ArticleSwipeAction.none ||
      widget.leftLongAction != ArticleSwipeAction.none;
  bool get _hasRight =>
      widget.rightAction != ArticleSwipeAction.none ||
      widget.rightLongAction != ArticleSwipeAction.none;

  void _onDragStart(DragStartDetails details) {
    final width = _currentWidth;
    setState(() {
      _dragging = true;
      if (width > 0) _width = width;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    var next = _offset + (details.primaryDelta ?? 0);
    if ((next > 0 && !_hasRight) || (next < 0 && !_hasLeft)) {
      next = _offset;
    }
    final width = _currentWidth;
    if (width > 0) next = next.clamp(-width, width).toDouble();
    if (next != _offset) {
      setState(() {
        if (width > 0) _width = width;
        _offset = next;
      });
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final offset = _offset;
    setState(() {
      _dragging = false;
      _offset = 0;
    });
    final width = _currentWidth;
    if (width <= 0 || offset == 0) return;
    final fraction = offset.abs() / width;
    final isRight = offset > 0;
    final shortAction = isRight ? widget.rightAction : widget.leftAction;
    final longAction = isRight ? widget.rightLongAction : widget.leftLongAction;
    final action =
        longAction != ArticleSwipeAction.none && fraction >= _longThreshold
            ? longAction
            : fraction >= _shortThreshold
                ? shortAction
                : ArticleSwipeAction.none;
    if (action != ArticleSwipeAction.none) {
      unawaited(widget.onAction(action));
    }
  }

  void _onDragCancel() {
    setState(() {
      _dragging = false;
      _offset = 0;
    });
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
    final width = _width;
    final fraction = width > 0 ? _offset.abs() / width : 0.0;
    final isRight = _offset > 0;
    final isLeft = _offset < 0;
    final shortAction = isRight ? widget.rightAction : widget.leftAction;
    final longAction = isRight ? widget.rightLongAction : widget.leftLongAction;
    final showLong = longAction != ArticleSwipeAction.none &&
        (shortAction == ArticleSwipeAction.none || fraction >= _longThreshold);
    final label = showLong
        ? ((isRight ? widget.rightLongLabel : widget.leftLongLabel) ??
            (isRight ? widget.rightLabel : widget.leftLabel))
        : (isRight ? widget.rightLabel : widget.leftLabel);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: ClipRect(
        child: Stack(
          children: [
            if (isRight)
              Positioned.fill(
                child: _background(
                  label,
                  const Color(0xFF4C8D5A),
                  Alignment.centerLeft,
                ),
              ),
            if (isLeft)
              Positioned.fill(
                child: _background(
                  label,
                  const Color(0xFFB26A35),
                  Alignment.centerRight,
                ),
              ),
            AnimatedSlide(
              offset: Offset(width > 0 ? _offset / width : 0, 0),
              duration:
                  _dragging ? Duration.zero : const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
