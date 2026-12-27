import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_durations.dart';
import '../../../core/database/app_database.dart';
import 'article_time_label.dart';
import '../../../core/extensions/string_ext.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/feed_item.dart';
import '../../../shared/widgets/list_image.dart';
import '../../../shared/providers/avatar_style_preference.dart';
import '../../../shared/providers/settings_provider.dart';
import '../article_list_strings.dart';
import 'article_image_badge.dart';

/// Standard article list item widget.
///
/// Displays:
/// - Feed icon + feed name + relative time (top row)
/// - Article title (bold)
/// - Summary text (2-3 lines)
/// - Thumbnail image (right side, if available)
/// - Read state (dimmed if read)
///
/// Includes a staggered appear animation: fade-in + slight upward
/// slide over 200ms with easeOut curve.
class ArticleListItem extends ConsumerStatefulWidget {
  /// The feed item data.
  final FeedItem item;

  /// The feed title (resolved from feed ID).
  final String? feedTitle;

  /// The feed icon URL.
  final String? feedIconUrl;

  /// Whether the article's author or feed is marked to stand out.
  final bool highlighted;

  /// Callback when tapped.
  final VoidCallback? onTap;

  /// Callback when long-pressed, carrying the global press position so the
  /// action menu opens under the finger.
  final ValueChanged<Offset>? onLongPressAt;

  /// Index in the list, used for staggered animation delay.
  final int index;

  /// Whether to play the entrance animation. Set false when the item has
  /// already animated once, so scroll-recycling doesn't replay it.
  final bool animate;
  final double? readAlpha;

  const ArticleListItem({
    super.key,
    required this.item,
    this.feedTitle,
    this.feedIconUrl,
    this.onTap,
    this.onLongPressAt,
    this.index = 0,
    this.readAlpha,
    this.highlighted = false,
    this.animate = true,
  });

  @override
  ConsumerState<ArticleListItem> createState() => _ArticleListItemState();
}

class _ArticleListItemState extends ConsumerState<ArticleListItem>
    with SingleTickerProviderStateMixin {
  bool _isPressed = false;

  /// Whether the item has multiple images, computed once per state instead of
  /// re-decoding its image list on every build.
  bool _hasMultipleImages = false;

  /// Plain-text summary, cached for the lifetime of this widget instance.
  ///
  /// [StringExt.plainText] runs four regexes plus a whitespace squeeze; doing
  /// that inside `build()` for every row on every frame (and again for the
  /// Semantics label) showed up as build spikes when a fast fling threw a
  /// dozen fresh rows at the list in a single frame.
  String _summary = '';

  /// Entrance animation. Only created when this item actually animates —
  /// recycled items (the vast majority while scrolling) skip the ticker.
  AnimationController? _appearController;
  Animation<double>? _fadeAnimation;
  Animation<Offset>? _slideAnimation;

  @override
  void initState() {
    super.initState();
    _summary = widget.item.summary?.plainText ?? '';
    _hasMultipleImages = articleHasMultipleImages(widget.item);
    if (!widget.animate) return;

    final controller = AnimationController(
      duration: AppDurations.listItemAppear,
      vsync: this,
    );
    _appearController = controller;
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: controller, curve: Curves.easeOut),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0.0, 0.08),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: controller, curve: Curves.easeOut),
    );

    // Stagger the animation based on index (max 10 items staggered)
    final delay = Duration(
      milliseconds: (widget.index.clamp(0, 10)) * 30,
    );
    Future.delayed(delay, () {
      if (mounted) controller.forward();
    });
  }

  @override
  void didUpdateWidget(covariant ArticleListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.summary != widget.item.summary) {
      _summary = widget.item.summary?.plainText ?? '';
    }
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.imageUrls != widget.item.imageUrls ||
        oldWidget.item.content != widget.item.content) {
      _hasMultipleImages = articleHasMultipleImages(widget.item);
    }
  }

  @override
  void dispose() {
    _appearController?.dispose();
    super.dispose();
  }

  /// Alpha multiplier applied to read articles.
  double get _readAlpha => widget.readAlpha ?? (widget.item.isRead ? 0.6 : 1.0);

  /// Fades [color] by the read-article alpha.
  ///
  /// The item used to be wrapped in `Opacity(0.6)`, which pushes an opacity
  /// layer for every read article — i.e. for most rows of a long list, on
  /// every frame while scrolling. Fading the colors instead produces the same
  /// pixels (the item background matches the list background) without a layer.
  Color _fade(Color color) =>
      _readAlpha == 1.0 ? color : color.withValues(alpha: color.a * _readAlpha);

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final showThumbnails = ref.watch(showThumbnailsProvider);
    final readAlpha = _readAlpha;
    // Feed summaries arrive as HTML; render them as plain text so markup such
    // as `<p>` / `<a href="…">查看全文</a>` / `&nbsp;` never leaks into the row.
    final summary = _summary;
    final timeLabel = articleTimeLabel(context, widget.item);
    final highlightLabel = widget.highlighted
        ? '${ArticleListStrings.of(context).highlighted}, '
        : '';

    final row = GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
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
          foregroundDecoration: widget.highlighted
              ? BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(color: _fade(theme.accentColor), width: 3),
                  ),
                )
              : null,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimensions.listItemPaddingH,
                  vertical: AppDimensions.listItemPaddingV,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Content column
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Feed info row
                          _buildFeedInfoRow(theme, timeLabel),
                          const SizedBox(height: AppDimensions.spacingXS),

                          // Title
                          Text(
                            widget.item.title,
                            style: theme.typography.listTitle.copyWith(
                              color: _fade(theme.primaryTextColor),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),

                          // Summary
                          if (summary.isNotEmpty) ...[
                            const SizedBox(height: AppDimensions.spacingXS),
                            Text(
                              summary,
                              style: theme.typography.summary.copyWith(
                                color: _fade(theme.secondaryTextColor),
                              ),
                              maxLines: AppDimensions.summaryMaxLines,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Thumbnail
                    if (showThumbnails && widget.item.imageUrl != null) ...[
                      const SizedBox(width: AppDimensions.spacingM),
                      // Only the thumbnail is dimmed (not the text) for read
                      // items, so the opacity layer stays small.
                      Opacity(
                        opacity: readAlpha,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppDimensions.radiusM,
                          ),
                          child: ListImage(
                            url: widget.item.imageUrl!,
                            width: AppDimensions.thumbnailWidth,
                            height: AppDimensions.thumbnailHeight,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Separator
              Padding(
                padding: const EdgeInsets.only(
                  left: AppDimensions.listItemPaddingH,
                ),
                child: Container(
                  height: AppDimensions.separatorThickness,
                  color: _fade(theme.separatorColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final fade = _fadeAnimation;
    return Semantics(
      label: '$highlightLabel${widget.feedTitle ?? ""}, ${widget.item.title}, $summary, $timeLabel',
      button: true,
      enabled: true,
      onTap: widget.onTap,
      child: fade == null
          ? row
          : FadeTransition(
              opacity: fade,
              child: SlideTransition(position: _slideAnimation!, child: row),
            ),
    );
  }

  Widget _buildFeedInfoRow(ReederThemeData theme, String timeLabel) {
    final showAvatars = ref.watch(showAvatarsProvider);
    final avatarStyle = ref.watch(avatarStyleProvider);
    final avatarRadius = switch (avatarStyle) {
      AvatarStyle.rounded => const BorderRadius.all(Radius.circular(3)),
      AvatarStyle.circle =>
        const BorderRadius.all(Radius.circular(AppDimensions.radiusFull)),
      AvatarStyle.square => BorderRadius.zero,
    };
    return Row(
      children: [
        // Feed icon
        if (showAvatars &&
            widget.feedIconUrl != null &&
            widget.feedIconUrl!.isNotEmpty) ...[
          ClipRRect(
            borderRadius: avatarRadius,
            child: ListImage(url: widget.feedIconUrl!, width: 14, height: 14),
          ),
          const SizedBox(width: AppDimensions.spacingXS),
        ],

        // Feed name
        if (widget.feedTitle != null)
          Flexible(
            child: Text(
              widget.feedTitle!,
              style: theme.typography.caption.copyWith(
                color: widget.highlighted
                    ? _fade(theme.accentColor)
                    : _fade(theme.secondaryTextColor),
                fontWeight: widget.highlighted ? FontWeight.w600 : null,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),

        // Separator dot
        if (widget.feedTitle != null)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.spacingXS,
            ),
            child: Text(
              '·',
              style: TextStyle(
                fontSize: 12,
                color: _fade(theme.tertiaryTextColor),
              ),
            ),
          ),

        Flexible(
          flex: 3,
          child: Text(timeLabel, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: theme.typography.caption.copyWith(color: _fade(theme.tertiaryTextColor)),
          ),
        ),

        // Content type indicator
        if (widget.item.contentType == ContentType.audio) ...[
          const SizedBox(width: AppDimensions.spacingXS),
          const Text('🎙', style: TextStyle(fontSize: 10)),
        ] else if (widget.item.contentType == ContentType.video) ...[
          const SizedBox(width: AppDimensions.spacingXS),
          const Text('🎬', style: TextStyle(fontSize: 10)),
        ],
        if (_hasMultipleImages) ...[
          const SizedBox(width: AppDimensions.spacingXS),
          const MultiImageBadge(),
        ],
      ],
    );
  }
}
