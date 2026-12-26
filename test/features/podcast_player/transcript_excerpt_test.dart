import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart' show MaterialApp;
import 'package:flutter/widgets.dart' show Locale, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/podcast_player/transcript.dart';
import 'package:reeder/features/podcast_player/transcript_excerpt.dart';
import 'package:reeder/l10n/app_localizations.dart';

class _FakeAudio implements PodcastService {
  final events = StreamController<PodcastPlayerState>.broadcast(sync: true);
  final starts = <Duration?>[];
  @override
  PodcastPlayerState currentState = const PodcastPlayerState();
  @override
  Stream<PodcastPlayerState> get stateStream => events.stream;

  @override
  Future<void> play(
      {required String audioUrl,
      String? localPath,
      String? episodeTitle,
      String? feedTitle,
      String? artworkUrl,
      List<PodcastChapter>? chapters,
      double? showSpeed,
      Duration? startPosition}) async {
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Episode',
          content: const Value('<p>00:00 Opening</p>'),
          url: 'https://test/episode',
          audioUrl: const Value('https://test/episode.mp3'),
          transcriptUrl: const Value('https://test/episode.vtt'),
          contentType: const Value(ContentType.audio),
          createdAt: now,
          publishedAt: now,
          fetchedAt: now,
        ));
  });

  tearDown(AppDatabase.shutdown);

  test('selection boundaries and range payload follow cue order', () {
    final cues = parseTranscript(
        'WEBVTT\n\n00:01.000 --> 00:04.000\nOne\n\n00:04.000 --> 00:08.000\nTwo\n\n00:08.000 --> 00:09.500\nThree');
    expect(cues, hasLength(3));
    expect(cues.first.start, const Duration(seconds: 1));

    var selection = TranscriptRangeSelection.empty;
    expect(selection.hasRange, isFalse);
    selection = selection.tap(1);
    expect((selection.start, selection.end, selection.pickingEnd),
        (1, 1, true));
    selection = selection.tap(0);
    expect((selection.start, selection.end, selection.pickingEnd),
        (0, 1, false));
    expect(selection.contains(1), isTrue);
    expect(selection.contains(2), isFalse);

    selection = selection.tap(2);
    expect((selection.start, selection.end, selection.pickingEnd),
        (2, 2, true));
    selection = selection.tap(1);
    expect((selection.start, selection.end, selection.pickingEnd),
        (1, 2, false));

    final payload = transcriptRangePayload(
        cues, const TranscriptRangeSelection(start: 0, end: 1));
    expect(payload?.quote, 'One\nTwo');
    expect(payload?.startSecond, 1);
    expect(payload?.endSecond, 8);
    expect(
        transcriptRangePayload(
            cues, const TranscriptRangeSelection(start: 0, end: 3)),
        isNull);
    expect(
        transcriptRangePayload(parseTranscript('plain text'),
            const TranscriptRangeSelection(start: 0, end: 0)),
        isNull);
  });

  testWidgets('transcript range selection saves and can be cancelled',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fake = _FakeAudio();
    final container = ProviderContainer(
        overrides: [podcastServiceProvider.overrideWithValue(fake)]);
    addTearDown(container.dispose);
    addTearDown(fake.events.close);
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data:
              'WEBVTT\n\n00:00.000 --> 00:02.000\nOpening line\n\n22:18.000 --> 22:21.000\nGuest speaker'));
    });
    DioClient.instance.dio.interceptors.add(interceptor);
    addTearDown(() => DioClient.instance.dio.interceptors.remove(interceptor));
    final item = await db.select(db.feedItems).getSingle();

    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
            data: lightTheme,
            child: MaterialApp(
              home: TranscriptView(item: item, feedTitle: 'Show'),
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Opening line'), findsOneWidget);

    await tester.tap(find.text('Select range'));
    await tester.pumpAndSettle();
    expect(find.text('Tap the first sentence, then the last'), findsOneWidget);
    await tester.tap(find.textContaining('Opening line'));
    await tester.pumpAndSettle();
    expect(find.textContaining('●'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Save range excerpt'), findsNothing);

    await tester.tap(find.text('Select range'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Opening line'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Guest speaker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save range excerpt'));
    await tester.pumpAndSettle();

    final rows = await db.customSelect('SELECT * FROM excerpts').get();
    expect(rows, hasLength(1));
    final entry = Excerpt(rows.single);
    expect(entry.second, 0);
    expect(entry.secondEnd, 1341);
    expect(entry.quote, 'Opening line\nGuest speaker');
    expect(entry.context, contains('reeder-range-end=1341'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('range playback starts at the anchor and pauses at the end',
      (tester) async {
    final fake = _FakeAudio();
    final container = ProviderContainer(
        overrides: [podcastServiceProvider.overrideWithValue(fake)]);
    addTearDown(container.dispose);
    addTearDown(fake.events.close);
    final item = await db.select(db.feedItems).getSingle();
    final controller = container.read(podcastControllerProvider.notifier);

    await controller.playEpisode(
        episode: item,
        startPosition: const Duration(seconds: 10),
        rangeEnd: const Duration(seconds: 14));
    expect(fake.starts.single, const Duration(seconds: 10));
    expect(fake.currentState.status, PlaybackStatus.playing);

    fake.advance(const Duration(seconds: 13));
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.currentState.status, PlaybackStatus.playing);

    fake.advance(const Duration(seconds: 14));
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.currentState.status, PlaybackStatus.paused);
    expect(fake.currentState.position, const Duration(seconds: 14));

    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.currentState.status, PlaybackStatus.paused);
  });
}
