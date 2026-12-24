import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Paint after layout so the ruler follows lazy paragraphs without rebuilding
/// the article on every scroll tick.
class ReadingFocusOverlay extends StatelessWidget {
  const ReadingFocusOverlay(
      {super.key, required this.bodyKey, required this.controller});
  final GlobalKey bodyKey;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child:
            CustomPaint(painter: _ParagraphFocus(context, bodyKey, controller)),
      );
}

class _ParagraphFocus extends CustomPainter {
  _ParagraphFocus(this.overlay, this.bodyKey, ScrollController controller)
      : super(repaint: controller);

  final BuildContext overlay;
  final GlobalKey bodyKey;

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = overlay.findRenderObject() as RenderBox;
    final center = size.height / 2;
    var top = center - 46;
    var bottom = center + 46;
    var nearest = double.infinity;
    void visit(RenderObject node) {
      if (nearest == 0 || !node.attached) return;
      if (node is RenderParagraph && node.hasSize) {
        final y = viewport.globalToLocal(node.localToGlobal(Offset.zero)).dy;
        final end = y + node.size.height;
        if (!y.isFinite || end <= 0 || y >= size.height || end <= y) return;
        final distance = (center - center.clamp(y, end)).abs();
        if (distance < nearest) {
          nearest = distance;
          top = y;
          bottom = end;
        }
        return;
      }
      node.visitChildren(visit);
    }

    final body = bodyKey.currentContext?.findRenderObject();
    if (body != null) visit(body);
    final paint = Paint()..color = const Color(0x26000000);
    if (top > 0) canvas.drawRect(Rect.fromLTWH(0, 0, size.width, top), paint);
    if (bottom < size.height) {
      canvas.drawRect(Rect.fromLTRB(0, bottom, size.width, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_ParagraphFocus oldDelegate) => true;
}
