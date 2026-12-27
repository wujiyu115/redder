import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_chapter_service.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/podcast_player/chapter_strings.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

class _DeferredChapters extends PodcastChapterService {
  final pending = Completer<List<PodcastChapter>>();

  @override
  Future<List<PodcastChapter>> load(FeedItem episode) async =>
      episode.title == 'A' ? await pending.future : const [];
}

class FakeAudio implements PodcastService {
  final events = StreamController<PodcastPlayerState>.broadcast(sync: true);
  final starts = <Duration?>[];
  @override
  PodcastPlayerState currentState = const PodcastPlayerState();
  @override
  Stream<PodcastPlayerState> get stateStream => events.stream;

  @override
  Future<void> play({
    required String audioUrl,
    String? localPath,
    String? episodeTitle,
    String? feedTitle,
    String? artworkUrl,
    List<PodcastChapter>? chapters,
    double? showSpeed,
    Duration? startPosition,
  }) async {
    starts.add(startPosition);
    currentState = PodcastPlayerState(
      audioUrl: audioUrl,
      episodeTitle: episodeTitle,
      speed: showSpeed ?? 1,
      chapters: chapters ?? const [],
      position: startPosition ?? Duration.zero,
      duration: const Duration(hours: 1),
      status: PlaybackStatus.playing,
    );
    events.add(currentState);
  }

  void advance(Duration to) =>
      currentState = currentState.copyWith(position: to);
  void emit(PlaybackStatus status) =>
      events.add(currentState = currentState.copyWith(status: status));

  @override
  Future<void> stop() async => emit(PlaybackStatus.idle);
  @override
  Future<void> pause() async => emit(PlaybackStatus.paused);
  @override
  Future<void> resume() async => emit(PlaybackStatus.playing);
  @override
  Future<void> seekTo(Duration to) async {
    advance(to);
    events.add(currentState);
  }

  @override
  Future<void> setShowSpeed(double? speed) async {
    currentState = currentState.copyWith(speed: speed ?? 1);
    events.add(currentState);
  }

  @override
  Future<void> togglePlayPause() async {
    if (currentState.isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeAudio player;
  late FeedItem episodeA;
  late FeedItem episodeB;
  late FeedItem privateEpisode;

  ProviderContainer scope([PodcastChapterService? chapters]) =>
      ProviderContainer(overrides: [
        podcastServiceProvider.overrideWithValue(player),
        if (chapters != null)
          podcastChapterServiceProvider.overrideWithValue(chapters)
      ]);

  Future<FeedItem> row(String title) =>
      (db.select(db.feedItems)..where((t) => t.title.equals(title)))
          .getSingle();

  Future<FeedItem> updateContent(FeedItem item, String content) async {
    await (db.update(db.feedItems)..where((t) => t.id.equals(item.id)))
        .write(FeedItemsCompanion(content: Value(content)));
    return row(item.title);
  }

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    final now = DateTime.now();
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'feed', createdAt: now, updatedAt: now));
    for (final title in ['A', 'B', 'Private']) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: 1,
            title: title,
            content: Value(title == 'A'
                ? '<p>00:00 Intro</p><p>10:00 Middle</p><p>20:00 Outro</p>'
                : null),
            url: 'https://test/$title',
            audioUrl: Value('https://test/$title.mp3'),
            accountId: Value(title == 'Private' ? 2 : null),
            contentType: const Value(ContentType.audio),
            createdAt: now,
            publishedAt: now,
            fetchedAt: now,
          ));
    }
    episodeA = await row('A');
    episodeB = await row('B');
    privateEpisode = await row('Private');
    player = FakeAudio();
    container = scope();
  });

  tearDown(() async {
    container.dispose();
    await player.events.close();
    await AppDatabase.shutdown();
  });

  const remote = [
    PodcastChapter(title: 'Publisher', startTime: Duration.zero),
    PodcastChapter(title: 'Topic', startTime: Duration(seconds: 45)),
  ];

  testWidgets(
      'remote chapters arrive after playback starts and survive ticks and seeks',
      (tester) async {
    final chapters = _DeferredChapters();
    container.dispose();
    container = scope(chapters);
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodeA);
    expect(player.currentState.isPlaying, isTrue);
    expect(container.read(podcastControllerProvider).chapters.first.title,
        'Intro');
    chapters.pending.complete(remote);
    await tester.pump();
    expect(container.read(podcastControllerProvider).chapters, remote);
    await controller.seekToChapter(1);
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.position, const Duration(seconds: 45));
    expect(container.read(podcastControllerProvider).currentChapterIndex, 1);
    expect(container.read(podcastControllerProvider).chapters, remote);
    expect(player.starts, hasLength(1));
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'late chapters cannot replace a new episode or remap checked chapters',
      (tester) async {
    for (final switchEpisode in [true, false]) {
      final chapters = _DeferredChapters();
      container.dispose();
      container = scope(chapters);
      final controller = container.read(podcastControllerProvider.notifier);
      await controller.playEpisode(episode: episodeA);
      if (switchEpisode) {
        await controller.playEpisode(episode: episodeB);
      } else {
        controller.toggleChapterSelected(2);
      }
      chapters.pending.complete(remote);
      await tester.pump();
      final state = container.read(podcastControllerProvider);
      if (switchEpisode) {
        expect(state.chapters, isEmpty);
      } else {
        expect(state.chapters.last.title, 'Outro');
        expect(state.selectedChapters, {2});
      }
      await controller.stop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('podcast:chapters JSON wins over show notes and falls back',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final withMetadata = await updateContent(
        episodeA,
        '{"version":"1.2.0","chapters":['
        '{"startTime":0,"title":"Structured"},'
        '{"startTime":300,"endTime":600,"title":"Second"}]}');
    await controller.playEpisode(episode: withMetadata);
    expect(player.currentState.chapters.map((c) => c.title),
        ['Structured', 'Second']);
    await controller.stop();
    await tester.pump();

    final notesOnly =
        await updateContent(episodeA, '<p>00:00 Intro</p><p>02:00 Topic</p>');
    await controller.playEpisode(episode: notesOnly);
    expect(
        player.currentState.chapters.map((c) => c.title), ['Intro', 'Topic']);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'selected chapter plays only that interval and ends without completing',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final queue = EpisodeQueue(null);
    await queue.add(episodeB.id, first: true);
    await controller.playEpisode(episode: episodeA);
    expect(container.read(podcastControllerProvider).chapters, hasLength(3));

    controller.toggleChapterSelected(1);
    expect(container.read(podcastControllerProvider).selectedChapters, {1});
    await controller.playSelectedChapters();
    expect(player.currentState.position, const Duration(minutes: 10));
    expect(player.currentState.isPlaying, isTrue);

    player.advance(const Duration(minutes: 19, seconds: 55));
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.isPlaying, isTrue);

    player.advance(const Duration(minutes: 20));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(player.currentState.status, PlaybackStatus.paused);
    expect(player.starts, hasLength(1));
    expect((await queue.entries()).single.id, episodeB.id);
    final progress = await db.select(db.listeningPositions).getSingleOrNull();
    expect(progress?.completed, isFalse);
    expect(progress?.positionMs, const Duration(minutes: 20).inMilliseconds);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('selected chapters skip unchecked gaps and stop at metadata end',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final metadata = await updateContent(
        episodeA,
        '{"chapters":['
        '{"startTime":0,"endTime":300,"title":"One"},'
        '{"startTime":600,"endTime":900,"title":"Two"},'
        '{"startTime":1200,"endTime":1800,"title":"Three"}]}');
    await controller.playEpisode(episode: metadata);
    expect(player.currentState.chapters.map((c) => c.title),
        ['One', 'Two', 'Three']);

    controller.toggleChapterSelected(0);
    controller.toggleChapterSelected(2);
    await controller.playSelectedChapters();
    expect(player.currentState.position, Duration.zero);
    expect(player.currentState.isPlaying, isTrue);

    player.advance(const Duration(seconds: 300));
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.position, const Duration(seconds: 1200));
    expect(player.currentState.isPlaying, isTrue);

    player.advance(const Duration(seconds: 1800));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(player.currentState.status, PlaybackStatus.paused);
    final progress = await db.select(db.listeningPositions).getSingleOrNull();
    expect(progress?.completed, isFalse);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'partial chapter natural end does not mark complete or advance queue',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final queue = EpisodeQueue(null);
    await queue.add(episodeB.id, first: true);
    await controller.playEpisode(episode: episodeA);

    controller.toggleChapterSelected(2);
    await controller.playSelectedChapters();
    expect(player.currentState.position, const Duration(minutes: 20));

    player.advance(const Duration(hours: 1));
    player.emit(PlaybackStatus.completed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(container.read(podcastControllerProvider).status,
        PlaybackStatus.paused);
    expect(player.starts, hasLength(1));
    expect((await queue.entries()).single.id, episodeB.id);
    final progress = await db.select(db.listeningPositions).getSingleOrNull();
    expect(progress?.completed, isFalse);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(container.read(podcastControllerProvider).status,
        PlaybackStatus.paused);
    await controller.stop();
    await tester.pumpAndSettle();
    expect((await db.select(db.listeningPositions).getSingle()).completed,
        isFalse);
    expect((await queue.entries()).single.id, episodeB.id);
  });

  testWidgets('excerpt ending at EOF stays partial when starting a new episode',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final queue = EpisodeQueue(null);
    await queue.add(episodeB.id, first: true);
    await controller.playEpisode(
      episode: episodeA,
      startPosition: const Duration(minutes: 59),
      rangeEnd: const Duration(hours: 1),
    );
    player.advance(const Duration(hours: 1));
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.starts, hasLength(1));
    expect((await queue.entries()).single.id, episodeB.id);
    await controller.playEpisode(episode: episodeB);
    await tester.pumpAndSettle();
    final saved = await db.select(db.listeningPositions).getSingle();
    expect(saved.articleId, episodeA.id);
    expect(saved.completed, isFalse);
    player.advance(const Duration(hours: 1));
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    final rows = await db.select(db.listeningPositions).get();
    expect(
        rows.singleWhere((e) => e.articleId == episodeB.id).completed, isTrue);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'account switch clears chapter selection and keeps queues isolated',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final queue = EpisodeQueue(null);
    final privateQueue = EpisodeQueue(2);
    await queue.add(episodeB.id, first: true);
    await privateQueue.add(privateEpisode.id, first: true);

    await controller.playEpisode(episode: episodeA);
    controller.toggleChapterSelected(1);
    await controller.playSelectedChapters();
    player.advance(const Duration(minutes: 12));
    await tester.pump(const Duration(milliseconds: 250));

    await container.read(accountSwitchProvider.notifier).switchAccount(2);
    await tester.pump();
    await tester.pumpAndSettle();
    final state = container.read(podcastControllerProvider);
    expect(state.status, PlaybackStatus.idle);
    expect(state.selectedChapters, isEmpty);
    expect(player.starts, hasLength(1));
    expect((await queue.entries()).single.id, episodeB.id);
    expect((await privateQueue.entries()).single.id, privateEpisode.id);

    controller.toggleChapterSelected(0);
    expect(container.read(podcastControllerProvider).selectedChapters, isEmpty);
    final saved = await db.select(db.listeningPositions).get();
    expect(saved.where((p) => p.articleId == privateEpisode.id), isEmpty);
    expect(saved.where((p) => p.articleId == episodeA.id).single.completed,
        isFalse);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('chapter checkboxes select and play only checked chapters',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final l10n =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodeA);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text(l10n.chapters));
    await tester.tap(find.text(l10n.chapters));
    await tester.pumpAndSettle();
    const strings = PodcastChapterStrings(false);
    final checkbox =
        find.bySemanticsLabel(strings.selectChapterNamed('Middle'));
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(container.read(podcastControllerProvider).selectedChapters, {1});

    final playSelected = find.text(strings.playSelected(1));
    await tester.ensureVisible(playSelected);
    await tester.tap(playSelected);
    await tester.pumpAndSettle();
    expect(player.currentState.position, const Duration(minutes: 10));
    expect(player.currentState.isPlaying, isTrue);
    await controller.stop();
    await tester.pumpAndSettle();
  });
}
