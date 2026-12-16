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
  });

  final String url;
  final double width;
  final double height;
  final Widget? fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = reederImageProvider(ref, url);
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
    return Image(
      image: ResizeImage(provider, width: pixels),
      width: width,
      height: height,
      fit: BoxFit.cover,
      // The bitmap is already decoded at display width. Skip mipmaps while scrolling.
      filterQuality: FilterQuality.low,
      frameBuilder: fallback == null
          ? null
          : (_, child, frame, __) => frame == null ? fallback! : child,
      errorBuilder: (_, __, ___) =>
          fallback ?? SizedBox(width: width, height: height),
    );
  }
}
