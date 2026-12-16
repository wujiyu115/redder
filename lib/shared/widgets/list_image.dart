import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/image_cache_manager.dart';
import '../providers/settings_provider.dart';

/// Fixed-size list images need only the decoded frame, not download progress.
class ListImage extends ConsumerWidget {
  const ListImage({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.fallback,
  });

  final String url;
  final double width;
  final double height;
  final Widget? fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ImageProvider provider;
    if (ref.watch(cacheImagesProvider)) {
      provider = CachedNetworkImageProvider(url,
          cacheManager: ref.read(reederImageCacheManagerProvider));
    } else {
      provider = NetworkImage(url);
    }
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
    return Image(
      image: ResizeImage(provider, width: pixels),
      width: width,
      height: height,
      fit: BoxFit.cover,
      frameBuilder: fallback == null
          ? null
          : (_, child, frame, __) => frame == null ? fallback! : child,
      errorBuilder: (_, __, ___) =>
          fallback ?? SizedBox(width: width, height: height),
    );
  }
}
