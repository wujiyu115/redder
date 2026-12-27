import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/database/app_database.dart';

final articleArchiveServiceProvider = Provider((_) => ArticleArchiveService());
final articleArchivesProvider = FutureProvider.autoDispose
    .family<List<ArchivedArticle>, int?>((ref, account) =>
        ref.watch(articleArchiveServiceProvider).list(account));

class ArchivedArticle {
  const ArchivedArticle._(this._account, this._name, this.title, this.source,
      this.savedAt, this.bytes);

  final int? _account;
  final String _name;
  final String title;
  final String source;
  final DateTime savedAt;
  final int bytes;
}

/// Snapshots live outside the database and its WebDAV export. Only native
/// code can supply a durable directory excluded from system backups.
class ArticleArchiveService {
  ArticleArchiveService({Directory? directory}) : _directory = directory;

  static const _channel = MethodChannel('reeder/article_archive');
  final Directory? _directory;
  Future<void> _tail = Future.value();

  // Serialize first-save and removal so a repeated tap cannot replace a copy.
  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _root() async {
    final path =
        _directory?.path ?? await _channel.invokeMethod<String>('directory');
    if (path == null || !p.isAbsolute(path) || p.dirname(path) == path) {
      throw StateError('Archive directory unavailable');
    }
    return Directory(p.join(path, 'snapshots'));
  }

  Future<Directory> _scope(int? account) async => Directory(p.join(
      (await _root()).path, account == null ? 'local' : 'account-$account'));

  Future<bool> save(int? account, FeedItem item, String text,
      {String? source}) async {
    if (account != item.accountId) throw StateError('Account mismatch');
    if (text.trim().isEmpty) throw const FormatException('Empty archive');
    return _exclusive(() async {
      final directory = await _scope(account);
      await directory.create(recursive: true);
      final key = sha256.convert(utf8.encode('${item.feedId}:${item.url}'));
      final file = File(p.join(directory.path, '$key.txt'));
      if (await file.exists()) return false;
      final header = jsonEncode({
        'title': item.title,
        'source': source ?? Uri.tryParse(item.url)?.host ?? '',
      });
      final temp = File('${file.path}.tmp');
      try {
        await temp.writeAsString('$header\n$text', flush: true);
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      return true;
    });
  }

  Future<List<ArchivedArticle>> list(int? account) async {
    final directory = await _scope(account);
    if (!await directory.exists()) return [];
    final entries = <ArchivedArticle>[];
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File || !file.path.endsWith('.txt')) continue;
      try {
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        final name = p.basename(file.path);
        // Only read the JSON header when opening settings or listing snapshots.
        try {
          final line = await file
              .openRead()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first;
          final header = jsonDecode(line);
          if (header is Map &&
              header['title'] is String &&
              header['source'] is String) {
            entries.add(ArchivedArticle._(account, name, header['title'],
                header['source'], stat.modified, stat.size));
            continue;
          }
        } on FormatException {
          // Keep damaged files visible so their space can still be reclaimed.
        } on StateError {
          // An empty file has no header.
        }
        entries.add(ArchivedArticle._(
            account, name, '', '', stat.modified, stat.size));
      } on PathNotFoundException {
        // The entry was removed concurrently while listing snapshots.
      }
    }
    return entries..sort((a, b) => b.savedAt.compareTo(a.savedAt));
  }

  Future<String> read(int? account, ArchivedArticle entry) async {
    if (entry._account != account) throw StateError('Account mismatch');
    final file = File(p.join((await _scope(account)).path, entry._name));
    final data = await file.readAsString();
    final start = data.indexOf('\n');
    if (start < 0 || start == data.length - 1) {
      throw const FormatException('Invalid archive');
    }
    return data.substring(start + 1);
  }

  Future<void> delete(int? account, ArchivedArticle entry) =>
      _exclusive(() async {
        if (entry._account != account) throw StateError('Account mismatch');
        final file = File(p.join((await _scope(account)).path, entry._name));
        await file.delete();
      });

  Future<void> clearAccount(int? account) => _clear(() => _scope(account));
  Future<void> clearAll() => _clear(_root);

  Future<void> _clear(Future<Directory> Function() resolve) =>
      _exclusive(() async {
        if (_directory == null && !Platform.isAndroid && !Platform.isIOS) {
          return;
        }
        final directory = await resolve();
        try {
          await directory.delete(recursive: true);
        } on PathNotFoundException {
          // No snapshots for this account.
        }
      });
}
