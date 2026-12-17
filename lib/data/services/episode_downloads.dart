import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Variable, UpdateKind, TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/database/app_database.dart';
import '../../features/article_list/article_list_controller.dart';
import '../../shared/providers/account_provider.dart';

enum DownloadStatus { absent, downloading, paused, failed, full, ready }

final Provider<EpisodeDownloads> episodeDownloadsProvider =
    Provider<EpisodeDownloads>((ref) {
  final manager = EpisodeDownloads(
    directory: () async => Directory(
        p.join((await getApplicationSupportDirectory()).path, 'podcasts')),
    changed: (id) {
      ref.invalidate(downloadStatusProvider(id));
      ref.invalidate(articleListControllerProvider('smart_offline'));
    },
    current: () => ref.read(accountSwitchProvider),
  );
  unawaited(manager.prune());
  ref.listen(accountSwitchProvider, (_, next) => manager.pauseOthers(next));
  final db = AppDatabase.instance;
  final changes = db
      .tableUpdates(TableUpdateQuery.onTable(db.feedItems,
          limitUpdateKind: UpdateKind.delete))
      .listen((_) => manager.prune());
  ref.onDispose(() {
    changes.cancel();
    manager.dispose();
  });
  return manager;
});

final downloadStatusProvider = FutureProvider.autoDispose
    .family<DownloadStatus, int>(
        (ref, id) => ref.watch(episodeDownloadsProvider).status(id));

class _Transfer {
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 20);
  final int? account;
  final done = Completer<void>();
  bool stopped = false;
  final bool manual;
  _Transfer(this.account, this.manual);
  void stop() {
    stopped = true;
    client.close(force: true);
  }
}

class EpisodeDownloads {
  final Future<Directory> Function() directory;
  final int? Function() current;
  final void Function(int) changed;
  final _jobs = <int, _Transfer>{};
  final _errors = <int, DownloadStatus>{};
  bool _disposed = false;
  EpisodeDownloads(
      {required this.directory, required this.current, required this.changed});
  AppDatabase get _db => AppDatabase.instance;

  Future<File> _file(int id, String url) async {
    final ext = p.extension(Uri.parse(url).path).toLowerCase();
    final suffix = const {
      '.mp3',
      '.m4a',
      '.mp4',
      '.aac',
      '.ogg',
      '.opus',
      '.wav',
      '.flac'
    }.contains(ext)
        ? ext
        : '.mp3';
    return File(p.join((await directory()).path, '$id$suffix'));
  }

  Future<File?> localFile(FeedItem item) async {
    final row = await _db.customSelect(
        'SELECT bytes FROM episode_downloads WHERE article_id=? AND url=? AND bytes>0',
        variables: [
          Variable(item.id),
          Variable(item.audioUrl)
        ]).getSingleOrNull();
    if (row == null) return null;
    final file = await _file(item.id, item.audioUrl!);
    if (await file.exists() && await file.length() == row.read<int>('bytes')) {
      return file;
    }
    await _db.customStatement(
        'UPDATE episode_downloads SET bytes=NULL WHERE article_id=?',
        [item.id]);
    changed(item.id);
    return null;
  }

  Future<DownloadStatus> status(int id) async {
    if (_jobs.containsKey(id)) return DownloadStatus.downloading;
    if (_errors.containsKey(id)) return _errors[id]!;
    final row = await _db.customSelect(
        'SELECT bytes FROM episode_downloads WHERE article_id=?',
        variables: [Variable(id)]).getSingleOrNull();
    if (row == null) return DownloadStatus.absent;
    return row.readNullable<int>('bytes') == null
        ? DownloadStatus.paused
        : DownloadStatus.ready;
  }

  Future<void> start(FeedItem item, {bool manual = true}) async {
    final id = item.id;
    final url = item.audioUrl;
    if (_disposed ||
        url == null ||
        item.accountId != current() ||
        _jobs.containsKey(id)) {
      return;
    }
    final job = _jobs[id] = _Transfer(item.accountId, manual);
    _errors.remove(id);
    changed(id);
    bool active() => !job.stopped && !_disposed && current() == item.accountId;
    try {
      final uri = Uri.parse(url);
      if (!(uri.isScheme('http') || uri.isScheme('https')) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const FormatException();
      }
      if (await localFile(item) != null || !active()) return;
      final file = await _file(id, url);
      await file.parent.create(recursive: true);
      final existing = await _db.customSelect(
          'SELECT validator FROM episode_downloads WHERE article_id=? AND url=?',
          variables: [Variable(id), Variable(url)]).getSingleOrNull();
      final validator = existing?.readNullable<String>('validator');
      var offset =
          validator != null && await file.exists() ? await file.length() : 0;
      if (!active()) return;
      final request = await job.client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
        request.headers.set(HttpHeaders.ifRangeHeader, validator!);
      }
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (!active()) return;
      final type = response.headers.contentType?.mimeType;
      if (type != null &&
          (type.startsWith('text/') ||
              type.contains('json') ||
              type.contains('xml'))) {
        throw const FormatException();
      }
      final etag = response.headers.value(HttpHeaders.etagHeader);
      final nextValidator = etag != null && !etag.startsWith('W/')
          ? etag
          : response.headers.value(HttpHeaders.lastModifiedHeader);
      var total = response.contentLength;
      if (response.statusCode == 200) {
        offset = 0;
      } else if (response.statusCode == 206) {
        final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(
            response.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        if (range == null ||
            int.parse(range[1]!) != offset ||
            int.parse(range[2]!) + 1 != int.parse(range[3]!) ||
            (offset > 0 &&
                nextValidator != null &&
                nextValidator != validator)) {
          await _db.customStatement(
              'UPDATE episode_downloads SET validator=NULL WHERE article_id=?',
              [id]);
          throw const FormatException();
        }
        total = int.parse(range[3]!);
      } else {
        if (response.statusCode == 416) {
          await _db.customStatement(
              'UPDATE episode_downloads SET validator=NULL WHERE article_id=?',
              [id]);
        }
        throw HttpException('HTTP ${response.statusCode}');
      }
      final output =
          await file.open(mode: offset == 0 ? FileMode.write : FileMode.append);
      var written = offset;
      try {
        if (!active()) return;
        final inserted = await _db
            .customUpdate('''INSERT OR REPLACE INTO episode_downloads(article_id,url,validator,manual)
          SELECT id,audio_url,?,? FROM feed_items WHERE id=? AND audio_url=? AND account_id IS ?''',
                variables: [
              Variable(nextValidator ?? (offset > 0 ? validator : null)),
              Variable(manual ? 1 : 0),
              Variable(id),
              Variable(url),
              Variable<int>(item.accountId)
            ]);
        if (inserted == 0) return;
        await for (final bytes
            in response.timeout(const Duration(seconds: 30))) {
          if (!active()) return;
          await output.writeFrom(bytes);
          written += bytes.length;
        }
        await output.flush();
      } finally {
        await output.close();
      }
      if (!active()) return;
      if (written <= 0 || (total >= 0 && written != total)) {
        throw const FormatException();
      }
      // Only publish after the stream and the file have both closed successfully.
      await _db.customStatement(
          'UPDATE episode_downloads SET bytes=? WHERE article_id=? AND url=?',
          [written, id, url]);
    } catch (error) {
      if (active()) {
        _errors[id] =
            error is FileSystemException && error.osError?.errorCode == 28
                ? DownloadStatus.full
                : DownloadStatus.failed;
      }
    } finally {
      job.stop();
      _jobs.remove(id);
      job.done.complete();
      if (!_disposed) changed(id);
    }
  }

  Future<void> pause(int id) async {
    final job = _jobs[id];
    job?.stop();
    await job?.done.future;
  }

  Future<void> remove(int id) async {
    await pause(id);
    final row = await _db.customSelect(
        'SELECT url FROM episode_downloads WHERE article_id=?',
        variables: [Variable(id)]).getSingleOrNull();
    if (row != null) {
      final file = await _file(id, row.read<String>('url'));
      if (await file.exists()) await file.delete();
      await _db.customStatement(
          'DELETE FROM episode_downloads WHERE article_id=?', [id]);
    }
    _errors.remove(id);
    if (!_disposed) changed(id);
  }

  Future<void> keep(int id) => _db.customStatement(
      'UPDATE episode_downloads SET manual=1 WHERE article_id=?', [id]);

  void stopAutomatic() {
    for (final job in _jobs.values) {
      if (!job.manual) job.stop();
    }
  }

  void pauseOthers(int? account) {
    for (final job in _jobs.values) {
      if (job.account != account) job.stop();
    }
  }

  Future<void> prune() async {
    try {
      final dir = await directory();
      if (_disposed || !await dir.exists()) return;
      final files = await dir.list(followLinks: false).toList();
      final keep = (await _db
              .customSelect('SELECT article_id FROM episode_downloads')
              .get())
          .map((r) => r.read<int>('article_id'))
          .toSet();
      for (final file in files.whereType<File>()) {
        final id = int.tryParse(p.basenameWithoutExtension(file.path));
        if (!_disposed &&
            id != null &&
            !keep.contains(id) &&
            !_jobs.containsKey(id)) {
          await file.delete();
        }
      }
    } catch (_) {
      // Orphans can be retried on the next cleanup.
    }
  }

  Future<List<(int, String)>> _files(int? account, {bool? manual}) async {
    final rows = await _db.customSelect('''
      SELECT d.article_id, d.url FROM episode_downloads d
      JOIN feed_items a ON a.id=d.article_id WHERE a.account_id IS ?
      ${manual == null ? '' : 'AND d.manual=? AND a.is_starred=0'}''',
        variables: [
          Variable<int>(account),
          if (manual != null) Variable(manual ? 1 : 0)
        ]).get();
    return [
      for (final row in rows)
        (row.read<int>('article_id'), row.read<String>('url'))
    ];
  }

  Future<int> sizeBytes(int? account, {bool? manual, String? playing}) async {
    var bytes = 0;
    for (final (id, url) in await _files(account, manual: manual)) {
      if (manual != null && (playing == url || _jobs.containsKey(id))) continue;
      final file = await _file(id, url);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file) bytes += stat.size;
    }
    return bytes;
  }

  Future<void> clearAutomatic(int? account, bool Function(String) playing) =>
      clearDownloads(account, playing, manual: false);

  Future<void> clearDownloads(int? account, bool Function(String) playing,
      {required bool manual}) async {
    for (final (id, url) in await _files(account, manual: manual)) {
      if (_disposed || current() != account) return;
      if (playing(url) || _jobs.containsKey(id)) continue;
      await remove(id);
    }
  }

  Future<void> clear() async {
    await Future.wait(_jobs.keys.toList().map(pause));
    final rows = await _db
        .customSelect('SELECT article_id FROM episode_downloads')
        .get();
    for (final row in rows) {
      await remove(row.read<int>('article_id'));
    }
    _errors.clear();
  }

  void dispose() {
    _disposed = true;
    for (final job in _jobs.values) {
      job.stop();
    }
  }
}
