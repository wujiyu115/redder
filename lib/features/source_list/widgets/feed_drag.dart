import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/providers/account_provider.dart';

const _rootHeight = 52.0;

/// Lives above the lazy list so the root target stays reachable while scrolling.
class FeedDragArea extends StatefulWidget {
  const FeedDragArea({super.key, required this.onMove, required this.child});

  final void Function(Feed feed, int? folderId) onMove;
  final Widget child;

  @override
  State<FeedDragArea> createState() => _FeedDragAreaState();
}

class _FeedDragAreaState extends State<FeedDragArea> {
  Feed? active;
  EdgeDraggingAutoScroller? _scroller;
  Offset? _pointer;

  void start(Feed feed, ScrollableState scrollable) {
    if (active != null) return;
    setState(() => active = feed);
    _scroller = EdgeDraggingAutoScroller(scrollable,
        velocityScalar: 24, onScrollViewScrolled: _scroll);
  }

  void update(Feed feed, Offset pointer) {
    if (active?.id != feed.id) return;
    _pointer = pointer;
    _scroll();
  }

  void _scroll() {
    final pointer = _pointer;
    if (pointer == null || !mounted) return;
    final box = context.findRenderObject()! as RenderBox;
    final bottomInset = active?.folderId == null ? 0.0 : _rootHeight;
    final local = box.globalToLocal(pointer);
    if (local.dy >= box.size.height - bottomInset) {
      _scroller?.stopAutoScroll();
      return;
    }
    const edge = AppDimensions.spacingXXL;
    _scroller?.startAutoScrollIfNecessary(Rect.fromLTRB(pointer.dx,
        pointer.dy - edge, pointer.dx, pointer.dy + edge + bottomInset));
  }

  void end(Feed feed) {
    if (!mounted || active?.id != feed.id) return;
    _scroller?.stopAutoScroll();
    _scroller = null;
    _pointer = null;
    setState(() => active = null);
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (active?.folderId != null)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: _rootHeight,
          child: ColoredBox(
            color: theme.backgroundColor,
            child: FeedDropTarget(
              folderId: null,
              child: Center(
                child: Text(isZh ? '移出文件夹' : 'Move out of folder',
                    style: theme.typography.button
                        .copyWith(color: theme.accentColor)),
              ),
            ),
          ),
        ),
    ]);
  }
}

class FeedDropTarget extends StatelessWidget {
  const FeedDropTarget(
      {super.key, required this.folderId, required this.child});

  final int? folderId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final area = context.findAncestorStateOfType<_FeedDragAreaState>()!;
    bool accepts(Feed feed) =>
        identical(area.active, feed) && feed.folderId != folderId;
    return DragTarget<Feed>(
      hitTestBehavior: HitTestBehavior.opaque,
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) {
        // Scrolling can move a target away from a stationary pointer.
        final box = context.findRenderObject()! as RenderBox;
        if (accepts(details.data) &&
            box.size.contains(box.globalToLocal(details.offset))) {
          area.widget.onMove(details.data, folderId);
        }
      },
      builder: (context, candidates, rejected) => ColoredBox(
        color: candidates.isEmpty
            ? CupertinoColors.transparent
            : ReederTheme.of(context).accentColor.withValues(alpha: 0.16),
        child: child,
      ),
    );
  }
}

class FeedDragHandle extends StatefulWidget {
  const FeedDragHandle(
      {super.key, required this.feed, required this.icon, required this.onTap});

  final Feed feed;
  final Widget icon;
  final VoidCallback onTap;

  @override
  State<FeedDragHandle> createState() => _FeedDragHandleState();
}

class _FeedDragHandleState extends State<FeedDragHandle>
    with AutomaticKeepAliveClientMixin {
  @override
  bool wantKeepAlive = false;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final feed = widget.feed;
    final area = context.findAncestorStateOfType<_FeedDragAreaState>()!;
    final theme = ReederTheme.of(context);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final move = AppLocalizations.of(context)!.moveTo;
    return Semantics(
      button: true,
      label: '$move · ${feed.title}',
      hint: isZh
          ? '拖到文件夹或轻点选择位置'
          : 'Drag to a folder or tap to choose a location',
      onTap: widget.onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Draggable<Feed>(
          data: feed,
          maxSimultaneousDrags: 1,
          hitTestBehavior: HitTestBehavior.opaque,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          onDragStarted: () {
            wantKeepAlive = true;
            updateKeepAlive();
            area.start(feed, Scrollable.of(context));
          },
          onDragUpdate: (details) => area.update(feed, details.globalPosition),
          onDragEnd: (_) {
            wantKeepAlive = false;
            updateKeepAlive();
          },
          onDragCompleted: () => area.end(feed),
          onDraggableCanceled: (_, __) => area.end(feed),
          // Flutter keeps the drag overlay alive after the list is disposed.
          feedback: Consumer(
            builder: (_, ref, child) =>
                ref.watch(accountSwitchProvider) == feed.accountId &&
                        area.mounted
                    ? child!
                    : const SizedBox.shrink(),
            child: FractionalTranslation(
              translation: const Offset(-0.25, -1.4),
              child: Container(
                constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.55),
                padding: const EdgeInsets.all(AppDimensions.spacingS),
                decoration: BoxDecoration(
                  color: theme.backgroundColor,
                  borderRadius: BorderRadius.circular(AppDimensions.radiusS),
                  border: Border.all(color: theme.accentColor),
                ),
                child: Text(feed.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body
                        .copyWith(color: theme.primaryTextColor)),
              ),
            ),
          ),
          child: SizedBox.square(
            dimension: 44,
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Icon(CupertinoIcons.line_horizontal_3,
                      size: 12, color: theme.secondaryTextColor),
                  widget.icon,
                ]),
          ),
        ),
      ),
    );
  }
}
