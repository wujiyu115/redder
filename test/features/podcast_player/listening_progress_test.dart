import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/podcast_player/listening_progress.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

class FakeAudio implements PodcastService {
  final events = StreamController<PodcastPlayerState>.broadcast(sync: true);
  final starts = <Duration?>[];
  @override
  PodcastPlayerState currentState = const PodcastPlayerState();
  @override
  Stream<PodcastPlayerState> get stateStream => events.stream;

  @override
  Future<void> play(
      {required String audioUrl,
      String? episodeTitle,
      String? feedTitle,
      String? artworkUrl,
      List<PodcastChapter>? chapters,
      Duration? startPosition}) async {
    starts.add(startPosition);
    currentState = PodcastPlayerState(
        audioUrl: audioUrl,
        episodeTitle: episodeTitle,
        position: startPosition ?? Duration.zero,
        duration: const Duration(hours: 1),
        status: PlaybackStatus.playing);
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeAudio player;
  late List<FeedItem> episodes;
  const point = Duration(minutes: 22, seconds: 18);
  ProviderContainer scope() => ProviderContainer(
      overrides: [podcastServiceProvider.overrideWithValue(player)]);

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
            url: 'https://test/$title',
            audioUrl: Value('https://test/$title.mp3'),
            accountId: Value(title == 'Private' ? 2 : null),
            contentType: const Value(ContentType.audio),
            createdAt: now,
            publishedAt: now,
            fetchedAt: now,
          ));
    }
    episodes = await db.select(db.feedItems).get();
    player = FakeAudio();
    container = scope();
  });
  tearDown(() async {
    container.dispose();
    await player.events.close();
    await AppDatabase.shutdown();
  });

  testWidgets(
      'A to B to A resumes, completion replays, other accounts stay isolated',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    player.advance(point);
    await controller.playEpisode(episode: episodes[1]);
    player.advance(const Duration(seconds: 11));
    await controller.pause();
    await tester.pump();
    await controller.playEpisode(episode: episodes.first);
    expect(player.starts, [Duration.zero, Duration.zero, point]);
    player.advance(const Duration(hours: 1));
    player.emit(PlaybackStatus.completed);
    await tester.pump();
    expect((await container.read(episodeProgressProvider(1).future))!.completed,
        isTrue);
    await controller.playEpisode(episode: episodes.first);
    expect(player.starts.last, Duration.zero);
    await controller.playEpisode(episode: episodes.last);
    expect(player.starts, hasLength(4));
    expect(await container.read(episodeProgressProvider(3).future), isNull);
    expect(
        (await db.select(db.feedItems).get()).every((a) => !a.isRead), isTrue);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'periodic and background saves survive restart without autoplay or duplicate entry',
      (tester) async {
    Future<void> start() async {
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container, child: const ReederApp()));
      await tester.pumpAndSettle();
    }

    await start();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    player.advance(const Duration(minutes: 20));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect((await db.select(db.listeningPositions).getSingle()).positionMs,
        1200000);
    expect(find.textContaining(text.resumeListening), findsNothing);
    player.advance(point);
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect((await db.select(db.listeningPositions).getSingle()).positionMs,
        point.inMilliseconds);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    container = scope();
    await start();
    expect(player.starts, hasLength(1));
    expect(container.read(podcastControllerProvider).isPlaying, isFalse);
    await tester.tap(find.textContaining(text.resumeListening));
    await tester.pumpAndSettle();
    expect(player.starts.last, point);
    await container.read(podcastControllerProvider.notifier).stop();
    await tester.pumpAndSettle();
  });
}
