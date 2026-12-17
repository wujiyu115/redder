import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/storage_cleanup.dart';

void main() {
  test(
      'quota uses last access, evicts via the index and skips a fresh unindexed write',
      () async {
    final dir = await Directory.systemTemp.createTemp('image-quota-');
    addTearDown(() => dir.delete(recursive: true));
    final now = DateTime.now();
    final lastWeek = now.subtract(const Duration(days: 7));
    final hot = await File('${dir.path}/hot').writeAsString('hot');
    await hot.setLastModified(lastWeek);
    await File('${dir.path}/cold').writeAsString('cold');
    await File('${dir.path}/new').writeAsString('new');
    final removed = <String>[];
    await trimImageFiles(
        dir,
        5,
        () async => [
              CacheObject('hot',
                  relativePath: 'hot', validTill: now, touched: now),
              CacheObject('cold',
                  relativePath: 'cold', validTill: now, touched: lastWeek),
            ], (key) async {
      removed.add(key);
      if (key == 'hot') await File('${dir.path}/$key').delete();
    });
    expect(removed, ['cold', 'hot']);
    expect(await File('${dir.path}/cold').exists(), isFalse);
    expect(await File('${dir.path}/new').exists(), isTrue);
    await trimImageFiles(dir, 4, () async => fail('unnecessary index query'),
        (_) async => fail('below cap'));
  });
  test(
      'cleanup counts only old Reeder exports and ignores other temporary files',
      () async {
    final root = await Directory.systemTemp.createTemp('cleanup-test-');
    addTearDown(() => root.delete(recursive: true));
    final old = await root.createTemp('excerpts-');
    final markdown = await File('${old.path}/Reeder.md').writeAsString('old');
    await markdown
        .setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    final opml = await File('${root.path}/reeder_subscriptions.opml')
        .writeAsString('opml');
    final other = await File('${old.path}/private').writeAsString('keep');
    expect(await exportFiles(directory: root), 3);
    expect(await exportFiles(directory: root, remove: true), 3);
    expect(await markdown.exists(), isFalse);
    expect(await opml.exists(), isTrue);
    expect(await exportFiles(directory: root, remove: true, all: true), 4);
    expect(await other.exists(), isTrue);
  });
}
