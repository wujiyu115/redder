import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/database/app_database.dart';
import 'image_cache_manager.dart';

/// Run after the delete commits. A failed VACUUM does not undo the cleanup.
Future<void> compactAfterCleanup() async {
  final db = AppDatabase.instance;
  final pages = await db.customSelect('PRAGMA freelist_count').getSingle();
  if (pages.read<int>('freelist_count') > 0) {
    await db.customStatement('VACUUM');
  }
}

final resettingDataProvider = StateProvider<bool>((_) => false);
final clearExportsProvider =
    Provider<Future<void> Function(bool)>((_) => (all) async {
          await exportFiles(remove: true, all: all);
        });

/// Only exports created by Reeder. An open share sheet may still need recent files.
Future<int> exportFiles(
    {bool remove = false, bool all = false, Directory? directory}) async {
  late final Directory root;
  try {
    root = directory ?? await getTemporaryDirectory();
  } on MissingPluginException {
    return 0;
  }
  if (!await root.exists()) return 0;
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  var bytes = 0;
  await for (final entry in root.list(followLinks: false)) {
    final name = p.basename(entry.path);
    final File file;
    if (entry is File && name == 'reeder_subscriptions.opml') {
      file = entry;
    } else if (entry is Directory && name.startsWith('excerpts-')) {
      file = File(p.join(entry.path, 'Reeder.md'));
      if (await FileSystemEntity.isLink(file.path)) continue;
    } else {
      continue;
    }
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        (!all && stat.modified.isAfter(cutoff))) {
      continue;
    }
    bytes += stat.size;
    if (remove) {
      await file.delete();
      if (entry is Directory && await entry.list().isEmpty) {
        await entry.delete();
      }
    }
  }
  return bytes;
}

Future<void> clearImages(ReederImageCacheManager manager) async {
  await manager.emptyCache();
  PaintingBinding.instance.imageCache.clear();
}
