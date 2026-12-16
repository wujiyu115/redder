import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/image_cache_manager.dart';
import '../providers/settings_provider.dart';

ImageProvider reederImageProvider(WidgetRef ref, String url) {
  if (!ref.watch(cacheImagesProvider)) return NetworkImage(url);
  return _CachedImage(url,
      cacheManager: ref.watch(reederImageCacheManagerProvider));
}

class _CachedImage extends CachedNetworkImageProvider {
  const _CachedImage(super.url, {required super.cacheManager});

  @override
  ImageStreamCompleter loadImage(
      CachedNetworkImageProvider key, ImageDecoderCallback decode) {
    return MultiImageStreamCompleter(codec: _codecs(decode), scale: scale);
  }

  Stream<ui.Codec> _codecs(ImageDecoderCallback decode) async* {
    // Keep stale-then-fresh updates, but let the engine read each file directly.
    await for (final result in cacheManager!.getFileStream(url)) {
      if (result is FileInfo) {
        yield await decode(
            await ui.ImmutableBuffer.fromFilePath(result.file.path));
      }
    }
  }
}
