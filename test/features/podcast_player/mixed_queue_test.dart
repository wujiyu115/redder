import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/dark_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:reeder/features/article_detail/narration_queue.dart';
import 'package:reeder/features/article_detail/narration_queue_page.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/features/podcast_player/listening_progress.dart';
import 'package:reeder/features/podcast_player/mixed_queue.dart';
import 'package:reeder/features/podcast_player/mixed_queue_page.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/podcast_player/queue_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

import 'listening_progress_test.dart' show FakeAudio;

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeAudio player;
  late MixedQueue queue;
  late MixedItem article, first, second, other;
  late List<String> spoken;
  late Completer<int> speech;
  PodcastController controller() =>
      container.read(podcastControllerProvider.notifier);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    player = FakeAudio();
    container = ProviderContainer(
        overrides: [podcastServiceProvider.overrideWithValue(player)]);
    queue = MixedQueue(null);
    final now = DateTime.now();
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'feed', createdAt: now, updatedAt: now));
    Future<int> insert(String title, {int? account, bool audio = true}) =>
        db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feed,
              title: title,
              url: 'https://test/$title',
              audioUrl: Value(audio ? 'https://test/$title.mp3' : null),
              summary: Value('<p>$title</p>'),
              accountId: Value(account),
              createdAt: now,
              publishedAt: now,
              fetchedAt: now,
            ));
    article =
        (kind: MixedKind.article, id: await insert('Story', audio: false));
    first = (kind: MixedKind.episode, id: await insert('First'));
    second = (kind: MixedKind.episode, id: await insert('Second'));
    other = (kind: MixedKind.episode, id: await insert('Private', account: 2));
    await NarrationQueue.add(null, article.id);
    await EpisodeQueue(null).add(second.id, first: false);
    await EpisodeQueue(null).add(first.id, first: false);
    await EpisodeQueue(2).add(other.id, first: false);
    spoken = [];
  });

  tearDown(() async {
    container.dispose();
    await player.events.close();
    await AppDatabase.shutdown();
  });

  Widget app(Widget home, {bool dark = false}) => UncontrolledProviderScope(
      container: container,
      child: ReederTheme(
          data: dark ? darkTheme : lightTheme,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: home,
          )));

  void mockSpeech(WidgetTester tester) {
    speech = Completer<int>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      if (call.method == 'getVoices') {
        return [
          {'name': 'English', 'locale': 'en-US'}
        ];
      }
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        return speech.future;
      }
      return 1;
    });
  }

  Future<MixedQueueData> prepare(List<MixedItem> items) async {
    await queue.save(items);
    return queue.load();
  }

  test('MixedQueue stores ordered typed copies scoped to the account',
      () async {
    final sameArticle = (kind: MixedKind.article, id: first.id);
    await NarrationQueue.add(null, first.id);
    await NarrationQueue.add(null, other.id);
    final local = await prepare([first, article, sameArticle]);
    expect(local.items, [first, article, sameArticle]);
    expect(local.available, [second]);
    expect(local.titles.containsKey(other.id), isFalse);
    await expectLater(queue.save([other]), throwsStateError);
    await expectLater(queue.save([article, article]), throwsStateError);
    await MixedQueue(2).save([other]);
    await NarrationQueue.clear(null);
    await EpisodeQueue(null).clear();
    expect((await MixedQueue(null).load()).items, local.items);
    await queue.save([sameArticle, first]);
    expect((await MixedQueue(null).load()).items, [sameArticle, first]);
    expect((await MixedQueue(2).load()).items, [other]);
  });

  testWidgets(
      'natural episode, article and episode endings advance only the mixed queue',
      (tester) async {
    mockSpeech(tester);
    final data = await prepare([first, article, second]);
    await controller().playMixed(data);
    expect(player.currentState.episodeTitle, 'First');
    player.emit(PlaybackStatus.completed);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(spoken, ['Story']);
    expect(player.starts, hasLength(1));
    speech.complete(1);
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'Second');
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(container.read(mixedPlaybackProvider), isNull);
    expect(player.starts, hasLength(2));
    expect(await NarrationQueue.list(null), [article.id]);
    expect((await EpisodeQueue(null).entries()).map((e) => e.id),
        [second.id, first.id]);
    expect((await queue.load()).items, data.items);
    expect((await db.select(db.feedItems).get()).any((row) => row.isRead),
        isFalse);
  });

  for (final reason in [
    'stop',
    'stop at handoff',
    'episode timer',
    'minute timer',
    'switch'
  ]) {
    testWidgets(
        'mixed episode $reason prevents late EOF and ordinary advancement',
        (tester) async {
      mockSpeech(tester);
      await controller().playMixed(await prepare([first, article]));
      switch (reason) {
        case 'stop':
          await controller().stop();
        case 'stop at handoff':
          player.emit(PlaybackStatus.completed);
          await controller().stop();
        case 'episode timer':
          controller().setSleepTimer(SleepMode.episode);
          player.emit(PlaybackStatus.completed);
          await tester.pumpAndSettle();
        case 'minute timer':
          controller().setSleepTimer(SleepMode.minutes, minutes: 1);
          await tester.pump(const Duration(minutes: 1));
        case 'switch':
          await container.read(accountSwitchProvider.notifier).switchAccount(2);
      }
      player.emit(PlaybackStatus.completed);
      await tester.pumpAndSettle();
      expect(container.read(mixedPlaybackProvider), isNull);
      expect(spoken, isEmpty);
      expect(player.starts, hasLength(1));
      expect(await EpisodeQueue(null).entries(), hasLength(2));
    });
  }

  testWidgets(
      'a late ordinary request from another account cannot invalidate a mixed episode',
      (tester) async {
    final late = (await EpisodeQueue(2).next())!;
    await controller().playMixed(await prepare([first, second]));
    await controller().playEpisode(episode: late);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.starts, hasLength(2));
    expect(player.currentState.episodeTitle, 'Second');
    expect(container.read(mixedPlaybackProvider)?.current, second);
    await controller().stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'an unfinished position at EOF starts fresh and advances on natural completion',
      (tester) async {
    const end = 3600000;
    await saveListeningProgress(
        EpisodeProgress(
            articleId: first.id,
            positionMs: end,
            durationMs: end,
            completed: false,
            updatedMs: 10),
        null);
    await controller().playMixed(await prepare([first, second]));
    expect(player.starts.single, Duration.zero);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'Second');
    await controller().stop();
    await tester.pumpAndSettle();
  });

  testWidgets('mixed page pauses and resumes narration without changing items',
      (tester) async {
    mockSpeech(tester);
    await prepare([article, first]);
    await tester.pumpWidget(app(const MixedQueuePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(spoken, ['Story']);
    await tester.tap(find.byIcon(CupertinoIcons.pause_fill));
    await tester.pumpAndSettle();
    expect(container.read(narrationProvider)?.paused, isTrue);
    expect(container.read(mixedPlaybackProvider)?.current, article);
    expect(player.starts, isEmpty);
    speech.complete(1);
    speech = Completer<int>();
    await tester.tap(find.byIcon(CupertinoIcons.play_fill));
    await tester.pumpAndSettle();
    expect(container.read(narrationProvider)?.paused, isFalse);
    expect(spoken, ['Story', 'Story']);
    speech.complete(1);
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'First');
    expect(find.byIcon(CupertinoIcons.pause_fill), findsNothing);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'dark mixed queue uses theme colors for add, reorder and playback',
      (tester) async {
    await prepare([first]);
    await tester.pumpWidget(app(const MixedQueuePage(), dark: true));
    await tester.pumpAndSettle();
    Color? color(IconData icon) =>
        tester.widget<Icon>(find.byIcon(icon).first).color;
    expect(color(CupertinoIcons.plus_circle), darkTheme.accentColor);
    expect(
        color(CupertinoIcons.line_horizontal_3), darkTheme.secondaryTextColor);
    expect(color(CupertinoIcons.minus_circle), darkTheme.destructiveColor);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(color(CupertinoIcons.speaker_2_fill), darkTheme.accentColor);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('errors and stale EOF cannot start the next mixed item',
      (tester) async {
    mockSpeech(tester);
    await controller().playMixed(await prepare([first, article]));
    player.emit(PlaybackStatus.error);
    player.emit(PlaybackStatus.playing);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(container.read(mixedPlaybackProvider)?.failed, isTrue);
    expect(
        container.read(podcastControllerProvider).status, PlaybackStatus.error);
    expect(player.starts, hasLength(1));
    expect(spoken, isEmpty);
  });

  testWidgets(
      'ordinary playback of the same episode takes ownership of its queue',
      (tester) async {
    mockSpeech(tester);
    await controller().playMixed(await prepare([second, article]));
    await controller().playEpisode(episode: (await EpisodeQueue(null).next())!);
    await tester.pumpAndSettle();
    expect(container.read(mixedPlaybackProvider), isNull);
    expect((await EpisodeQueue(null).entries()).single.id, first.id);
    player.emit(PlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'First');
    expect(spoken, isEmpty);
    await controller().stop();
    await tester.pumpAndSettle();
  });

  for (final reason in ['stop', 'switch', 'ordinary playback']) {
    testWidgets(
        'mixed narration $reason cancels continuation even if speech finishes late',
        (tester) async {
      mockSpeech(tester);
      final run = controller().playMixed(await prepare([article, first]));
      await tester.pumpAndSettle();
      expect(spoken, ['Story']);
      switch (reason) {
        case 'stop':
          await controller().stop();
        case 'switch':
          await container.read(accountSwitchProvider.notifier).switchAccount(2);
        case 'ordinary playback':
          await controller()
              .playEpisode(episode: (await EpisodeQueue(null).next())!);
      }
      speech.complete(1);
      await run;
      await tester.pumpAndSettle();
      expect(container.read(narrationProvider), isNull);
      expect(container.read(mixedPlaybackProvider), isNull);
      if (reason == 'ordinary playback') {
        expect(player.currentState.episodeTitle, 'Second');
        expect(player.starts, hasLength(1));
        player.emit(PlaybackStatus.completed);
        await tester.pumpAndSettle();
        expect(player.currentState.episodeTitle, 'First');
        await controller().stop();
        await tester.pumpAndSettle();
      } else {
        expect(player.starts, isEmpty);
      }
    });
  }

  testWidgets(
      'both source pages open the mix and editing never starts playback',
      (tester) async {
    await tester.pumpWidget(app(const NarrationQueuePage()));
    await tester.pumpAndSettle();
    expect(find.byType(MixedQueueButton), findsOneWidget);
    await tester.pumpWidget(app(const QueuePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MixedQueueButton));
    await tester.pumpAndSettle();
    expect(find.text('Mixed queue'), findsOneWidget);
    expect(find.text('Private'), findsNothing);
    for (final title in ['Story', 'First']) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    expect((await queue.load()).items, [article, first]);
    final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(CupertinoIcons.line_horizontal_3).first));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 16));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect((await queue.load()).items, [first, article]);
    await tester.tap(find.byIcon(CupertinoIcons.minus_circle).last);
    await tester.pumpAndSettle();
    expect((await queue.load()).items, [first]);
    expect(player.starts, isEmpty);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(player.currentState.episodeTitle, 'First');
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(container.read(mixedPlaybackProvider), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
