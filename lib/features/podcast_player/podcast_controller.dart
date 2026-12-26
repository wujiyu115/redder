import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import '../../shared/providers/settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/podcast_chapters.dart';
import '../article_detail/narration.dart';
import '../history/usage_meter.dart';
import '../source_list/home_layout.dart';
import '../excerpts/excerpts.dart';
import 'auto_downloads.dart';
import 'episode_queue.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/providers/account_provider.dart';
import 'listening_progress.dart';

import '../../data/services/episode_downloads.dart';
import '../../data/services/podcast_service.dart';

enum SleepMode { minutes, chapter, episode }

final sleepTimerProvider =
    StateProvider<({SleepMode mode, int minutes})?>((_) => null);

/// Provider for the podcast player controller.
///
/// This is a global provider since the podcast player persists
/// across navigation (mini player at bottom of screen).
final podcastControllerProvider =
    StateNotifierProvider<PodcastController, PodcastPlayerState>(
  (ref) => PodcastController(ref),
);

/// Controller for the podcast player.
///
/// Manages the podcast playback state and provides methods
/// for controlling playback. Listens to the PodcastService
/// state stream and updates the UI state accordingly.
class PodcastController extends StateNotifier<PodcastPlayerState>
    with WidgetsBindingObserver {
  final Ref _ref;
  late final PodcastService _service;
  late final UsageMeter _meter;
  StreamSubscription<PodcastPlayerState>? _stateSubscription;
  Timer? _ticker;
  ({int id, int? account, String url})? _episode;
  int _generation = 0;
  bool _started = false;
  int? _feedId;
  PodcastPreference? _prefs;
  bool _skipOutro = false;
  Duration? _rangeEnd;

  Future<PodcastPreference?> preferences(int feedId) {
    final db = AppDatabase.instance;
    return (db.select(db.podcastPreferences)
          ..where((p) => p.feedId.equals(feedId)))
        .getSingleOrNull();
  }

  Future<void> savePreferences(PodcastPreference prefs, int? account) async {
    final db = AppDatabase.instance;
    await db.transaction(() async {
      final feed = await (db.select(db.feeds)
            ..where((f) => f.id.equals(prefs.feedId)))
          .getSingleOrNull();
      if (!mounted ||
          feed == null ||
          feed.accountId != account ||
          _ref.read(accountSwitchProvider) != account) {
        return;
      }
      await db
          .into(db.podcastPreferences)
          .insertOnConflictUpdate(prefs.toCompanion(false));
    });
    if (mounted &&
        _ref.exists(autoDownloadsProvider) &&
        _ref.read(accountSwitchProvider) == account) {
      _ref.invalidate(autoDownloadsProvider);
    }
    if (mounted &&
        _episode?.account == account &&
        _feedId == prefs.feedId &&
        state.isActive) {
      _prefs = prefs;
      _skipOutro = prefs.outro > 0;
      if (_prefs == prefs) await _service.setShowSpeed(prefs.speed);
    }
  }

  Timer? _sleepTimer;
  Duration? _chapterEnd;

  void setSleepTimer(SleepMode? mode, {int minutes = 0}) {
    if (mode != null && !state.isActive) return;
    if (mode == SleepMode.minutes && minutes <= 0) return;
    if (mode == SleepMode.chapter && state.chapters.isEmpty) return;
    _sleepTimer?.cancel();
    _chapterEnd = null;
    if (mode == SleepMode.minutes) {
      _sleepTimer = Timer(Duration(minutes: minutes), _sleepNow);
    } else if (mode == SleepMode.chapter) {
      final position = state.position;
      for (final chapter in state.chapters) {
        if (chapter.startTime > position) {
          _chapterEnd = chapter.startTime;
          break;
        }
        if (chapter.endTime != null && chapter.endTime! > position) {
          _chapterEnd = chapter.endTime;
          break;
        }
      }
    }
    _ref.read(sleepTimerProvider.notifier).state =
        mode == null ? null : (mode: mode, minutes: minutes);
  }

  void _sleepNow() {
    setSleepTimer(null);
    if (state.isPlaying || state.status == PlaybackStatus.loading) {
      unawaited(pause());
    }
  }

  Future<void> _removeStarted(int id, int? account) async {
    try {
      await EpisodeQueue(account).remove(id);
      if (mounted) _ref.invalidate(episodeQueueProvider);
    } catch (error) {
      const AppLogger('Podcast')
          .error('Cannot remove started episode', error: error);
    }
  }

  Future<void> _advance() async {
    final finished = _episode;
    final generation = _generation;
    if (finished == null) return;
    try {
      final next = await EpisodeQueue(finished.account).next();
      if (!mounted ||
          generation != _generation ||
          next == null ||
          next.id == finished.id ||
          state.status != PlaybackStatus.completed) {
        return;
      }
      await playEpisode(
          episode: next,
          chapters: chaptersFromShowNotes(next.content ?? next.summary));
    } catch (error) {
      const AppLogger('Podcast').error('Unable to advance queue', error: error);
    }
  }

  PodcastController(this._ref) : super(const PodcastPlayerState()) {
    _meter = _ref.read(usageMeterProvider);
    _service = _ref.read(podcastServiceProvider);
    WidgetsBinding.instance.addObserver(this);
    _ref.listen(accountSwitchProvider, (_, account) {
      if (_episode != null && account != _episode!.account) {
        unawaited(_stop(dismiss: false));
      }
    });
    _listenToState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_save());
  }

  Future<void> _save() async {
    final episode = _episode;
    if (episode == null) return;
    final current = _service.currentState;
    final completed = current.status == PlaybackStatus.completed;
    if (current.audioUrl != episode.url || (!current.isActive && !completed)) {
      return;
    }
    if (!completed && current.position <= Duration.zero) return;
    try {
      await saveListeningProgress(
          EpisodeProgress(
            articleId: episode.id,
            positionMs: current.position.inMilliseconds,
            durationMs: current.duration.inMilliseconds,
            completed: completed,
            updatedMs: DateTime.now().millisecondsSinceEpoch,
          ),
          episode.account);
      if (mounted) {
        if (completed && _ref.exists(autoDownloadsProvider)) {
          _ref.invalidate(autoDownloadsProvider);
        }
        _ref.invalidate(episodeProgressProvider(episode.id));
        _ref.invalidate(continueListeningProvider);
      }
    } catch (error) {
      const AppLogger('Podcast')
          .error('Cannot save listening progress', error: error);
    }
  }

  void _listenToState() {
    _stateSubscription = _service.stateStream.listen((playerState) {
      if (!mounted || playerState.audioUrl != _episode?.url) return;
      final previous = state.status;
      final playing = state.isPlaying;
      state = playerState;
      if (state.isPlaying && _episode != null && _feedId != null) {
        _meter.start(this, _episode!.account, _feedId!, listening: true);
      } else {
        unawaited(_meter.stop(this));
      }
      if (state.isPlaying) {
        if (!_started && _episode != null) {
          _started = true;
          unawaited(_removeStarted(_episode!.id, _episode!.account));
        }
        _ticker ??= Timer.periodic(const Duration(milliseconds: 250), (timer) {
          state = _service.currentState;
          if (_rangeEnd != null && state.position >= _rangeEnd!) {
            _rangeEnd = null;
            unawaited(pause());
          } else if (_chapterEnd != null && state.position >= _chapterEnd!) {
            _sleepNow();
          } else if (_skipOutro && state.duration > Duration.zero) {
            final outro = Duration(seconds: _prefs!.outro);
            if (state.duration > outro && state.remaining <= outro) {
              _skipOutro = false;
              unawaited(_service.seekTo(state.duration));
            }
          }
          if (timer.tick % 20 == 0) {
            unawaited(_meter.stop(this, resume: state.isPlaying));
            unawaited(_save());
          }
        });
      } else {
        _ticker?.cancel();
        _ticker = null;
        if ((playing && state.status == PlaybackStatus.paused) ||
            state.status == PlaybackStatus.completed) {
          unawaited(_save());
        }
        if (state.status == PlaybackStatus.completed &&
            previous != PlaybackStatus.completed) {
          if (_ref.read(sleepTimerProvider) != null) {
            setSleepTimer(null);
            final generation = _generation;
            scheduleMicrotask(() {
              if (mounted &&
                  generation == _generation &&
                  state.status == PlaybackStatus.completed) {
                unawaited(pause());
              }
            });
          } else {
            unawaited(_advance());
          }
        }
      }
    });
  }

  @override
  void dispose() {
    unawaited(_meter.stop(this));
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _sleepTimer?.cancel();
    _stateSubscription?.cancel();
    super.dispose();
  }

  Future<Excerpt?> bookmarkPosition() async {
    final episode = _episode;
    final player = _service.currentState;
    if (episode == null ||
        episode.account != _ref.read(accountSwitchProvider) ||
        !player.isActive ||
        player.audioUrl != episode.url) {
      return null;
    }
    final position = player.position;
    final chapter = player.chapters
        .where((c) =>
            c.startTime <= position &&
            (c.endTime == null || position < c.endTime!))
        .lastOrNull;
    final entry = await saveTimestamp(episode.id, episode.account, episode.url,
        position.inSeconds, chapter?.title ?? '');
    if (!mounted || episode.account != _ref.read(accountSwitchProvider)) {
      return null;
    }
    _ref.invalidate(excerptsProvider);
    return entry;
  }

  /// Plays a podcast episode.
  Future<void> playEpisode({
    required FeedItem episode,
    String? feedTitle,
    List<PodcastChapter>? chapters,
    Duration? startPosition,
    Duration? rangeEnd,
  }) async {
    final audioUrl = episode.audioUrl;
    if (audioUrl == null || audioUrl.isEmpty) return;
    final generation = ++_generation;
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted || generation != _generation || episode.accountId != account) {
      return;
    }
    if (_ref.exists(narrationProvider)) {
      await _ref.read(narrationProvider.notifier).stop();
      if (!mounted || generation != _generation) return;
    }
    if (_episode?.id == episode.id && state.isActive) {
      _rangeEnd = rangeEnd != null &&
              (startPosition == null || rangeEnd > startPosition)
          ? rangeEnd
          : null;
      if (startPosition != null) await seekTo(startPosition);
      if (mounted && generation == _generation && !state.isPlaying) {
        await resume();
      }
      return;
    }
    if (_episode != null) {
      unawaited(_meter.stop(this));
      setSleepTimer(null);
      await _save();
      if (!mounted || generation != _generation) return;
      _episode = null;
      _rangeEnd = null;
      _ticker?.cancel();
      _ticker = null;
      await _service.stop();
    }
    if (!mounted ||
        generation != _generation ||
        _ref.read(accountSwitchProvider) != account) {
      return;
    }
    _started = false;
    _episode = (id: episode.id, account: account, url: audioUrl);
    EpisodeProgress? saved;
    String? localPath;
    PodcastPreference? prefs;
    try {
      saved = await _ref.read(episodeProgressProvider(episode.id).future);
      prefs = await preferences(episode.feedId);
      if (!mounted || generation != _generation) return;
      localPath =
          (await _ref.read(episodeDownloadsProvider).localFile(episode))?.path;
    } catch (error) {
      const AppLogger('Podcast')
          .error('Cannot load listening progress', error: error);
    }
    if (!mounted ||
        generation != _generation ||
        _ref.read(accountSwitchProvider) != account) {
      return;
    }
    _prefs = prefs;
    _feedId = episode.feedId;
    final intro = prefs?.intro ?? 0;
    final duration = episode.audioDuration ?? 0;
    final freshStart =
        Duration(seconds: duration > 0 && intro >= duration ? 0 : intro);
    final resumeAt = startPosition ??
        (saved == null || saved.completed
            ? freshStart
            : Duration(
                milliseconds: (saved.positionMs - (prefs?.rewind ?? 0) * 1000)
                    .clamp(0, saved.positionMs)));
    _skipOutro = (prefs?.outro ?? 0) > 0 && startPosition == null;
    _rangeEnd = rangeEnd != null &&
            (startPosition == null || rangeEnd > startPosition)
        ? rangeEnd
        : null;
    await _service.play(
      showSpeed: prefs?.speed,
      audioUrl: audioUrl,
      localPath: localPath,
      episodeTitle: episode.title,
      feedTitle: feedTitle,
      artworkUrl: episode.imageUrl,
      chapters: chapters,
      startPosition: resumeAt,
    );
    if (mounted &&
        generation == _generation &&
        _service.currentState.status == PlaybackStatus.error) {
      state = _service.currentState;
    }
  }

  Future<void> pauseForNarration() async {
    ++_generation;
    if (_episode != null) await _service.pause();
  }

  /// Toggles play/pause.
  Future<void> togglePlayPause() async {
    if (_ref.exists(narrationProvider)) await _ref.read(narrationProvider.notifier).stop();
    if (!mounted) return;
    await _service.togglePlayPause();
  }

  /// Resumes playback.
  Future<void> resume() async {
    if (_ref.exists(narrationProvider)) await _ref.read(narrationProvider.notifier).stop();
    if (!mounted) return;
    await _service.resume();
  }

  /// Pauses playback.
  Future<void> pause() async {
    await _service.pause();
  }

  /// Skips backward 15 seconds.
  Future<void> skipBackward() async {
    await _service.skipBackward();
  }

  /// Skips forward 30 seconds.
  Future<void> skipForward() async {
    await _service.skipForward();
  }

  /// Seeks to a specific position.
  Future<void> seekTo(Duration position) async {
    _skipOutro = (_prefs?.outro ?? 0) > 0 &&
        position < state.duration - Duration(seconds: _prefs!.outro);
    await _service.seekTo(position);
  }

  /// Sets the playback speed.
  Future<void> setSpeed(double speed) async {
    await _service.setSpeed(speed);
  }

  /// Cycles to the next playback speed.
  Future<void> cycleSpeed() async {
    final prefs = _prefs;
    final episode = _episode;
    if (episode == null) return;
    const speeds = PodcastService.availableSpeeds;
    final next = speeds[(speeds.indexOf(state.speed) + 1) % speeds.length];
    if (prefs != null && prefs.speed != null) {
      await savePreferences(
          prefs.copyWith(speed: Value(next)), episode.account);
    } else {
      await _service.setSpeed(next);
      if (mounted && _episode == episode) {
        await _ref.read(settingsProvider.notifier).setPlaybackSpeed(next);
      }
    }
  }

  /// Sets the volume.
  Future<void> setVolume(double volume) async {
    await _service.setVolume(volume);
  }

  /// Seeks to a specific chapter.
  Future<void> seekToChapter(int chapterIndex) async {
    await _service.seekToChapter(chapterIndex);
  }

  /// Explicit stop dismisses the home shortcut, unlike a session interruption.
  Future<void> stop() => _stop(dismiss: true);

  Future<void> _stop({required bool dismiss}) async {
    unawaited(_meter.stop(this));
    setSleepTimer(null);
    _rangeEnd = null;
    final generation = ++_generation;
    _ticker?.cancel();
    _ticker = null;
    await _save();
    if (!mounted || generation != _generation) return;
    final episode = _episode;
    if (dismiss && episode != null) {
      try {
        await ResumeShortcut.listening.dismiss(episode.account);
        final layout = homeLayoutProvider(episode.account);
        if (mounted && _ref.exists(layout)) {
          // Refresh before removing the mini player so the shortcut cannot flash.
          _ref.invalidate(layout);
          await _ref.read(layout.future);
        }
      } catch (error) {
        const AppLogger('Podcast')
            .error('Cannot dismiss listening shortcut', error: error);
      }
      if (!mounted || generation != _generation) return;
    }
    _episode = null;
    state = const PodcastPlayerState();
    await _service.stop();
  }
}
