import 'package:flutter/cupertino.dart';
import 'package:flutter/semantics.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../reading_layout.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/database/app_database.dart';
import '../../../core/extensions/datetime_ext.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/feed_icon.dart';
import '../../../shared/widgets/reeder_image_provider.dart';

/// Article header widget displayed at the top of the detail page.
///
/// Shows:
/// - Hero image (if available, full-width)
/// - Article title
/// - Feed icon + feed name + publish date + reading time
class ArticleHeader extends ConsumerWidget {
  /// The article data.
  final FeedItem article;
  final TextSpan? markedTitle;
  final ReadingLayout? layout;

  /// The feed title.
  final String? feedTitle;

  /// The feed icon URL.
  final String? feedIconUrl;

  const ArticleHeader({
    super.key,
    required this.article,
    this.markedTitle,
    this.layout,
    this.feedTitle,
    this.feedIconUrl,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Hero image
        if (layout == null && article.imageUrl != null && article.imageUrl!.isNotEmpty)
          _buildHeroImage(theme, reederImageProvider(ref, article.imageUrl!)),

        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout?.margin ?? AppDimensions.pagePaddingH,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppDimensions.spacing),

              // Title
              Semantics(
                  container: true,
                  header: true,
                  sortKey: const OrdinalSortKey(0),
                  child: Text.rich(
                    markedTitle ?? TextSpan(text: article.title),
                    style: theme.typography.articleTitle.copyWith(
                      color: theme.primaryTextColor,
                      height: 1.3,
                      fontSize: layout?.titleSize,
                      fontFamily: layout?.textStyle.fontFamily,
                    ),
                  )),
              const SizedBox(height: AppDimensions.spacingM),

              // Feed info row
              _buildFeedInfoRow(context, theme),
              const SizedBox(height: AppDimensions.spacing),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeroImage(ReederThemeData theme, ImageProvider provider) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final decodeWidth =
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(1, 1200);
        return Image(
          image: ResizeImage(provider, width: decodeWidth),
          fit: BoxFit.cover,
          frameBuilder: (context, child, frame, _) => AspectRatio(
            aspectRatio: AppDimensions.imageAspectRatio,
            child: frame == null
                ? ColoredBox(color: theme.secondaryBackgroundColor)
                : child,
          ),
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        );
      },
    );
  }

  Widget _buildFeedInfoRow(BuildContext context, ReederThemeData theme) {
    final l10n = AppLocalizations.of(context)!;
    final style =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    final source = feedTitle;
    final author = article.author;
    final minutes = article.readingTimeMinutes;
    return Wrap(
      spacing: AppDimensions.spacingM,
      runSpacing: AppDimensions.spacingXS,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (source != null)
          Text.rich(
              TextSpan(children: [
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding:
                          const EdgeInsets.only(right: AppDimensions.spacingXS),
                      child: FeedIcon(
                          iconUrl: feedIconUrl,
                          title: source,
                          size: 18,
                          borderRadius: 4),
                    )),
                TextSpan(text: source),
              ]),
              style: style),
        Text(article.publishedAt.timeAgo, style: style),
        if (author != null && author.isNotEmpty) Text(author, style: style),
        if (minutes != null && minutes > 0)
          Text(l10n.readingMinutes(minutes), style: style),
      ],
    );
  }
}
