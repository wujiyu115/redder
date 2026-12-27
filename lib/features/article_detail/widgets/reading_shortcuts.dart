import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

enum TimelineJump { saved, latest, top }

/// Local wording for reader labels that the generated strings do not cover.
String readingText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

/// Announces a position the article content cannot describe on its own, such
/// as a page turn or a find hit. Callers skip it while the system TTS reads.
void announceReading(BuildContext context, String message) {
  SemanticsService.sendAnnouncement(
      View.of(context), message, Directionality.of(context));
}

/// External keyboard commands shared by the timeline and article reader.
///
/// Directions match the swipe gestures, so forward is the next page or screen.
/// A focused text field keeps its own keys; only Escape still reaches the page.
class ReadingShortcuts extends StatefulWidget {
  const ReadingShortcuts({
    super.key,
    required this.focusNode,
    required this.onAdjacent,
    required this.onOpen,
    required this.onLater,
    required this.onBookmark,
    required this.onFavorite,
    required this.onTimeline,
    required this.onSpace,
    required this.onBackward,
    this.onForward,
    this.onFind,
    this.onEscape,
    required this.child,
  });

  final FocusNode focusNode;
  final void Function({required bool newer}) onAdjacent;
  final VoidCallback onOpen;
  final VoidCallback? onLater;
  final VoidCallback? onBookmark;
  final VoidCallback onFavorite;
  final ValueChanged<TimelineJump> onTimeline;
  final ValueChanged<bool> onSpace;
  final ValueChanged<bool>? onForward;
  final VoidCallback onBackward;
  final VoidCallback? onFind;
  final VoidCallback? onEscape;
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
    if (ModalRoute.isCurrentOf(context) == false) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final shift = keyboard.isShiftPressed;
    final repeat = event is KeyRepeatEvent;
    VoidCallback? action;
    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      if (!shift &&
          keyboard.isControlPressed != keyboard.isMetaPressed &&
          key == LogicalKeyboardKey.keyF &&
          !_editing) {
        action = widget.onFind;
      }
    } else if (!shift && key == LogicalKeyboardKey.escape) {
      action = widget.onEscape;
    } else if (_editing) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.space) {
      if (shift) {
        widget.onBackward();
      } else {
        widget.onSpace(repeat);
      }
      return KeyEventResult.handled;
    } else if (!shift) {
      if (widget.onForward != null) {
        if (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.pageDown) {
          widget.onForward!(repeat);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.pageUp) {
          widget.onBackward();
          return KeyEventResult.handled;
        }
      }
      action = switch (key) {
        LogicalKeyboardKey.keyJ => () => widget.onAdjacent(newer: false),
        LogicalKeyboardKey.keyK => () => widget.onAdjacent(newer: true),
        LogicalKeyboardKey.keyO => widget.onOpen,
        LogicalKeyboardKey.keyL => widget.onLater,
        LogicalKeyboardKey.keyB => widget.onBookmark,
        LogicalKeyboardKey.keyF => widget.onFavorite,
        LogicalKeyboardKey.keyS => () => widget.onTimeline(TimelineJump.saved),
        LogicalKeyboardKey.keyD => () => widget.onTimeline(TimelineJump.latest),
        LogicalKeyboardKey.keyA => () => widget.onTimeline(TimelineJump.top),
        _ => null,
      };
    }
    if (action == null) return KeyEventResult.ignored;
    if (!repeat) action();
    return KeyEventResult.handled;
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
