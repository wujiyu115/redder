import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/storage_cleanup.dart';

void main() {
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
