import 'dart:async';
import 'package:flutter/services.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:dio/dio.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/features/podcast_player/transcript.dart';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/settings_local_ds.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/podcast_player/listening_progress.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:audio_service/audio_service.dart'
    show AudioProcessingState, MediaAction;
import 'package:reeder/features/podcast_player/system_playback.dart';
import 'package:reeder/features/podcast_player/sleep_timer_button.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/shared/widgets/reeder_more_button.dart';
import 'package:reeder/features/podcast_player/episode_actions.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

class FakeAudio implements PodcastService {
  final events = StreamController<PodcastPlayerState>.broadcast(sync: true);
  final starts = <Duration?>[];
  String? playedFile;
  @override
  PodcastPlayerState currentState = const PodcastPlayerState();
  @override
  Stream<PodcastPlayerState> get stateStream => events.stream;

  PodcastPreference? activeEffects;
  @override
  Future<void> setShowEffects(PodcastPreference? prefs) async =>
      activeEffects = prefs;

  @override
  Future<void> play(
      {required String audioUrl,
      String? localPath,
      String? episodeTitle,
      String? feedTitle,
      String? artworkUrl,
      List<PodcastChapter>? chapters,
      double? showSpeed,
      PodcastPreference? effects,
      Duration? startPosition}) async {
    activeEffects = effects;
    playedFile = localPath;
    starts.add(startPosition);
    currentState = PodcastPlayerState(
        audioUrl: audioUrl,
        episodeTitle: episodeTitle,
        speed: showSpeed ?? 1,
        chapters: chapters ?? const [],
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
  Future<void> setShowSpeed(double? speed) async {
    currentState = currentState.copyWith(speed: speed ?? 1);
    events.add(currentState);
  }

  @override
  Future<void> resume() async => emit(PlaybackStatus.playing);
  @override
  Future<void> seekTo(Duration to) async {
    advance(to);
    events.add(currentState);
  }

  @override
  Future<void> skipForward() =>
      seekTo(currentState.position + const Duration(seconds: 30));
  @override
  Future<void> skipBackward() =>
      seekTo(currentState.position - const Duration(seconds: 15));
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
            content: Value(title == 'B'
                ? '<p>00:00 Opening</p><p>02:30 Interview</p><p>Notes</p>'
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
      'reading aloud pauses audio, resuming stops speech before playing without losing queue',
      (tester) async {
    final speech = container.read(narrationProvider.notifier);
    final controller = container.read(podcastControllerProvider.notifier);
    const channel = MethodChannel('flutter_tts');
    final messenger = tester.binding.defaultBinaryMessenger;
    final spoken = <String>[];
    var voices = false;
    var done = Completer<int>();
    final audioDuringSpeech = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') {
        return voices
            ? [
                {'name': 'local', 'locale': 'en-US', 'network_required': '0'}
              ]
            : [];
      }
      if (call.method == 'speak') {
        audioDuringSpeech.add(player.currentState.isPlaying);
        spoken.add(call.arguments as String);
        return done.future;
      }
      if (call.method == 'stop') {
        audioDuringSpeech.add(player.currentState.isPlaying);
        done.complete(0);
      }
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await controller.playEpisode(episode: episodes.first);
    player.advance(point);
    final queue = EpisodeQueue(null);
    await queue.add(episodes[1].id, first: false);
    const body =
        '<p>One <strong>sentence</strong></p><script>secret</script><p>Two</p>';
    expect(articleParagraphs(body), ['One sentence', 'Two']);
    expect(await speech.read(42, body, controller.pauseForNarration), isFalse);
    expect(player.currentState.isPlaying, isTrue);
    voices = true;
    final reading = speech.read(42, body, controller.pauseForNarration);
    await tester.pump();
    await tester.pump();
    expect(spoken, ['One sentence']);
    await controller.resume();
    expect(await reading, isTrue);
    expect(audioDuringSpeech, [false, false]);
    expect(container.read(narrationProvider), isNull);
    expect(player.currentState.position, point);
    expect(player.currentState.isPlaying, isTrue);
    expect((await queue.next())?.id, episodes[1].id);
    expect(spoken, ['One sentence']);
    await controller.stop();
    for (final exit in [true, false]) {
      done = Completer<int>();
      final next = speech.read(42, body, controller.pauseForNarration);
      await tester.pump();
      if (exit) {
        await speech.stopArticle(42);
      } else {
        await container.read(accountSwitchProvider.notifier).switchAccount(2);
      }
      expect(done.isCompleted, isTrue);
      expect(await next, isTrue);
      expect(container.read(narrationProvider), isNull);
    }
    await tester.pumpAndSettle();
  });

  test('transcript handles VTT, SRT, plain text and invalid cues', () {
    final cues = parseTranscript(
        '\uFEFFWEBVTT\r\n\r\n00:01.200 --> 00:02.500 align:start\r\n<b>One</b> &amp; two\r\n\r\n00:05.000 --> 00:02.000\r\nBad');
    expect(cues.single.text, 'One & two');
    expect(cues.single.start, const Duration(milliseconds: 1200));
    expect(
        parseTranscript('1\n01:22:18,001 --> 01:22:20,000\nSpeaker')
            .single
            .start,
        const Duration(hours: 1, minutes: 22, seconds: 18, milliseconds: 1));
    expect(parseTranscript('hello\n你好').last.start, isNull);
    expect(parseTranscript('WEBVTT\n\nbad --> time\nx'), isEmpty);
    expect(parseTranscript('<html>unavailable</html>'), isEmpty);
  });

  testWidgets(
      'transcript loads on demand, searches, seeks and follows the current cue',
      (tester) async {
    var requests = 0;
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      requests++;
      handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data:
              'WEBVTT\n\n00:00.000 --> 00:02.000\nOpening line\n\n22:18.000 --> 22:21.000\nGuest speaker'));
    });
    DioClient.instance.dio.interceptors.add(interceptor);
    addTearDown(() => DioClient.instance.dio.interceptors.remove(interceptor));
    await ArticleLocalDataSource().updateTranscripts(1, null, {
      'https://test/B': 'https://test/B.vtt',
      'https://test/Private': 'https://test/hidden'
    });
    expect((await db.select(db.feedItems).get()).last.transcriptUrl, isNull);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.widgetWithText(SourceItem, t.podcasts));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(requests, 0);
    await tester.tap(find.text(t.transcript));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.textContaining('Opening line'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'GUEST');
    await tester.pumpAndSettle();
    expect(find.textContaining('Opening line'), findsNothing);
    final guest = find.textContaining('Guest speaker');
    await tester.tap(guest);
    await tester.pumpAndSettle();
    expect(player.starts.single, point);
    expect(tester.widget<Text>(guest).style!.fontWeight, FontWeight.w600);
    await player.seekTo(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(guest).style!.fontWeight, FontWeight.w400);
    await container.read(podcastControllerProvider.notifier).stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'browsing B does not interrupt A, choosing a chapter starts B there',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SourceItem, text.podcasts));
    await tester.pumpAndSettle();
    expect(find.text('Private'), findsNothing);
    expect(find.byType(EpisodeActions), findsNWidgets(2));
    expect(find.text(text.episodeRemaining('0:00')), findsNothing);
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'A');
    expect(player.starts, hasLength(1));
    expect(find.text(text.chapters), findsOneWidget);
    await tester.tap(find.text('Interview'));
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'B');
    expect(player.starts.last, const Duration(minutes: 2, seconds: 30));
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('list shows completion and remaining time, separate play resumes',
      (tester) async {
    for (final item in episodes.take(2)) {
      await saveListeningProgress(
          EpisodeProgress(
              articleId: item.id,
              positionMs: 30000,
              durationMs: 90000,
              completed: item.id == 1,
              updatedMs: item.id),
          null);
    }
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.widgetWithText(SourceItem, text.podcasts));
    await tester.pumpAndSettle();
    expect(find.text(text.playedEpisode), findsOneWidget);
    expect(find.text(text.episodeRemaining('1:00')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.playEpisode).first);
    await tester.pumpAndSettle();
    expect(player.starts.single, const Duration(seconds: 30));
    await container.read(podcastControllerProvider.notifier).stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'local podcast read actions never touch another account or listening state',
      (tester) async {
    final list = articleListControllerProvider('podcasts');
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.listen(list, (_, __) {});
    await tester.pumpAndSettle();
    expect(container.read(list).requireValue.items.map((row) => row.title),
        ['B', 'A']);
    await container.read(list.notifier).markAllAsRead();
    await tester.pumpAndSettle();
    final rows = await db.select(db.feedItems).get();
    expect(rows.where((row) => !row.isRead).single.title, 'Private');
    expect(await db.select(db.listeningPositions).get(), isEmpty);
  });

  testWidgets('queue moves existing episodes and auto-plays A C B exactly once',
      (tester) async {
    final now = DateTime.now();
    final c = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'C',
        url: 'https://test/c',
        audioUrl: const Value('https://test/c.mp3'),
        contentType: const Value(ContentType.audio),
        publishedAt: now,
        fetchedAt: now,
        createdAt: now));
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    final queue = EpisodeQueue(null);
    await queue.add(2, first: false);
    await queue.add(c, first: true);
    await queue.add(2, first: false);
    await EpisodeQueue(2).add(3, first: true);
    expect((await queue.entries()).map((e) => e.title), ['C', 'B']);
    await queue.move(c, 1);
    expect((await queue.entries()).map((e) => e.title), ['B', 'C']);
    await queue.remove(c);
    expect(player.currentState.episodeTitle, 'A');
    await queue.add(c, first: true);
    for (final title in ['C', 'B']) {
      player.advance(const Duration(hours: 1));
      player.emit(PlaybackStatus.completed);
      player.emit(PlaybackStatus.completed);
      await tester.pumpAndSettle();
      expect(player.currentState.episodeTitle, title);
    }
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.starts, hasLength(3));
    expect(await queue.entries(), isEmpty);
    expect((await EpisodeQueue(2).entries()).single.id, 3);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'episode menu adds to queue, reorder and clear are account scoped',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.widgetWithText(SourceItem, text.podcasts));
    await tester.pumpAndSettle();
    final more = find.descendant(
        of: find.byType(EpisodeActions),
        matching: find.byType(ReederMoreButton));
    Future<void> choose(int i, String action) async {
      await tester.tap(more.at(i));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await choose(0, text.playLast);
    await choose(1, text.playNext);
    await choose(1, text.episodeQueue);
    final queue = EpisodeQueue(null);
    expect((await queue.entries()).map((e) => e.title), ['A', 'B']);
    final handles = find.byType(ReorderableDragStartListener);
    final start = tester.getCenter(handles.first);
    final end = tester.getCenter(handles.last);
    final drag = await tester.startGesture(start);
    await tester.pump();
    await drag.moveBy(const Offset(0, 25));
    await tester.pump(const Duration(milliseconds: 200));
    await drag.moveTo(end + const Offset(0, 20));
    await drag.moveTo(end + const Offset(0, 70));
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pumpAndSettle();
    expect((await queue.entries()).map((e) => e.title), ['B', 'A']);
    await EpisodeQueue(2).add(3, first: true);
    await tester.tap(find.bySemanticsLabel(text.clearQueue));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.clear));
    await tester.pumpAndSettle();
    expect(find.text(text.queueEmpty), findsOneWidget);
    expect((await EpisodeQueue(2).entries()).single.id, 3);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'sleep takes precedence over next, cancellation restores autoplay',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    final pending = EpisodeQueue(null);
    await pending.add(2, first: true);
    controller.setSleepTimer(SleepMode.episode);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.currentState.status, PlaybackStatus.paused);
    expect((await pending.next())!.id, 2);
    expect(container.read(sleepTimerProvider), isNull);
    player.emit(PlaybackStatus.playing);
    controller.setSleepTimer(SleepMode.episode);
    controller.setSleepTimer(null);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'B');
    await controller.stop();
  });

  testWidgets(
      'minute and chapter timers pause once and never carry into another episode',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    controller.setSleepTimer(SleepMode.minutes, minutes: 10);
    await controller.playEpisode(episode: episodes[1], chapters: const [
      PodcastChapter(title: 'First', startTime: Duration.zero),
      PodcastChapter(title: 'Second', startTime: Duration(seconds: 90)),
    ]);
    await tester.pump(const Duration(minutes: 10));
    expect(player.currentState.isPlaying, isTrue);
    controller.setSleepTimer(SleepMode.chapter);
    player.advance(const Duration(seconds: 89));
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.isPlaying, isTrue);
    player.advance(const Duration(seconds: 90));
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.status, PlaybackStatus.paused);
    expect(container.read(sleepTimerProvider), isNull);
    player.emit(PlaybackStatus.playing);
    controller.setSleepTimer(SleepMode.minutes, minutes: 7);
    await tester.pump(const Duration(minutes: 6, seconds: 59));
    expect(player.currentState.isPlaying, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(player.currentState.status, PlaybackStatus.paused);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'timestamp keeps 22:18 while playing, deduplicates and jumps back from notes',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first, chapters: const [
      PodcastChapter(title: 'Interview', startTime: Duration(minutes: 15))
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    player.advance(point);
    await tester.tap(find.bySemanticsLabel(t.addTimestamp));
    await tester.pumpAndSettle();
    expect(player.currentState.isPlaying, isTrue);
    expect(find.text('22:18 · Interview'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'Idea');
    player.advance(point + const Duration(milliseconds: 500));
    await tester.tap(find.text(t.save));
    await tester.pumpAndSettle();
    final entry = await controller.bookmarkPosition();
    expect(entry!.second, 1338);
    expect(entry.note, 'Idea');
    expect(entry.quote, isEmpty);
    expect(await db.customSelect('SELECT * FROM excerpts').get(), hasLength(1));
    await tester.tap(find.bySemanticsLabel(t.collapsePlayer));
    await tester.pumpAndSettle();
    await controller.stop();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SourceItem, t.podcasts));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('${t.myExcerpts} · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Idea'));
    await tester.pumpAndSettle();
    expect(player.starts.last, point);
    expect(player.currentState.isPlaying, isTrue);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  for (final locale in ['en', 'zh']) {
    testWidgets('$locale compact sleep ruler supports both limits and chapters',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      tester.platformDispatcher.localeTestValue = Locale(locale);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container, child: const ReederApp()));
      await tester.pumpAndSettle();
      final text =
          AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
      final controller = container.read(podcastControllerProvider.notifier);
      await controller.playEpisode(episode: episodes.first, chapters: const [
        PodcastChapter(title: 'Intro', startTime: Duration.zero),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('A').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(SleepTimerButton));
      await tester.tap(find.text(text.sleepTimer));
      await tester.pumpAndSettle();
      final ruler = tester.widget<PageView>(find.byType(PageView)).controller!;
      for (final minutes in [1, 120]) {
        ruler.jumpToPage(minutes - 1);
        await tester.pumpAndSettle();
        expect(find.text(text.refreshIntervalMin(minutes)), findsOneWidget);
      }
      tester.view.physicalSize = const Size(568, 320);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(text.sleepChapter));
      await tester.tap(find.text(text.sleepChapter));
      await tester.pumpAndSettle();
      expect(container.read(sleepTimerProvider)?.mode, SleepMode.chapter);
      await controller.stop();
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
      'sleep ruler previews, confirms, reopens and cancels without presets',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(SleepTimerButton));
    await tester.tap(find.text(text.sleepTimer));
    await tester.pumpAndSettle();
    expect(find.text(text.sleepChapter), findsNothing);
    final ruler = find.byType(PageView);
    expect(ruler, findsOneWidget);
    expect(find.text(text.refreshIntervalMin(30)), findsOneWidget);
    await tester.drag(ruler, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider), isNull);
    final minutes =
        tester.widget<PageView>(ruler).controller!.page!.round() + 1;
    expect(minutes, greaterThan(30));
    final label = text.refreshIntervalMin(minutes);
    expect(find.text(label), findsOneWidget);
    await tester.tap(find.text(text.ok));
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider)?.minutes, minutes);
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(ruler).controller!.page,
        closeTo(minutes - 1, .01));
    await tester.drag(ruler, const Offset(90, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.cancel));
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider)?.minutes, minutes);
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.sleepCancel));
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider), isNull);
    await tester.tap(find.text(text.sleepTimer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.sleepEpisode));
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider)?.mode, SleepMode.episode);
    await controller.stop();
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider), isNull);
  });

  testWidgets(
      'system media controls share transport and clear old metadata on stop',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final handler = PodcastAudioHandler(controller);
    container.listen(
        podcastControllerProvider, (_, state) => handler.publish(state));
    await controller.playEpisode(episode: episodes.first);
    expect(handler.mediaItem.value?.title, 'A');
    expect(handler.mediaItem.value?.id, isNot(contains('https')));
    expect(
        handler.playbackState.value.systemActions, contains(MediaAction.seek));
    await handler.pause();
    expect(player.currentState.status, PlaybackStatus.paused);
    await handler.seek(point);
    expect(handler.playbackState.value.updatePosition, point);
    await handler.fastForward();
    await handler.rewind();
    expect(player.currentState.position, point + const Duration(seconds: 15));
    await handler.play();
    expect(player.currentState.isPlaying, isTrue);
    await controller.playEpisode(episode: episodes[1]);
    expect(handler.mediaItem.value?.title, 'B');
    await handler.stop();
    expect(handler.mediaItem.value, isNull);
    expect(
        handler.playbackState.value.processingState, AudioProcessingState.idle);
    await handler.play();
    expect(player.currentState.isPlaying, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets(
      'per-show speed, intro and outro keep manual seek and resume independent',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    final other = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Other',
        feedUrl: 'other',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now()));
    final b = episodes[1].copyWith(feedId: other);
    const prefs = PodcastPreference(
        feedId: 1,
        speed: 1.5,
        intro: 45,
        outro: 30,
        rewind: 10,
        downloadLimit: 0,
        skipSilence: true,
        enhanceVoice: true,
        levelVolume: false,
        cleanPlayed: false,
        autoQueue: true);
    await controller.savePreferences(prefs, null);
    await controller.playEpisode(episode: episodes.first);
    expect(player.starts.single, const Duration(seconds: 45));
    expect(player.currentState.speed, 1.5);
    expect(player.activeEffects, prefs);
    await controller.savePreferences(
        prefs.copyWith(enhanceVoice: false, levelVolume: true), null);
    expect(player.activeEffects!.enhanceVoice, isFalse);
    expect(player.activeEffects!.levelVolume, isTrue);
    player.advance(point);
    await controller.playEpisode(episode: b);
    expect(player.activeEffects, isNull);
    expect(player.currentState.speed, 1);
    expect(player.starts.last, Duration.zero);
    await controller.playEpisode(episode: episodes.first);
    expect(player.starts.last, point - const Duration(seconds: 10));
    expect(player.activeEffects!.levelVolume, isTrue);
    expect(player.activeEffects!.skipSilence, isTrue);
    player.advance(const Duration(minutes: 59, seconds: 31));
    await tester.pump(const Duration(milliseconds: 250));
    expect(player.currentState.position, const Duration(hours: 1));
    await controller.stop();
    await controller.playEpisode(
        episode: episodes.first, startPosition: const Duration(seconds: 5));
    expect(player.starts.last, const Duration(seconds: 5));
    await controller.savePreferences(
        prefs.copyWith(speed: const Value(null)), null);
    expect((await controller.preferences(1))!.speed, isNull);
    expect(player.currentState.speed, 1);
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'auto queue inserts new audio once and reset keeps the pending queue',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    const prefs = PodcastPreference(
        feedId: 1,
        intro: 0,
        outro: 0,
        rewind: 0,
        autoQueue: true,
        downloadLimit: 0,
        skipSilence: false,
        enhanceVoice: false,
        levelVolume: false,
        cleanPlayed: false);
    await controller.savePreferences(prefs, 2);
    expect(await controller.preferences(1), isNull);
    await controller.savePreferences(prefs, null);
    final source = ArticleLocalDataSource();
    final now = DateTime.now();
    FeedItemsCompanion item(String name) => FeedItemsCompanion.insert(
        feedId: 1,
        title: name,
        url: name,
        audioUrl: Value('$name.mp3'),
        createdAt: now,
        publishedAt: now,
        fetchedAt: now);
    await source.upsertAll([item('C'), item('D')]);
    await source.upsertAll([item('C'), item('D')]);
    final queue = EpisodeQueue(null);
    final rows = await queue.entries();
    expect(rows.map((e) => e.title), ['C', 'D']);
    await queue.remove(rows.first.id);
    await source.upsert(item('C'));
    await SettingsLocalDataSource().resetToDefaults();
    await source.upsert(item('E'));
    expect(await controller.preferences(1), isNull);
    expect((await queue.entries()).single.title, 'D');
  });

  testWidgets('show menu saves and resets preferences', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final podcasts = find.widgetWithText(SourceItem, text.podcasts);
    await tester.ensureVisible(podcasts);
    await tester.tap(podcasts);
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> show() async {
      await tester.tap(find
          .descendant(
              of: find.byType(EpisodeActions),
              matching: find.byType(ReederMoreButton))
          .first);
      await tester.pumpAndSettle();
      await tap(text.showSettings);
    }

    final controller = container.read(podcastControllerProvider.notifier);
    await show();
    await tap(text.showSpeed);
    await tap('1.5×');
    await tap(text.autoQueue);
    await tap(text.autoDownload);
    await tap(text.keepLatest(3));
    await tap(text.cleanPlayed);
    await tap(text.save);
    expect((await controller.preferences(1))!.downloadLimit, 3);
    expect((await controller.preferences(1))!.cleanPlayed, isTrue);
    expect((await controller.preferences(1))!.speed, 1.5);
    expect((await controller.preferences(1))!.autoQueue, isTrue);
    await show();
    await tap(text.reset);
    await tap(text.save);
    expect((await controller.preferences(1))!.speed, isNull);
    expect((await controller.preferences(1))!.autoQueue, isFalse);
    expect((await controller.preferences(1))!.downloadLimit, 0);
    expect((await controller.preferences(1))!.cleanPlayed, isFalse);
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

  Future<void> openHome(WidgetTester tester, {bool restart = false}) async {
    if (restart) {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      container = scope();
    }
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'dismiss one episode or the whole list without clearing progress or the play queue',
      (tester) async {
    for (final id in [1, 2]) {
      await saveListeningProgress(
          EpisodeProgress(
            articleId: id,
            positionMs: point.inMilliseconds,
            durationMs: 3600000,
            completed: false,
            updatedMs: id,
          ),
          null);
    }
    final queue = EpisodeQueue(null);
    await queue.add(1, first: true);
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final shortcut = find.textContaining(text.resumeListening);
    expect(shortcut, findsOneWidget);
    expect(find.bySemanticsLabel('${text.listeningList} (2)'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.dismissListening));
    await tester.pumpAndSettle();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
    await openHome(tester, restart: true);
    await tester.tap(find.bySemanticsLabel('${text.listeningList} (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.dismissAllResume));
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    expect(player.starts, isEmpty);
    await openHome(tester, restart: true);
    expect(shortcut, findsNothing);
    expect(await db.select(db.listeningPositions).get(), hasLength(2));
    expect((await queue.entries()).single.id, 1);

    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(episode: episodes[1]);
    expect(player.starts.single, point);
    player.advance(point + const Duration(minutes: 1));
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    await openHome(tester, restart: true);
    expect(shortcut, findsOneWidget);
  });

  testWidgets('select an older episode from the resume list at its saved time',
      (tester) async {
    for (final id in [1, 2]) {
      await saveListeningProgress(
          EpisodeProgress(
              articleId: id,
              positionMs: id * 60000,
              durationMs: 3600000,
              completed: false,
              updatedMs: id),
          null);
    }
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel('${text.listeningList} (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    expect(player.starts.single, const Duration(minutes: 1));
    expect(player.currentState.episodeTitle, 'A');
    await container.read(podcastControllerProvider.notifier).stop();
    await tester.pumpAndSettle();
  });

  testWidgets('finishing the latest episode does not surface an older one',
      (tester) async {
    for (final id in [1, 2]) {
      await saveListeningProgress(
          EpisodeProgress(
            articleId: id,
            positionMs: point.inMilliseconds,
            durationMs: 3600000,
            completed: id == 2,
            updatedMs: id,
          ),
          null);
    }
    await openHome(tester);
    expect(
        await container.read(continueListeningProvider(null).future), isEmpty);
  });

  testWidgets(
      'periodic and background saves survive restart without autoplay or duplicate entry',
      (tester) async {
    await openHome(tester);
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
    await openHome(tester, restart: true);
    expect(player.starts, hasLength(1));
    expect(container.read(podcastControllerProvider).isPlaying, isFalse);
    await tester.tap(find.textContaining(text.resumeListening));
    await tester.pumpAndSettle();
    expect(player.starts.last, point);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(text.stopEpisode));
    await tester.pumpAndSettle();
    expect(find.textContaining(text.resumeListening), findsNothing);
    expect(find.bySemanticsLabel(text.stopEpisode), findsNothing);
    await openHome(tester, restart: true);
    expect(find.textContaining(text.resumeListening), findsNothing);
    expect((await db.select(db.listeningPositions).getSingle()).positionMs,
        point.inMilliseconds);
  });
}
