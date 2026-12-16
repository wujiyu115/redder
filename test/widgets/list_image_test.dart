import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/features/article_detail/widgets/article_header.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/list_image.dart';

void main() {
  for (final cached in [true, false]) {
    testWidgets(
        'thumbnail and article header share the image source (cache $cached)',
        (tester) async {
      const url = 'https://test/article.jpg';
      final now = DateTime(2026, 1);
      final item = FeedItem(
          id: 1,
          feedId: 1,
          title: 'Test',
          url: 'https://test/article',
          imageUrl: url,
          contentType: ContentType.article,
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
          isRead: false,
          isStarred: false);
      await tester.pumpWidget(ProviderScope(
        overrides: [cacheImagesProvider.overrideWithValue(cached)],
        child: ReederTheme(
            data: lightTheme,
            child: WidgetsApp(
              color: const Color(0xff000000),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, __) => ListView(children: [
                const ListImage(url: url, width: 80, height: 80),
                ArticleHeader(article: item),
              ]),
            )),
      ));
      final images = tester
          .widgetList<Image>(find.byType(Image))
          .map((im) => im.image as ResizeImage)
          .toList();
      expect(images, hasLength(2));
      expect(images.last.width, greaterThan(images.first.width!));
      expect(images.last.imageProvider, images.first.imageProvider);
      if (cached) {
        expect(
            (images.last.imageProvider as CachedNetworkImageProvider)
                .cacheManager,
            same(ReederImageCacheManager.instance));
      } else {
        expect(images.last.imageProvider, isA<NetworkImage>());
      }
    });

    testWidgets('list images keep their size and respect disk cache ($cached)',
        (tester) async {
      const fallback = Text('F');
      await tester.pumpWidget(ProviderScope(
        overrides: [cacheImagesProvider.overrideWithValue(cached)],
        child: const MediaQuery(
          data: MediaQueryData(devicePixelRatio: 2),
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(children: [
                ListImage(
                    url: 'https://test/icon.jpg',
                    width: 20,
                    height: 20,
                    fallback: fallback),
                ListImage(
                    url: 'https://test/home-icon.jpg',
                    width: 20,
                    height: 20,
                    fallback: fallback,
                    showPlaceholderWhileCached: false),
                ListImage(url: 'https://test/photo.jpg', width: 80, height: 80),
              ])),
        ),
      ));
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(3));
      for (final image in images) {
        final resize = image.image as ResizeImage;
        expect(resize.width, image.width! * 2);
        expect(image.loadingBuilder, isNull);
        expect(image.filterQuality, FilterQuality.low);
        if (cached) {
          expect(
              (resize.imageProvider as CachedNetworkImageProvider).cacheManager,
              same(ReederImageCacheManager.instance));
        } else {
          expect(resize.imageProvider, isA<NetworkImage>());
        }
      }
      final context = tester.element(find.byType(Image).first);
      const decoded = SizedBox();
      expect(images.first.frameBuilder!(context, decoded, null, false),
          same(fallback));
      expect(images.first.frameBuilder!(context, decoded, 0, false),
          same(decoded));
      expect(images.first.errorBuilder!(context, Exception(), null),
          same(fallback));
      final homeIcon = images[1];
      if (cached) {
        expect(homeIcon.frameBuilder, isNull);
      } else {
        expect(homeIcon.frameBuilder!(context, decoded, null, false),
            same(fallback));
      }
      expect(
          homeIcon.errorBuilder!(context, Exception(), null), same(fallback));
      final failed =
          images.last.errorBuilder!(context, Exception(), null) as SizedBox;
      expect((failed.width, failed.height), (80, 80));
      expect(tester.takeException(), isNull);
    });
  }
}
