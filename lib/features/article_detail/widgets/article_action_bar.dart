import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';
import '../article_archive_page.dart';
import 'reading_shortcuts.dart';

typedef _Tool = (IconData, String, VoidCallback);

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
    this.onArchive,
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
  final VoidCallback? onArchive;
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
    final article = <_Tool>[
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
      if (onReadingStats != null)
        (CupertinoIcons.chart_bar, l10n.readingStats, onReadingStats!),
    ];
    final narration = <_Tool>[
      if (onReadAloud != null)
        (CupertinoIcons.speaker_2, l10n.readAloud, onReadAloud!),
      if (onReadFromCurrent != null)
        (CupertinoIcons.play_arrow, l10n.readFromHere, onReadFromCurrent!),
      if (onChooseVoice != null)
        (CupertinoIcons.waveform, l10n.chooseVoice, onChooseVoice!),
    ];
    final reading = <_Tool>[
      if (onLayout != null)
        (CupertinoIcons.textformat, l10n.readingLayout, onLayout!),
      if (onReadingFocus != null)
        (
          CupertinoIcons.rectangle_compress_vertical,
          l10n.readingFocus,
          onReadingFocus!
        ),
      if (onAutoScroll != null)
        (CupertinoIcons.arrow_down_circle, l10n.autoScroll, onAutoScroll!),
      if (onEnablePaging != null)
        (
          CupertinoIcons.arrow_left_right,
          l10n.localeName.startsWith('zh') ? '左右翻页' : 'Swipe to turn pages',
          onEnablePaging!
        ),
    ];
    final groups = [
      if (article.isNotEmpty) article,
      if (narration.isNotEmpty) narration,
      if (reading.isNotEmpty) reading,
    ];
    final single = groups.length == 1 && groups.first.length == 1
        ? groups.first.first
        : null;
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
          else if (single != null)
            _ActionButton(
                icon: single.$1, label: single.$2, onPressed: single.$3)
          else if (groups.isNotEmpty)
            _ReadingTools(groups),
          _ActionButton(
            icon: CupertinoIcons.ellipsis,
            label: l10n.moreActions,
            onPressed: () => _showMore(context),
          ),
          _ActionButton(
            icon: CupertinoIcons.chevron_forward,
            label: l10n.nextArticle,
            onPressed: onNextArticle,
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
      width: MediaQuery.textScalerOf(context).scale(220).clamp(240.0, 340.0),
      items: [
        if (bookmark != null)
          ReederPopupMenuItem(
              id: 'bookmark',
              label: l10n.bookmark,
              icon: Icon(
                  tagStates[bookmark] == true
                      ? CupertinoIcons.bookmark_fill
                      : CupertinoIcons.bookmark,
                  size: 18)),
        if (onSaveOffline != null)
          ReederPopupMenuItem(
              id: 'save_offline',
              label: offlineLabel ?? l10n.saveOffline,
              icon: const Icon(CupertinoIcons.tray_arrow_down, size: 18),
              showSeparatorAfter: onArchive == null),
        if (onArchive != null)
          ReederPopupMenuItem(
              id: 'archive',
              label: ArchiveText.of(context).save,
              icon: const Icon(CupertinoIcons.archivebox, size: 18),
              showSeparatorAfter: true),
        // The stop button replaces the tools while narration is active.
        if (readingAloud && onReadingFocus != null)
          ReederPopupMenuItem(
              id: 'reading_focus',
              label: l10n.readingFocus,
              icon: const Icon(CupertinoIcons.rectangle_compress_vertical,
                  size: 18)),
        if (onAddNarrationQueue != null)
          ReederPopupMenuItem(
              id: 'add_narration_queue',
              label: l10n.addNarrationQueue,
              icon: const Icon(CupertinoIcons.text_badge_plus, size: 18)),
        if (onOpenNarrationQueue != null)
          ReederPopupMenuItem(
              id: 'narration_queue',
              label: l10n.narrationQueue,
              icon: const Icon(CupertinoIcons.music_note_list, size: 18),
              showSeparatorAfter: true),
        ReederPopupMenuItem(
            id: 'unread',
            label: l10n.markUnread,
            icon: const Icon(CupertinoIcons.envelope_badge, size: 18),
            isDisabled: !isRead),
        ReederPopupMenuItem(
            id: 'share',
            label: l10n.share,
            icon: const Icon(CupertinoIcons.share, size: 18)),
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
      case 'archive':
        onArchive?.call();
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
  const _ReadingTools(this.groups);
  final List<List<_Tool>> groups;

  @override
  State<_ReadingTools> createState() => _ReadingToolsState();
}

class _ReadingToolsState extends State<_ReadingTools> {
  final _portal = OverlayPortalController();

  void _close() {
    if (_portal.isShowing) setState(_portal.hide);
  }

  Widget _toolRow(Iterable<_Tool> tools) => Row(children: [
        for (final (icon, label, action) in tools)
          Expanded(
              child: _ActionButton(
                  icon: icon,
                  label: label,
                  accent: true,
                  onPressed: () {
                    _close();
                    action();
                  })),
      ]);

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
                  top: AppDimensions.navBarHeight,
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
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          for (final group in widget.groups) ...[
                            if (group != widget.groups.first)
                              Container(
                                  height: AppDimensions.separatorThickness,
                                  color: theme.separatorColor),
                            if (group.length == 4) ...[
                              _toolRow(group.take(2)),
                              _toolRow(group.skip(2)),
                            ] else
                              _toolRow(group),
                          ],
                        ]),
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
          padding: EdgeInsets.symmetric(
              vertical: accent ? AppDimensions.spacingXS : AppDimensions.spacingS,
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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.typography.caption.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
