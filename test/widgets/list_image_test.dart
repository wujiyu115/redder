import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/list_image.dart';

void main() {
  for (final cached in [true, false]) {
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
                ListImage(url: 'https://test/photo.jpg', width: 80, height: 80),
              ])),
        ),
      ));
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(2));
      for (final image in images) {
        final resize = image.image as ResizeImage;
        expect(resize.width, image.width! * 2);
        expect(image.loadingBuilder, isNull);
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
      final failed =
          images.last.errorBuilder!(context, Exception(), null) as SizedBox;
      expect((failed.width, failed.height), (80, 80));
      expect(tester.takeException(), isNull);
    });
  }
}
