import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';

class ArticleActionBar extends StatelessWidget {
  const ArticleActionBar({
    super.key,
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
        ],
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
    }
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final color = onPressed == null
        ? theme.tertiaryTextColor
        : selected == true
            ? theme.accentColor
            : theme.iconColor;
    return Expanded(
      child: Semantics(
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
                Text(label,
                    textAlign: TextAlign.center,
                    style: theme.typography.caption.copyWith(color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
