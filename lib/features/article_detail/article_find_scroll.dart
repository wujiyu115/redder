import 'package:flutter/widgets.dart';

/// Keeps the reading offset across the content rebuild that opening or closing
/// the find bar causes: the HTML view starts a fresh document, so its extent is
/// briefly zero and the scroll offset would otherwise collapse to the top.
class FindScrollMemory {
  double? _offset;

  /// Remembers where the reader was before find took over the view.
  void remember(ScrollController controller) {
    _offset = controller.hasClients ? controller.offset : null;
  }

  /// Puts the saved offset back once the rebuilt document is tall enough.
  ///
  /// Retries for a few frames because the new document is parsed off-thread.
  void restore(ScrollController controller) {
    final target = _offset;
    _offset = null;
    if (target == null) return;
    var frames = 20;
    void attempt() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!controller.hasClients || frames-- <= 0) return;
        final position = controller.position;
        controller.jumpTo(
            target.clamp(position.minScrollExtent, position.maxScrollExtent));
        if (position.maxScrollExtent < target) attempt();
      });
    }

    attempt();
  }
}
