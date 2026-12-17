import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/features/podcast_player/auto_downloads.dart';
import 'package:reeder/data/services/episode_downloads.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import '../../features/podcast_player/listening_progress_test.dart'
    show FakeAudio;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late HttpServer server;
  late Directory dir;
  late EpisodeDownloads downloads;
  late FeedItem item;
  final data = List<int>.generate(32768, (i) => i % 251);
  final ranges = <String?>[];
  var mode = 'ok';
  late Completer<void> finish;
  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    ranges.clear();
    finish = Completer<void>();
    mode = 'ok';
    dir = await Directory.systemTemp.createTemp('reeder-test');
    downloads = EpisodeDownloads(
        directory: () async => dir, current: () => null, changed: (_) {});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      final range = request.headers.value('range');
      ranges.add(range);
      response.headers.set('etag', '"v1"');
      response.headers.set('content-type', 'audio/mpeg');
      try {
        if (mode == 'pause') {
          response.bufferOutput = false;
          response.contentLength = data.length;
          response.add(data.sublist(0, 8192));
          await response.flush();
          await finish.future;
          response.add(data.sublist(8192));
        } else if (mode == 'truncated') {
          final socket = await response.detachSocket(writeHeaders: false);
          socket.write(
              'HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: ${data.length}\r\n\r\n');
          socket.add(data.sublist(0, 8192));
          await socket.flush();
          socket.destroy();
          return;
        } else if (range != null && mode != 'ignore') {
          expect(request.headers.value('if-range'), '"v1"');
          final from = mode == 'bad' ? 0 : 8192;
          response.statusCode = 206;
          response.headers.set(
              'content-range', 'bytes $from-${data.length - 1}/${data.length}');
          response.contentLength = data.length - from;
          response.add(data.sublist(from));
        } else {
          response.contentLength = data.length;
          response.add(data);
        }
        await response.close();
      } on IOException {/* client paused */}
    });
    final now = DateTime.now();
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'A', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'episode',
        url: 'post',
        audioUrl: Value('http://127.0.0.1:${server.port}/test.mp3'),
        contentType: const Value(ContentType.audio),
        createdAt: now,
        publishedAt: now,
        fetchedAt: now));
    item = await db.select(db.feedItems).getSingle();
  });
  tearDown(() async {
    if (!finish.isCompleted) finish.complete();
    downloads.dispose();
    await server.close(force: true);
    await dir.delete(recursive: true);
    await AppDatabase.shutdown();
  });

  Future<void> pause() async {
    mode = 'pause';
    final task = downloads.start(item);
    final file = File('${dir.path}/1.mp3');
    for (var i = 0; i < 200; i++) {
      if (await file.exists() && await file.length() == 8192) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await file.length(), 8192);
    expect(await downloads.localFile(item), isNull);
    await downloads.pause(item.id);
    await task;
    finish.complete();
    expect(await downloads.status(1), DownloadStatus.paused);
  }

  for (final response in ['ok', 'ignore', 'bad']) {
    test('pause at 8192, retry with range, server response $response',
        () async {
      await pause();
      mode = response;
      await downloads.start(item);
      expect(ranges, [null, 'bytes=8192-']);
      if (mode == 'bad') {
        expect(await downloads.localFile(item), isNull);
        expect(await downloads.status(1), DownloadStatus.failed);
        await downloads.start(item);
        expect(ranges.last, isNull);
      }
      final file = await downloads.localFile(item);
      expect(await file!.readAsBytes(), data);
      expect(await downloads.status(1), DownloadStatus.ready);
      await downloads.remove(1);
      expect(await file.exists(), isFalse);
      expect(await downloads.status(1), DownloadStatus.absent);
    });
  }
  test(
      'incomplete response never becomes playable, cancellation removes partial file',
      () async {
    mode = 'truncated';
    await downloads.start(item);
    expect(await downloads.localFile(item), isNull);
    expect(await downloads.status(1), DownloadStatus.failed);
    await downloads.remove(1);
    expect(await dir.list().toList(), isEmpty);
  });
  test(
      'an account switch stops an in-flight transfer and deleting the episode releases its file',
      () async {
    mode = 'pause';
    final task = downloads.start(item);
    final file = File('${dir.path}/1.mp3');
    for (var i = 0; i < 200; i++) {
      if (await file.exists() && await file.length() == 8192) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    downloads.pauseOthers(7);
    await task;
    expect(await downloads.status(1), DownloadStatus.paused);
    expect(await downloads.localFile(item), isNull);
    await db.delete(db.feedItems).go();
    await downloads.prune();
    expect(await file.exists(), isFalse);
  });

  test(
      'automatic downloads respect Wi-Fi, retention, playback, manual saves and progress',
      () async {
    var wifi = false;
    String? playing;
    Future<void> run() => manageDownloads(downloads, null,
        active: () => true,
        wifi: () async => wifi,
        playing: (url) => playing == url);
    Future<List<int>> offline() async =>
        (await ArticleLocalDataSource().getTimelinePage(
                offset: 0,
                limit: 50,
                oldestFirst: true,
                unreadOnly: true,
                smartList: SmartList.offline,
                since: DateTime.now().add(const Duration(days: 1))))
            .map((e) => e.id)
            .toList();
    for (var i = 2; i <= 6; i++) {
      await db.into(db.feedItems).insert(item.copyWith(
          id: i,
          url: 'post$i',
          audioUrl: Value('${item.audioUrl}?id=$i'),
          isStarred: i == 2,
          isRead: true));
    }
    await db.customStatement(
        'INSERT INTO podcast_preferences(feed_id,download_limit,clean_played) VALUES(1,10,1)');
    await run();
    expect(ranges, isEmpty);
    wifi = true;
    await run();
    expect(await offline(), [1, 2, 3, 4, 5, 6]);
    expect(ranges, hasLength(6));
    await downloads.keep(1);
    playing = '${item.audioUrl}?id=3';
    await db.customStatement('UPDATE podcast_preferences SET download_limit=2');
    await db.customStatement(
        'INSERT INTO listening_positions(article_id,position_ms,duration_ms,completed,updated_ms) VALUES(5,500,500,1,1)');
    await run();
    expect(await offline(), [1, 2, 3, 6]);
    expect(
        (await db.select(db.listeningPositions).getSingle()).completed, isTrue);
    playing = null;
    await run();
    expect(await offline(), [1, 2, 6]);
    await downloads.start(item.copyWith(
        id: 5, url: 'post5', audioUrl: Value('${item.audioUrl}?id=5')));
    await run();
    expect(await offline(), [1, 2, 5, 6]);
    expect(ranges, hasLength(7));
    expect(await downloads.sizeBytes(null), data.length * 4);
    expect(await downloads.sizeBytes(7), 0);
    await downloads.clearAutomatic(null, (url) => url.endsWith('id=6'));
    expect(await offline(), [1, 2, 5, 6]);
    await downloads.clearAutomatic(null, (_) => false);
    expect(await offline(), [1, 2, 5]);
    expect(await downloads.sizeBytes(null), data.length * 3);
    expect(await downloads.sizeBytes(null, manual: false), 0);
    expect(await downloads.sizeBytes(null, manual: true), data.length * 2);
    expect(
        await downloads.sizeBytes(null, manual: true, playing: item.audioUrl),
        data.length);
    await downloads.clearDownloads(null, (url) => url == item.audioUrl,
        manual: true);
    expect(await offline(), [1, 2]);
    await downloads.clearDownloads(null, (_) => false, manual: true);
    expect(await offline(), [2]);
    expect(
        (await db.select(db.listeningPositions).getSingle()).completed, isTrue);
  });

  test('no space is distinguished from other failures', () async {
    final full = EpisodeDownloads(
        directory: () async =>
            throw const FileSystemException('full', '', OSError('full', 28)),
        current: () => null,
        changed: (_) {});
    await full.start(item);
    expect(await full.status(1), DownloadStatus.full);
    full.dispose();
  });
  test('local playback keeps remote identity and rejects a truncated file',
      () async {
    await downloads.start(item);
    final file = (await downloads.localFile(item))!;
    await server.close(force: true);
    final player = FakeAudio();
    final container = ProviderContainer(overrides: [
      podcastServiceProvider.overrideWithValue(player),
      episodeDownloadsProvider.overrideWithValue(downloads)
    ]);
    addTearDown(container.dispose);
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: item);
    expect(player.playedFile, file.path);
    expect(player.currentState.audioUrl, item.audioUrl);
    await controller.stop();
    await file.writeAsBytes([1]);
    expect(await downloads.localFile(item), isNull);
    await downloads.clear();
    expect(await dir.list().toList(), isEmpty);
    await player.events.close();
  });
}
