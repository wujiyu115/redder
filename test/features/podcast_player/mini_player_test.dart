import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:reeder/shared/providers/theme_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/features/podcast_player/full_player_page.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/podcast_player/mini_player.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_slider.dart';

/// Fake that bypasses the real [PodcastController] constructor (which would
/// create a platform [AudioPlayer]). Uses `implements` + noSuchMethod so no
/// platform dependency is touched.
class _FakeController extends StateNotifier<PodcastPlayerState>
    implements PodcastController {
  _FakeController(super.state);

  void advance() =>
      state = state.copyWith(position: const Duration(seconds: 20));

  void emit(PlaybackStatus status) => state = state.copyWith(status: status);

  @override
  Future<void> seekTo(Duration position) async {
    state = state.copyWith(status: PlaybackStatus.loading, position: position);
  }

  int toggleCalls = 0;
  int stopCalls = 0;

  @override
  Future<void> togglePlayPause() async => toggleCalls++;

  @override
  Future<void> stop() async => stopCalls++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrap(ProviderContainer container, Widget child) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ReederTheme(
        data: lightTheme,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  ProviderContainer containerWith(_FakeController fake) {
    return ProviderContainer(
      overrides: [podcastControllerProvider.overrideWith((ref) => fake)],
    );
  }

  testWidgets('mini player opens the full player via the app router',
      (tester) async {
    await tester.runAsync(AppDatabase.initializeForTesting);
    addTearDown(AppDatabase.shutdown);
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.paused,
      episodeTitle: 'Episode One',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Episode One'));
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayerPage), findsOneWidget);
  });

  testWidgets('pause and seek buffering preserve the mounted player',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      audioUrl: 'https://example.org/episode.mp3',
      episodeTitle: 'Episode One',
      duration: Duration(hours: 1),
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final title = find.text('Episode One');
    final mini = tester.element(title);
    fake.emit(PlaybackStatus.loading);
    await tester.pump();
    expect(tester.element(title), same(mini));
    fake.emit(PlaybackStatus.playing);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();
    final full = tester.element(title);
    final empty = AppLocalizations.of(full)!.noEpisodePlaying;
    final slider = find.byType(ReederSlider).first;
    await tester.drag(slider, const Offset(90, 0));
    await tester.pump();
    expect(container.read(podcastControllerProvider).status,
        PlaybackStatus.loading);
    for (final status in [
      PlaybackStatus.loading,
      PlaybackStatus.paused,
      PlaybackStatus.loading,
      PlaybackStatus.playing
    ]) {
      fake.emit(status);
      await tester.pump();
      expect(find.text(empty), findsNothing);
      expect(tester.element(title), same(full));
      expect(slider, findsOneWidget);
    }
    fake.emit(PlaybackStatus.idle);
    await tester.pumpAndSettle();
    expect(find.text(empty), findsOneWidget);
  });

  for (final locale in ['zh', 'en']) {
    testWidgets(
        '$locale compact player isolates ticks, collapses and keeps playback across theme change',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      tester.platformDispatcher.localeTestValue = Locale(locale);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await AppDatabase.initializeForTesting();
      addTearDown(AppDatabase.shutdown);
      final fake = _FakeController(const PodcastPlayerState(
          status: PlaybackStatus.playing,
          episodeTitle: 'Episode One',
          feedTitle: 'Test Show',
          duration: Duration(hours: 1),
          currentChapterIndex: 0,
          chapters: [
            PodcastChapter(title: 'Interview', startTime: Duration.zero)
          ]));
      final container = ProviderContainer(overrides: [
        podcastControllerProvider.overrideWith((_) => fake),
        skipForwardSecondsProvider.overrideWithValue(45)
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container, child: const ReederApp()));
      await tester.pumpAndSettle();
      final title = tester.widget(find.text('Episode One'));
      fake.advance();
      await tester.pump();
      expect(tester.widget(find.text('Episode One')), same(title));
      await tester.tap(find.text('Episode One'));
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsNothing);
      expect(find.text('Interview'), findsOneWidget);
      expect(find.text('45'), findsOneWidget);
      expect(find.text('0:20'), findsOneWidget);
      container
          .read(themeModeProvider.notifier)
          .setThemeMode(ReederThemeMode.dark);
      await tester.pumpAndSettle();
      expect(find.byType(FullPlayerPage), findsOneWidget);
      await tester.drag(
          find.byIcon(CupertinoIcons.mic_fill), const Offset(0, 165));
      await tester.pumpAndSettle();
      expect(find.byType(FullPlayerPage), findsNothing);
      expect(find.byType(MiniPlayer), findsOneWidget);
      expect(fake.stopCalls, 0);
      expect(fake.toggleCalls, 0);
      expect(container.read(podcastControllerProvider).position,
          const Duration(seconds: 20));
    });
  }

  testWidgets('renders episode and feed title when active', (tester) async {
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      episodeTitle: 'Episode One',
      feedTitle: 'My Feed',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));

    expect(find.text('Episode One'), findsOneWidget);
    expect(find.text('My Feed'), findsOneWidget);
  });

  testWidgets('hidden (shrinks) when idle', (tester) async {
    final fake = _FakeController(const PodcastPlayerState());
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));

    expect(find.text('Episode One'), findsNothing);
    // Pause/play glyphs absent when not active.
    expect(find.byIcon(CupertinoIcons.pause_fill), findsNothing);
    expect(find.byIcon(CupertinoIcons.play_fill), findsNothing);
  });

  testWidgets('shows pause glyph while playing', (tester) async {
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      episodeTitle: 'E',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));
    expect(find.byIcon(CupertinoIcons.pause_fill), findsOneWidget);
  });

  testWidgets('shows play glyph while paused', (tester) async {
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.paused,
      episodeTitle: 'E',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));
    expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
  });

  testWidgets('tap play/pause calls controller', (tester) async {
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      episodeTitle: 'E',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));
    await tester.tap(find.byIcon(CupertinoIcons.pause_fill));
    await tester.pump();

    expect(fake.toggleCalls, 1);
  });

  testWidgets('tap close calls stop', (tester) async {
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      episodeTitle: 'E',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, const MiniPlayer()));
    await tester.tap(find.byIcon(CupertinoIcons.xmark));
    await tester.pump();

    expect(fake.stopCalls, 1);
  });

  testWidgets('tap body invokes onTap', (tester) async {
    var expanded = false;
    final fake = _FakeController(const PodcastPlayerState(
      status: PlaybackStatus.playing,
      episodeTitle: 'Episode One',
    ));
    final container = containerWith(fake);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _wrap(container, MiniPlayer(onTap: () => expanded = true)),
    );
    await tester.tap(find.text('Episode One'));
    await tester.pump();

    expect(expanded, isTrue);
  });
}
