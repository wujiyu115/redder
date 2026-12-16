import 'package:flutter/widgets.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_durations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/image_cache_manager.dart';
import '../../../shared/providers/settings_provider.dart';
import '../../../shared/widgets/reeder_more_button.dart';

/// A single item in the source list.
///
/// Displays a feed or navigation entry with:
/// - Leading icon (emoji, network image, or custom widget)
/// - Title text
/// - Optional unread count badge
///
/// Supports tap and long-press interactions.
class SourceItem extends ConsumerStatefulWidget {
  /// Custom icon widget (takes priority over iconUrl).
  final Widget? icon;

  /// URL of the feed icon (used if icon is null).
  final String? iconUrl;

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
    required this.title,
    this.count = 0,
    this.showCount = true,
    this.onTap,
    this.onLongPressAt,
    this.indented = false,
    this.dimWhenRead = false,
  });

  @override
  ConsumerState<SourceItem> createState() => _SourceItemState();
}

class _SourceItemState extends ConsumerState<SourceItem> {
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
          left: widget.indented
              ? AppDimensions.listItemPaddingH + AppDimensions.spacingXL
              : AppDimensions.listItemPaddingH,
          right: AppDimensions.listItemPaddingH,
          top: AppDimensions.spacingS + 2,
          bottom: AppDimensions.spacingS + 2,
        ),
        child: Row(
          children: [
            // Icon
            SizedBox(
              width: AppDimensions.feedIconSize,
              height: AppDimensions.feedIconSize,
              child: _buildIcon(theme),
            ),
            const SizedBox(width: AppDimensions.spacingM),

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
    if (showMenu == null) return row;
    return Row(children: [
      Expanded(child: row),
      ReederMoreButton(onPressed: showMenu),
    ]);
  }

  Widget _buildIcon(ReederThemeData theme) {
    // Custom icon widget
    if (widget.icon != null) {
      return Center(child: widget.icon!);
    }

    // Network image icon
    if (widget.iconUrl != null && widget.iconUrl!.isNotEmpty) {
      final cacheImages = ref.watch(cacheImagesProvider);
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppDimensions.radiusS),
        child: cacheImages
            ? CachedNetworkImage(
                imageUrl: widget.iconUrl!,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                cacheManager: ref.read(reederImageCacheManagerProvider),
                width: AppDimensions.feedIconSize,
                height: AppDimensions.feedIconSize,
                fit: BoxFit.cover,
                memCacheWidth: (AppDimensions.feedIconSize *
                        MediaQuery.devicePixelRatioOf(context))
                    .round(),
                errorWidget: (_, __, ___) => _defaultIcon(theme),
              )
            : Image.network(
                widget.iconUrl!,
                width: AppDimensions.feedIconSize,
                height: AppDimensions.feedIconSize,
                fit: BoxFit.cover,
                cacheWidth: (AppDimensions.feedIconSize *
                        MediaQuery.devicePixelRatioOf(context))
                    .round(),
                errorBuilder: (_, __, ___) => _defaultIcon(theme),
                frameBuilder: (context, child, frame, _) =>
                    frame == null ? _defaultIcon(theme) : child,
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
