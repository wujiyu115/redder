import 'package:flutter/cupertino.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

  /// The feed title.
  final String? feedTitle;

  /// The feed icon URL.
  final String? feedIconUrl;
  final VoidCallback? onOpenOriginal;
  final VoidCallback? onReadAloud;
  final VoidCallback? onBilingual;
  final bool readingAloud;

  const ArticleHeader({
    super.key,
    required this.article,
    this.markedTitle,
    this.feedTitle,
    this.feedIconUrl,
    this.onOpenOriginal,
    this.onReadAloud,
    this.onBilingual,
    this.readingAloud = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Hero image
        if (article.imageUrl != null && article.imageUrl!.isNotEmpty)
          _buildHeroImage(theme, reederImageProvider(ref, article.imageUrl!)),

        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.pagePaddingH,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: article.imageUrl != null
                    ? AppDimensions.spacing
                    : AppDimensions.spacingXL,
              ),

              // Title
              Text.rich(
                markedTitle ?? TextSpan(text: article.title),
                style: theme.typography.articleTitle.copyWith(
                  color: theme.primaryTextColor,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: AppDimensions.spacingM),

              // Feed info row
              _buildFeedInfoRow(context, theme),
              if (onOpenOriginal != null ||
                  onReadAloud != null ||
                  onBilingual != null) ...[
                const SizedBox(height: AppDimensions.spacing),
                _buildActions(context, theme),
              ],
              const SizedBox(height: AppDimensions.spacing),

              // Separator
              Container(
                height: AppDimensions.separatorThickness,
                color: theme.separatorColor,
              ),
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

  Widget _buildActions(BuildContext context, ReederThemeData theme) {
    final t = AppLocalizations.of(context)!;
    final actions = [
      if (onOpenOriginal != null)
        (CupertinoIcons.arrow_up_right_square, t.openOriginal, onOpenOriginal!),
      if (onReadAloud != null)
        (
          readingAloud ? CupertinoIcons.stop_circle : CupertinoIcons.speaker_2,
          readingAloud ? t.stopReading : t.readAloud,
          onReadAloud!
        ),
      if (onBilingual != null)
        (CupertinoIcons.globe, t.bilingual, onBilingual!),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.accentColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppDimensions.radiusM),
      ),
      child: Row(children: [
        for (final (icon, label, onPressed) in actions)
          Expanded(
            child: CupertinoButton(
              onPressed: onPressed,
              padding: const EdgeInsets.all(AppDimensions.spacingS),
              child: Flex(
                direction:
                    actions.length == 1 ? Axis.horizontal : Axis.vertical,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                spacing: AppDimensions.spacingXS,
                children: [
                  Icon(icon, color: theme.accentColor, size: 20),
                  Text(label,
                      textAlign: TextAlign.center,
                      style: theme.typography.caption.copyWith(
                          color: theme.accentColor,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
      ]),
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
