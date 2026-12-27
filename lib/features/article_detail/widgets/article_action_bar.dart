import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';
import 'reading_shortcuts.dart';

class ArticleActionBar extends StatelessWidget {
  const ArticleActionBar({
    super.key,
    this.onOpenOriginal,
    this.onReadAloud,
    this.onReadFromCurrent,
    this.onChooseVoice,
    this.onLayout,
    this.onAutoScroll,
    this.onSummary,
    this.onEnablePaging,
    this.onReadingFocus,
    this.onReadingStats,
    this.onSaveOffline,
    this.offlineLabel,
    this.onAddNarrationQueue,
    this.onOpenNarrationQueue,
    required this.readingAloud,
    required this.isStarred,
    required this.isRead,
    required this.tagStates,
    this.laterTagId,
    this.bookmarksTagId,
    required this.onToggleStar,
    required this.onToggleTag,
    required this.onMarkAsUnread,
    required this.onShare,
    required this.onNextArticle,
  });

  final VoidCallback? onOpenOriginal;
  final VoidCallback? onReadAloud;
  final VoidCallback? onReadFromCurrent;
  final VoidCallback? onChooseVoice;
  final VoidCallback? onLayout;
  final VoidCallback? onAutoScroll;
  final VoidCallback? onSummary;
  final VoidCallback? onEnablePaging;
  final VoidCallback? onReadingFocus;
  final VoidCallback? onReadingStats;
  final VoidCallback? onSaveOffline;
  final String? offlineLabel;
  final VoidCallback? onAddNarrationQueue;
  final VoidCallback? onOpenNarrationQueue;
  final bool readingAloud;
  final bool isStarred;
  final bool isRead;
  final Map<int, bool> tagStates;
  final int? laterTagId;
  final int? bookmarksTagId;
  final VoidCallback onToggleStar;
  final ValueChanged<int> onToggleTag;
  final VoidCallback onMarkAsUnread;
  final VoidCallback onShare;
  final VoidCallback? onNextArticle;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final later = laterTagId;
    final queued = later != null && tagStates[later] == true;
    final tools = [
      if (onOpenOriginal != null)
        (
          CupertinoIcons.arrow_up_right_square,
          l10n.openOriginal,
          onOpenOriginal!
        ),
      if (onSummary != null)
        (
          CupertinoIcons.text_quote,
          readingText(context, '摘录式摘要', 'Extractive summary'),
          onSummary!
        ),
      if (onAutoScroll != null)
        (CupertinoIcons.arrow_down_circle, l10n.autoScroll, onAutoScroll!),
      if (onReadFromCurrent != null && !readingAloud)
        (CupertinoIcons.play_arrow, l10n.readFromHere, onReadFromCurrent!),
      if (onReadAloud != null)
        (CupertinoIcons.speaker_2, l10n.readAloud, onReadAloud!),
      if (onLayout != null)
        (CupertinoIcons.textformat, l10n.readingLayout, onLayout!),
      if (onReadingStats != null)
        (CupertinoIcons.chart_bar, l10n.readingStats, onReadingStats!),
      if (onChooseVoice != null)
        (CupertinoIcons.waveform, l10n.chooseVoice, onChooseVoice!),
      if (onEnablePaging != null)
        (
          CupertinoIcons.arrow_left_right,
          l10n.localeName.startsWith('zh') ? '左右翻页' : 'Swipe to turn pages',
          onEnablePaging!
        ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.backgroundColor,
        border: Border(
            top: BorderSide(
                color: theme.separatorColor,
                width: AppDimensions.separatorThickness)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionButton(
            icon: queued ? CupertinoIcons.clock_fill : CupertinoIcons.clock,
            label: l10n.later,
            selected: queued,
            onPressed: later == null ? null : () => onToggleTag(later),
          ),
          _ActionButton(
            icon: isStarred ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
            label: l10n.favorite,
            selected: isStarred,
            onPressed: onToggleStar,
          ),
          if (readingAloud)
            _ActionButton(
                icon: CupertinoIcons.stop_circle,
                label: l10n.stopReading,
                selected: true,
                onPressed: onReadAloud)
          else if (tools.length == 1)
            _ActionButton(
                icon: tools.single.$1,
                label: tools.single.$2,
                onPressed: tools.single.$3)
          else if (tools.isNotEmpty)
            _ReadingTools(tools),
          _ActionButton(
            icon: CupertinoIcons.chevron_forward,
            label: l10n.nextArticle,
            onPressed: onNextArticle,
          ),
          _ActionButton(
            icon: CupertinoIcons.ellipsis,
            label: l10n.moreActions,
            onPressed: () => _showMore(context),
          ),
        ].map((button) => Expanded(child: button)).toList(),
      ),
    );
  }

  Future<void> _showMore(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final l10n = AppLocalizations.of(context)!;
    final bookmark = bookmarksTagId;
    final action = await ReederPopupMenu.show(
      context: context,
      position: box.localToGlobal(box.size.topRight(Offset.zero)),
      items: [
        ReederPopupMenuItem(
            id: 'unread', label: l10n.markUnread, isDisabled: !isRead),
        if (bookmark != null)
          ReederPopupMenuItem(
              id: 'bookmark',
              label: l10n.bookmark,
              icon: Icon(
                  tagStates[bookmark] == true
                      ? CupertinoIcons.bookmark_fill
                      : CupertinoIcons.bookmark,
                  size: 18)),
        ReederPopupMenuItem(id: 'share', label: l10n.share),
        if (onReadingFocus != null)
          ReederPopupMenuItem(id: 'reading_focus', label: l10n.readingFocus),
        if (onSaveOffline != null)
          ReederPopupMenuItem(
              id: 'save_offline', label: offlineLabel ?? l10n.saveOffline),
        if (onAddNarrationQueue != null)
          ReederPopupMenuItem(
              id: 'add_narration_queue', label: l10n.addNarrationQueue),
        if (onOpenNarrationQueue != null)
          ReederPopupMenuItem(id: 'narration_queue', label: l10n.narrationQueue),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case 'unread':
        onMarkAsUnread();
      case 'bookmark':
        if (bookmark != null) onToggleTag(bookmark);
      case 'share':
        onShare();
      case 'reading_focus':
        onReadingFocus?.call();
      case 'save_offline':
        onSaveOffline?.call();
      case 'add_narration_queue':
        onAddNarrationQueue?.call();
      case 'narration_queue':
        onOpenNarrationQueue?.call();
    }
  }
}

class _ReadingTools extends StatefulWidget {
  const _ReadingTools(this.actions);
  final List<(IconData, String, VoidCallback)> actions;

  @override
  State<_ReadingTools> createState() => _ReadingToolsState();
}

class _ReadingToolsState extends State<_ReadingTools> {
  final _portal = OverlayPortalController();

  void _close() {
    if (_portal.isShowing) setState(_portal.hide);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final open = _portal.isShowing;
    return PopScope(
      canPop: !open,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: TapRegion(
        groupId: _portal,
        onTapOutside: open ? (_) => _close() : null,
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: (context, info) {
            final top = MatrixUtils.transformPoint(
                    info.childPaintTransform, Offset.zero)
                .dy;
            return Padding(
              padding: EdgeInsets.only(
                  bottom:
                      info.overlaySize.height - top + AppDimensions.spacingS),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  bottom: false,
                  minimum: const EdgeInsets.symmetric(
                      horizontal: AppDimensions.pagePaddingH),
                  child: TapRegion(
                    groupId: _portal,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 380),
                      padding: const EdgeInsets.all(AppDimensions.spacingS),
                      decoration: BoxDecoration(
                        color: theme.cardBackgroundColor,
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radius),
                        border: Border.all(
                            color: theme.separatorColor,
                            width: AppDimensions.separatorThickness),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x26000000),
                              blurRadius: 16,
                              offset: Offset(0, 4))
                        ],
                      ),
                      child: SingleChildScrollView(
                        child: LayoutBuilder(builder: (context, constraints) {
                          final columns = widget.actions.length > 3
                              ? 3
                              : widget.actions.length;
                          return Wrap(
                              alignment: WrapAlignment.center,
                              children: [
                                for (final (icon, label, action)
                                    in widget.actions)
                                  SizedBox(
                                      width: constraints.maxWidth / columns,
                                      child: _ActionButton(
                                          icon: icon,
                                          label: label,
                                          accent: true,
                                          onPressed: () {
                                            _close();
                                            action();
                                          })),
                              ]);
                        }),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          child: Semantics(
              expanded: open,
              child: _ActionButton(
                icon: CupertinoIcons.book,
                label: AppLocalizations.of(context)!.readingTools,
                selected: open,
                onPressed: () => setState(_portal.toggle),
              )),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected,
    this.accent = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool? selected;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final color = onPressed == null
        ? theme.tertiaryTextColor
        : accent || selected == true
            ? theme.accentColor
            : theme.iconColor;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      selected: selected,
      label: label,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: CupertinoButton(
          padding: const EdgeInsets.symmetric(
              vertical: AppDimensions.spacingS,
              horizontal: AppDimensions.spacingXS),
          onPressed: onPressed,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: AppDimensions.spacingXS),
              if (accent)
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        style: theme.typography.caption.copyWith(color: color)))
              else
                Text(label,
                    textAlign: TextAlign.center,
                    style: theme.typography.caption.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
