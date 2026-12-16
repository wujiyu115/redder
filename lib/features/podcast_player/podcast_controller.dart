import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/podcast_chapters.dart';
import 'episode_queue.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/providers/account_provider.dart';
import 'listening_progress.dart';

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
  StreamSubscription<PodcastPlayerState>? _stateSubscription;
  Timer? _ticker;
  ({int id, int? account, String url})? _episode;
  int _generation = 0;
  bool _started = false;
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
    _service = _ref.read(podcastServiceProvider);
    WidgetsBinding.instance.addObserver(this);
    _ref.listen(accountSwitchProvider, (_, account) {
      if (_episode != null && account != _episode!.account) unawaited(stop());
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
      if (state.isPlaying) {
        if (!_started && _episode != null) {
          _started = true;
          unawaited(_removeStarted(_episode!.id, _episode!.account));
        }
        _ticker ??= Timer.periodic(const Duration(milliseconds: 250), (timer) {
          state = _service.currentState;
          if (_chapterEnd != null && state.position >= _chapterEnd!) {
            _sleepNow();
          }
          if (timer.tick % 20 == 0) unawaited(_save());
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
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _sleepTimer?.cancel();
    _stateSubscription?.cancel();
    super.dispose();
  }

  /// Plays a podcast episode.
  Future<void> playEpisode({
    required FeedItem episode,
    String? feedTitle,
    List<PodcastChapter>? chapters,
    Duration? startPosition,
  }) async {
    final audioUrl = episode.audioUrl;
    if (audioUrl == null || audioUrl.isEmpty) return;
    final generation = ++_generation;
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted || generation != _generation || episode.accountId != account) {
      return;
    }
    if (_episode?.id == episode.id && state.isActive) {
      if (startPosition != null) await seekTo(startPosition);
      if (mounted && generation == _generation && !state.isPlaying) {
        await resume();
      }
      return;
    }
    if (_episode != null) {
      setSleepTimer(null);
      await _save();
      if (!mounted || generation != _generation) return;
      _episode = null;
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
    try {
      saved = await _ref.read(episodeProgressProvider(episode.id).future);
    } catch (error) {
      const AppLogger('Podcast')
          .error('Cannot load listening progress', error: error);
    }
    if (!mounted ||
        generation != _generation ||
        _ref.read(accountSwitchProvider) != account) {
      return;
    }
    final resumeAt = startPosition ??
        (saved == null || saved.completed
            ? Duration.zero
            : Duration(milliseconds: saved.positionMs));
    await _service.play(
      audioUrl: audioUrl,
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

  /// Toggles play/pause.
  Future<void> togglePlayPause() async {
    await _service.togglePlayPause();
  }

  /// Resumes playback.
  Future<void> resume() async {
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
    await _service.seekTo(position);
  }

  /// Sets the playback speed.
  Future<void> setSpeed(double speed) async {
    await _service.setSpeed(speed);
  }

  /// Cycles to the next playback speed.
  Future<void> cycleSpeed() async {
    await _service.cycleSpeed();
  }

  /// Sets the volume.
  Future<void> setVolume(double volume) async {
    await _service.setVolume(volume);
  }

  /// Seeks to a specific chapter.
  Future<void> seekToChapter(int chapterIndex) async {
    await _service.seekToChapter(chapterIndex);
  }

  /// Stops playback.
  Future<void> stop() async {
    setSleepTimer(null);
    final generation = ++_generation;
    _ticker?.cancel();
    _ticker = null;
    await _save();
    if (!mounted || generation != _generation) return;
    _episode = null;
    state = const PodcastPlayerState();
    await _service.stop();
  }
}
