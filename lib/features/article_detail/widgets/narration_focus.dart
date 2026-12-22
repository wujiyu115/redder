import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Only the resolved text styles change as speech advances. Keep the parsed
/// document, its lazy slivers and inline players mounted.
class NarrationFocus extends InheritedWidget {
  const NarrationFocus(
      {super.key,
      required this.index,
      required this.color,
      required super.child});
  final int index;
  final Color color;

  @override
  bool updateShouldNotify(NarrationFocus oldWidget) =>
      index != oldWidget.index || color != oldWidget.color;

  // The active sentence can begin halfway through a rich paragraph.
  static bool reveal(BuildContext context, Color color) {
    final root = context.findRenderObject();
    if (root == null || !root.attached) return false;
    final scroll = Scrollable.of(context).position;
    double? target;
    void visit(RenderObject object) {
      if (target != null) return;
      if (object is RenderParagraph && object.hasSize) {
        var offset = 0;
        object.text.visitChildren((span) {
          final length = span is TextSpan ? span.text?.length ?? 0 : 1;
          if (length > 0 && span.style?.backgroundColor == color) {
            final boxes = object.getBoxesForSelection(TextSelection(
                baseOffset: offset, extentOffset: offset + length));
            if (boxes.isNotEmpty) {
              // Tables and code have their own horizontal viewport. Follow
              // the sentence in the article's vertical viewport instead.
              target = RenderAbstractViewport.of(root)
                  .getOffsetToReveal(object, .32, rect: boxes.first.toRect())
                  .offset;
              return false;
            }
          }
          offset += length;
          return true;
        });
      }
      object.visitChildren(visit);
    }

    visit(root);
    if (target == null) return false;
    final offset =
        target!.clamp(scroll.minScrollExtent, scroll.maxScrollExtent);
    if ((scroll.pixels - offset).abs() > 2) {
      scroll.animateTo(offset,
          duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    }
    return true;
  }
}
