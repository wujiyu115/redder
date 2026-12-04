import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_durations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/reeder_button.dart';
import '../../../shared/widgets/reeder_more_button.dart';

/// A folder with separate targets for opening its timeline and showing feeds.
class SourceSection extends StatelessWidget {
  const SourceSection({
    super.key,
    required this.title,
    required this.isExpanded,
    required this.unreadCount,
    required this.onTap,
    required this.onToggleExpanded,
    this.iconName,
    this.showIcon = true,
    this.onLongPressAt,
    this.children = const [],
  });

  final String title;
  final String? iconName;
  final bool isExpanded;
  final int unreadCount;
  final bool showIcon;
  final VoidCallback onTap;
  final VoidCallback onToggleExpanded;
  final ValueChanged<Offset>? onLongPressAt;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final onLongPress = onLongPressAt;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppDimensions.spacingS,
            right: AppDimensions.spacingS,
          ),
          child: Row(
            children: [
              ReederButton.icon(
                label: isExpanded ? l10n.collapseFolder : l10n.expandFolder,
                icon: AnimatedRotation(
                  turns: isExpanded ? 0.25 : 0,
                  duration: AppDurations.standard,
                  child: Icon(CupertinoIcons.chevron_right,
                      size: 14, color: theme.secondaryTextColor),
                ),
                onPressed: onToggleExpanded,
              ),
              Expanded(
                child: Semantics(
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTap,
                    onLongPressStart: onLongPress == null
                        ? null
                        : (details) => onLongPress(details.globalPosition),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        children: [
                          if (showIcon && iconName != null) ...[
                            Icon(CupertinoIcons.folder,
                                size: 18, color: theme.iconColor),
                            const SizedBox(width: AppDimensions.spacingS),
                          ],
                          Expanded(
                            child: Text(
                              title,
                              style: theme.typography.body.copyWith(
                                color: unreadCount > 0
                                    ? theme.primaryTextColor
                                    : theme.secondaryTextColor,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (unreadCount > 0)
                            Text('$unreadCount',
                                style: theme.typography.caption
                                    .copyWith(color: theme.accentColor)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (onLongPress != null) ReederMoreButton(onPressed: onLongPress),
            ],
          ),
        ),
        AnimatedSize(
          duration: AppDurations.standard,
          alignment: Alignment.topCenter,
          child:
              isExpanded ? Column(children: children) : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
