import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _kCacheKey = 'reederImageCache';

/// The cache index tracks reads, whereas file modification dates track writes.
Future<void> trimImageFiles(
    Directory dir,
    int maxBytes,
    Future<List<CacheObject>> Function() index,
    Future<void> Function(String) remove) async {
  final files = <(File, FileStat)>[];
  var total = 0;
  await for (final file in dir.list(followLinks: false)) {
    if (file is! File) continue;
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    files.add((file, stat));
    total += stat.size;
  }
  if (total <= maxBytes) return;
  final objects = {for (final item in await index()) item.relativePath: item};
  final candidates = [
    for (final (file, stat) in files)
      (file, stat, objects[p.basename(file.path)])
  ];
  candidates.sort((a, b) => (a.$3?.touched ?? a.$2.modified)
      .compareTo(b.$3?.touched ?? b.$2.modified));
  for (final (file, stat, item) in candidates) {
    if (total <= maxBytes) break;
    try {
      if (item == null) {
        // Avoid deleting a file still being downloaded before its index write.
        if (DateTime.now().difference(stat.modified) <
            const Duration(minutes: 5)) {
          continue;
        }
        await file.delete();
      } else {
        await remove(item.key);
        // Some cache manager versions remove the index but leave the file.
        if (await file.exists()) await file.delete();
      }
      total -= stat.size;
    } on FileSystemException {
      // Concurrent cache expiry can remove this file first.
      continue;
    }
  }
}

class ReederImageCacheManager extends CacheManager {
  ReederImageCacheManager._()
      : super(Config(_kCacheKey,
            stalePeriod: const Duration(days: 30), maxNrOfCacheObjects: 1000));

  static final ReederImageCacheManager instance = ReederImageCacheManager._();
  int _limit = 0;
  Timer? _check;

  @override
  Stream<FileResponse> getFileStream(String url,
      {String? key, Map<String, String>? headers, bool withProgress = false}) {
    return super
        .getFileStream(url,
            key: key, headers: headers, withProgress: withProgress)
        .map((event) {
      if (event is FileInfo &&
          event.source == FileSource.Online &&
          _limit > 0) {
        _check ??= Timer(const Duration(seconds: 15), () {
          _check = null;
          unawaited(enforceSizeCap(_limit));
        });
      }
      return event;
    });
  }

  Future<void> enforceSizeCap(int maxBytes) async {
    _limit = maxBytes;
    if (maxBytes <= 0) return;
    try {
      final dir = await _cacheDirectory();
      if (await dir.exists()) {
        await trimImageFiles(
            dir, maxBytes, config.repo.getAllObjects, removeFile);
      }
    } catch (e, st) {
      developer.log('Image cache cleanup failed',
          name: 'Reeder.ImageCache', error: e, stackTrace: st);
    }
  }

  @override
  Future<void> emptyCache() async {
    _check?.cancel();
    _check = null;
    await super.emptyCache();
    // The index can miss files left by interrupted writes.
    final dir = await _cacheDirectory();
    if (!await dir.exists()) return;
    await for (final file in dir.list(followLinks: false)) {
      if (file is File && await file.exists()) await file.delete();
    }
  }

  static Future<int> sizeBytes() async {
    final dir = await _cacheDirectory();
    if (!await dir.exists()) return 0;
    var bytes = 0;
    await for (final file in dir.list(followLinks: false)) {
      if (file is File) bytes += (await file.stat()).size;
    }
    return bytes;
  }

  static Future<Directory> _cacheDirectory() async {
    final base = await getTemporaryDirectory();
    return Directory(p.join(base.path, _kCacheKey));
  }
}

final reederImageCacheManagerProvider = Provider<ReederImageCacheManager>(
  (_) => ReederImageCacheManager.instance,
);
