import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Synthesized audio is disposable. Keys never include plaintext article data.
class SpeechCache {
  SpeechCache(this.scope, this.article) : _version = _versions[scope] ?? 0;
  final int scope, article, _version;
  static final _versions = <int, int>{};
  static const maxBytes = 64 * 1024 * 1024;
  int _writes = 0;
  late final _dir = _directory(scope);

  static Future<Directory?> _root() async {
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      // Storage may be unavailable, but playback can still use the network.
      return null;
    }
  }

  static Future<Directory?> _directory(int scope) async {
    final root = await _root();
    return root == null ? null : Directory('${root.path}/reeder-speech-$scope');
  }

  Future<File?> file(String voice, String text) async {
    final dir = await _dir;
    if (dir == null || _version != (_versions[scope] ?? 0)) return null;
    final key = sha256.convert(utf8.encode('$article\n$voice\n$text'));
    return File('${dir.path}/$key.mp3');
  }

  Future<void> write(File file, Uint8List data) async {
    if (_version != (_versions[scope] ?? 0)) return;
    final temp =
        File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.part');
    try {
      await file.parent.create(recursive: true);
      await temp.writeAsBytes(data);
      if (_version != (_versions[scope] ?? 0)) {
        await temp.delete();
        return;
      }
      await temp.rename(file.path);
      if (++_writes % 32 == 0) await trim();
    } on FileSystemException {
      // A full disk or concurrent cleanup must not interrupt speech.
    }
  }

  Future<void> trim({int limit = maxBytes}) async {
    if (_writes == 0) return;
    _writes = 0;
    try {
      final dir = await _dir;
      if (dir == null || !await dir.exists()) return;
      final files = <(File, FileStat)>[];
      var size = 0;
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File) continue;
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        size += stat.size;
        files.add((file, stat));
      }
      if (size <= limit) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (file, stat) in files) {
        if (size <= limit) break;
        if (file.path.endsWith('.part') &&
            DateTime.now().difference(stat.modified).inMinutes < 5) {
          continue;
        }
        await file.delete();
        size -= stat.size;
      }
    } on FileSystemException {
      // The OS may evict temporary files at any time.
    }
  }

  static Future<int> size(int scope) async {
    final dir = await _directory(scope);
    if (dir == null || !await dir.exists()) return 0;
    var total = 0;
    await for (final file in dir.list(followLinks: false)) {
      if (file is File) total += (await file.stat()).size;
    }
    return total;
  }

  static Future<void> clearAll() async {
    final root = await _root();
    if (root == null) return;
    final name = RegExp(r'^reeder-speech-(\d+)$');
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory) continue;
      final match =
          name.firstMatch(dir.path.split(Platform.pathSeparator).last);
      if (match != null) await clear(int.parse(match[1]!));
    }
  }

  static Future<void> clear(int scope) async {
    _versions[scope] = (_versions[scope] ?? 0) + 1;
    final dir = await _directory(scope);
    if (dir != null && await dir.exists()) await dir.delete(recursive: true);
  }
}
