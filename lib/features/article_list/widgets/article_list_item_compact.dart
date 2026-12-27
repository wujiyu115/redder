import 'package:flutter/widgets.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_durations.dart';
import '../../../core/database/app_database.dart';
import 'article_time_label.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/feed_item.dart';
import '../article_list_strings.dart';
import 'article_image_badge.dart';

/// Compact article list item widget (no thumbnail mode).
///
/// Displays a minimal view with:
/// - Feed name + relative time
/// - Article title (single line)
///
/// Used when compact mode is enabled in settings.
class ArticleListItemCompact extends StatefulWidget {
  /// The feed item data.
  final FeedItem item;

  /// The feed title (resolved from feed ID).
  final String? feedTitle;

  /// Whether the article's author or feed is marked to stand out.
  final bool highlighted;

  /// Callback when tapped.
  final VoidCallback? onTap;

  /// Callback when long-pressed, carrying the global press position so the
  /// action menu opens under the finger.
  final ValueChanged<Offset>? onLongPressAt;

  final double? readAlpha;

  const ArticleListItemCompact({
    this.readAlpha,
    super.key,
    required this.item,
    this.feedTitle,
    this.highlighted = false,
    this.onTap,
    this.onLongPressAt,
  });

  @override
  State<ArticleListItemCompact> createState() =>
      _ArticleListItemCompactState();
}

class _ArticleListItemCompactState extends State<ArticleListItemCompact> {
  bool _isPressed = false;

  /// Computed once per state so scrolling does not re-decode image lists.
  bool _hasMultipleImages = false;

  @override
  void initState() {
    super.initState();
    _hasMultipleImages = articleHasMultipleImages(widget.item);
  }

  @override
  void didUpdateWidget(covariant ArticleListItemCompact oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.imageUrls != widget.item.imageUrls ||
        oldWidget.item.content != widget.item.content) {
      _hasMultipleImages = articleHasMultipleImages(widget.item);
    }
  }

  /// Alpha multiplier applied to read articles.
  double get _readAlpha => widget.readAlpha ?? (widget.item.isRead ? 0.6 : 1.0);

  /// Fades [color] by the read-article alpha.
  ///
  /// Fading the colors keeps the item free of the `Opacity` layer that used to
  /// wrap every read row (most rows of a long list).
  Color _fade(Color color) =>
      _readAlpha == 1.0 ? color : color.withValues(alpha: color.a * _readAlpha);

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final isRead = widget.item.isRead;
    final timeLabel = articleTimeLabel(context, widget.item);
    final highlightLabel = widget.highlighted
        ? '${ArticleListStrings.of(context).highlighted}, '
        : '';

    return Semantics(
      label: '$highlightLabel${widget.feedTitle ?? ""}, ${widget.item.title}, $timeLabel',
      button: true,
      enabled: true,
      onTap: widget.onTap,
      child: GestureDetector(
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
                  vertical: AppDimensions.spacingS,
                ),
                child: Row(
                  children: [
                    // Keep the title aligned as the unread dot disappears.
                    Visibility(
                      visible: !isRead,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.only(
                          right: AppDimensions.spacingS,
                        ),
                        decoration: BoxDecoration(
                          color: theme.accentColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),

                    // Content
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Title
                          Text(
                            widget.item.title,
                            style: theme.typography.body.copyWith(
                              color: _fade(theme.primaryTextColor),
                              fontWeight:
                                  isRead ? FontWeight.w400 : FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),

                          // Feed name + time
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (widget.feedTitle != null) ...[
                                Flexible(
                                  child: Text(
                                    widget.feedTitle!,
                                    style: theme.typography.caption.copyWith(
                                      color: widget.highlighted
                                          ? _fade(theme.accentColor)
                                          : _fade(theme.secondaryTextColor),
                                      fontWeight: widget.highlighted
                                          ? FontWeight.w600
                                          : null,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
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
                              ],
                              Flexible(
                                flex: 3,
                                child: Text(timeLabel, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: theme.typography.caption.copyWith(color: _fade(theme.tertiaryTextColor)),
                                ),
                              ),

                              // Content type indicator
                              if (widget.item.contentType ==
                                  ContentType.audio) ...[
                                const SizedBox(
                                    width: AppDimensions.spacingXS),
                                const Text('🎙',
                                    style: TextStyle(fontSize: 10)),
                              ] else if (widget.item.contentType ==
                                  ContentType.video) ...[
                                const SizedBox(
                                    width: AppDimensions.spacingXS),
                                const Text('🎬',
                                    style: TextStyle(fontSize: 10)),
                              ],
                              if (_hasMultipleImages) ...[
                                const SizedBox(
                                    width: AppDimensions.spacingXS),
                                const MultiImageBadge(),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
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
      ),
    );
  }
}
