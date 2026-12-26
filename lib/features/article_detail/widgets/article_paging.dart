import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';

import '../../../core/theme/app_theme.dart';
import 'reading_shortcuts.dart';

class ArticlePaging extends StatefulWidget {
  const ArticlePaging({
    super.key,
    required this.controller,
    required this.bodyKey,
    required this.onExit,
    required this.child,
  });

  final ScrollController controller;
  final GlobalKey bodyKey;
  final VoidCallback? onExit;
  final Widget child;

  @override
  State<ArticlePaging> createState() => ArticlePagingState();
}

class ArticlePagingState extends State<ArticlePaging> {
  bool _previous = false;
  bool _next = false;
  int _page = 1;
  final _starts = <double>[];
  double? _lastOffset;
  double? _lastHeight;

  void turn(int direction) {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return;
    }
    final height = position.viewportDimension;
    final start = position.pixels;
    if (height <= 0 || !height.isFinite) return;
    if (_lastOffset != start || _lastHeight != height) {
      _starts.clear();
      _page = (start / height).round() + 1;
    }
    _lastHeight = height;
    // pointerScroll clamps at both ends and counts as user input for ReadingProgress.
    if (direction > 0) {
      if (position.extentAfter <= 0) return;
      _starts.add(start);
      final overlap = position.extentAfter <= height
          ? 0.0
          : _overlap(height, forward: true);
      position.pointerScroll(height - overlap);
    } else if (_starts.isNotEmpty) {
      position.pointerScroll(_starts.removeLast() - start);
    } else if (position.extentBefore > 0) {
      position.pointerScroll(-height);
      // After a manual scroll the previous sliver may not be mounted yet.
      final target = position.pixels;
      if (position.extentBefore > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !widget.controller.hasClients ||
              widget.controller.position != position ||
              position.pixels != target ||
              position.viewportDimension != height) {
            return;
          }
          final overlap = _overlap(height, forward: false);
          if (overlap > 0) position.pointerScroll(overlap);
        });
      }
    }
    _lastOffset = position.pixels;
    if (position.pixels == start) return;
    _page = _page + (direction > 0 ? 1 : -1);
    if (_page < 1) _page = 1;
    // Paging is off while the article is spoken, so this never races the TTS.
    announceReading(
        context, readingText(context, '第 $_page 页', 'Page $_page'));
  }

  // Prefer a nearby paragraph or image start, then a line of a long paragraph.
  // Limit overlap to a quarter page so oversized images cannot stall paging.
  double _overlap(double height, {required bool forward}) {
    final body = widget.bodyKey.currentContext?.findRenderObject();
    if (body == null || !body.attached) return 0;
    final viewport = RenderAbstractViewport.maybeOf(body);
    if (viewport == null) return 0;
    final edge = forward ? height : 0.0;
    final limit = height / 4;
    double? block, line;
    double distance(double y) => forward ? edge - y : y;
    void visit(RenderObject node) {
      if (node is RenderBox &&
          node.hasSize &&
          (node is RenderParagraph || node is RenderImage)) {
        final top = node.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final gap = distance(top);
        if (gap >= 0 && gap <= limit && (block == null || gap < block!)) {
          block = gap;
        }
        if (node is RenderParagraph &&
            top < edge &&
            top + node.size.height > edge) {
          // Query only the lines around the break, even for very long text.
          final local = edge - top;
          final from = node.getPositionForOffset(Offset(0, local - limit));
          final to =
              node.getPositionForOffset(Offset(node.size.width, local + limit));
          final boxes = node.getBoxesForSelection(
              TextSelection(baseOffset: from.offset, extentOffset: to.offset),
              boxHeightStyle: BoxHeightStyle.max);
          for (final box in boxes) {
            final gap = distance(top + box.top);
            if (gap >= 0 && gap <= limit && (line == null || gap < line!)) {
              line = gap;
            }
          }
        }
      }
      node.visitChildren(visit);
    }

    visit(body);
    return block ?? line ?? 0;
  }

  // Lazy images and changes to the viewport also move the page boundaries.
  bool _update(ScrollMetrics metrics, int depth) {
    if (depth != 0 || widget.onExit == null) return false;
    final previous = metrics.extentBefore > 0;
    final next = metrics.extentAfter > 0;
    if (previous != _previous || next != _next) {
      setState(() {
        _previous = previous;
        _next = next;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final theme = ReederTheme.of(context);
    Widget button(String label, VoidCallback? action, {String? hint}) =>
        Expanded(
          child: Semantics(
            button: true,
            enabled: action != null,
            label: label,
            hint: hint,
            onTap: action,
            child: ExcludeSemantics(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                onPressed: action,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      style: theme.typography.caption.copyWith(
                          color: action == null
                              ? theme.tertiaryTextColor
                              : theme.accentColor)),
                ),
              ),
            ),
          ),
        );
    return Column(children: [
      Expanded(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (event) => _update(event.metrics, event.depth),
          child: NotificationListener<ScrollNotification>(
            onNotification: (event) => _update(event.metrics, event.depth),
            child: widget.child,
          ),
        ),
      ),
      if (widget.onExit != null)
        Row(children: [
          button(zh ? '上一页' : 'Previous page', _previous ? () => turn(-1) : null,
              hint: 'PageUp'),
          button(zh ? '连续滚动' : 'Continuous scroll', widget.onExit,
              hint: zh ? '关闭分页' : 'Turn paging off'),
          button(zh ? '下一页' : 'Next page', _next ? () => turn(1) : null,
              hint: 'PageDown'),
        ]),
    ]);
  }
}
