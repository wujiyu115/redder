import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'reeder_image_provider.dart';

/// Fixed-size list images need only the decoded frame, not download progress.
class ListImage extends ConsumerWidget {
  const ListImage({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.fallback,
    this.showPlaceholderWhileCached = true,
  });

  final String url;
  final double width;
  final double height;
  final Widget? fallback;
  final bool showPlaceholderWhileCached;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = reederImageProvider(ref, url);
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
    final placeholder = showPlaceholderWhileCached || provider is NetworkImage
        ? fallback
        : null;
    return Image(
      image: ResizeImage(provider, width: pixels),
      width: width,
      height: height,
      fit: BoxFit.cover,
      // The bitmap is already decoded at display width. Skip mipmaps while scrolling.
      filterQuality: FilterQuality.low,
      frameBuilder: placeholder == null
          ? null
          : (_, child, frame, __) => frame == null ? placeholder : child,
      errorBuilder: (_, __, ___) =>
          fallback ?? SizedBox(width: width, height: height),
    );
  }
}
