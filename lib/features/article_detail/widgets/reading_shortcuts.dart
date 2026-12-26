import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Local wording for reader labels that the generated strings do not cover.
String readingText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

/// Announces a position the article content cannot describe on its own, such
/// as a page turn or a find hit. Callers skip it while the system TTS reads.
void announceReading(BuildContext context, String message) {
  SemanticsService.sendAnnouncement(
      View.of(context), message, Directionality.of(context));
}

/// Keyboard access for a reader page used with an external keyboard.
///
/// Directions match the swipe gestures, so forward is the next page or screen.
/// A focused text field keeps its own keys; only Escape still reaches the page.
class ReadingShortcuts extends StatefulWidget {
  const ReadingShortcuts({
    super.key,
    required this.focusNode,
    required this.onForward,
    required this.onBackward,
    required this.onFind,
    required this.onEscape,
    required this.child,
  });

  final FocusNode focusNode;
  final VoidCallback onForward;
  final VoidCallback onBackward;
  final VoidCallback onFind;
  final VoidCallback onEscape;
  final Widget child;

  @override
  State<ReadingShortcuts> createState() => _ReadingShortcutsState();
}

class _ReadingShortcutsState extends State<ReadingShortcuts> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_claimFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_claimFocus);
    super.dispose();
  }

  // Sheets, dialogs and the find field hand focus back to the route scope.
  void _claimFocus() {
    final primary = FocusManager.instance.primaryFocus;
    if (!mounted || primary is! FocusScopeNode || primary == widget.focusNode) {
      return;
    }
    if (primary == widget.focusNode.enclosingScope &&
        widget.focusNode.canRequestFocus) {
      widget.focusNode.requestFocus();
    }
  }

  static bool get _editing {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        (context.widget is EditableText ||
            context.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onEscape();
      return KeyEventResult.handled;
    }
    if (_editing) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      if (key == LogicalKeyboardKey.keyF) {
        widget.onFind();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (keyboard.isAltPressed || keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageDown) {
      widget.onForward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp) {
      widget.onBackward();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: widget.focusNode,
        autofocus: true,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: widget.child,
      );
}
