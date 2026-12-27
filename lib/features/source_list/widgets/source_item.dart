import 'package:flutter/widgets.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_durations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/list_image.dart';
import '../../../shared/widgets/reeder_more_button.dart';

/// A single item in the source list.
///
/// Displays a feed or navigation entry with:
/// - Leading icon (emoji, network image, or custom widget)
/// - Title text
/// - Optional unread count badge
///
/// Supports tap and long-press interactions.
class SourceItem extends StatefulWidget {
  /// Custom icon widget (takes priority over iconUrl).
  final Widget? icon;

  /// URL of the feed icon (used if icon is null).
  final String? iconUrl;

  /// Optional drag handle in place of the usual leading icon.
  final Widget Function(Widget icon)? dragHandle;

  /// Title text.
  final String title;

  /// Unread/item count (0 = hidden).
  final int count;

  final bool showCount;

  /// Callback when tapped.
  final VoidCallback? onTap;

  /// Callback when long-pressed, carrying the global press position so the
  /// context menu can open under the finger instead of a fixed offset.
  final ValueChanged<Offset>? onLongPressAt;

  /// Whether to indent the item (for items inside folders).
  final bool indented;

  /// Whether to dim the item (gray, normal weight) when [count] is 0.
  /// Feeds set this true so fully-read feeds recede; nav entries leave it false.
  final bool dimWhenRead;

  const SourceItem({
    super.key,
    this.icon,
    this.iconUrl,
    this.dragHandle,
    required this.title,
    this.count = 0,
    this.showCount = true,
    this.onTap,
    this.onLongPressAt,
    this.indented = false,
    this.dimWhenRead = false,
  });

  @override
  State<SourceItem> createState() => _SourceItemState();
}

class _SourceItemState extends State<SourceItem> {
  bool _isPressed = false;

  void _handleTapDown(TapDownDetails details) {
    setState(() => _isPressed = true);
  }

  void _handleTapUp(TapUpDetails details) {
    setState(() => _isPressed = false);
  }

  void _handleTapCancel() {
    setState(() => _isPressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);

    final showCount = widget.showCount && widget.count > 0;
    final dragHandle = widget.dragHandle;
    final indent = widget.indented ? AppDimensions.spacingXL : 0.0;
    final icon = SizedBox(
      width: AppDimensions.feedIconSize,
      height: AppDimensions.feedIconSize,
      child: _buildIcon(theme),
    );
    final row = Semantics(
      label: showCount ? '${widget.title}, ${widget.count}' : widget.title,
      button: true,
      enabled: true,
      onTap: widget.onTap,
      child: GestureDetector(
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      onTap: widget.onTap,
      onLongPressStart: widget.onLongPressAt == null
          ? null
          : (details) => widget.onLongPressAt!(details.globalPosition),
      behavior: HitTestBehavior.opaque,
      child: ExcludeSemantics(
        child: AnimatedContainer(
        duration: AppDurations.micro,
        color: _isPressed
            ? theme.separatorColor.withValues(alpha: 0.3)
            : theme.backgroundColor,
        padding: EdgeInsets.only(
          left: dragHandle == null
              ? AppDimensions.listItemPaddingH + indent
              : AppDimensions.spacingXS,
          right: AppDimensions.listItemPaddingH,
          top: AppDimensions.spacingS + 2,
          bottom: AppDimensions.spacingS + 2,
        ),
        child: Row(
          children: [
            if (dragHandle == null) ...[
              icon,
              const SizedBox(width: AppDimensions.spacingM),
            ],

            // Title
            Expanded(
              child: Text(
                widget.title,
                style: theme.typography.body.copyWith(
                  color: widget.count > 0
                      ? theme.primaryTextColor
                      : (widget.dimWhenRead
                          ? theme.secondaryTextColor
                          : theme.primaryTextColor),
                  fontWeight:
                      widget.count > 0 ? FontWeight.w600 : FontWeight.w400,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),

            // Count badge
            if (showCount) ...[
              const SizedBox(width: AppDimensions.spacingS),
              Text(
                '${widget.count}',
                style: theme.typography.caption.copyWith(
                  color: theme.accentColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      ),
      ),
    );
    final showMenu = widget.onLongPressAt;
    if (showMenu == null && dragHandle == null) return row;
    return Row(children: [
      if (dragHandle != null)
        Padding(padding: EdgeInsets.only(left: indent), child: dragHandle(icon)),
      Expanded(child: row),
      if (showMenu != null) ReederMoreButton(onPressed: showMenu),
    ]);
  }

  Widget _buildIcon(ReederThemeData theme) {
    // Custom icon widget
    if (widget.icon != null) {
      return Center(child: widget.icon!);
    }

    // Network image icon
    if (widget.iconUrl != null && widget.iconUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppDimensions.radiusS),
        child: ListImage(
          url: widget.iconUrl!,
          width: AppDimensions.feedIconSize,
          height: AppDimensions.feedIconSize,
          fallback: _defaultIcon(theme),
          showPlaceholderWhileCached: false,
        ),
      );
    }

    // Default icon
    return _defaultIcon(theme);
  }

  Widget _defaultIcon(ReederThemeData theme) {
    return Container(
      width: AppDimensions.feedIconSize,
      height: AppDimensions.feedIconSize,
      decoration: BoxDecoration(
        color: theme.accentColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppDimensions.radiusS),
      ),
      child: Center(
        child: Text(
          widget.title.isNotEmpty ? widget.title[0].toUpperCase() : '?',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: theme.accentColor,
          ),
        ),
      ),
    );
  }
}
