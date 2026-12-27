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
import 'mixed_queue.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/providers/account_provider.dart';
import 'listening_progress.dart';

import '../../data/services/episode_downloads.dart';
import '../../data/services/podcast_chapter_service.dart';
import '../../data/services/podcast_service.dart';

final mixedPlaybackProvider = StateProvider<MixedPlayback?>((_) => null);

class MixedPlayback {
  const MixedPlayback(this.account, this.items, this.index,
      {this.failed = false});
  final int? account;
  final List<MixedItem> items;
  final int index;
  final bool failed;
  MixedItem get current => items[index];
}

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
  ({int id, int? account, String url, int? mixedGeneration})? _episode;
  int _generation = 0;
  bool _started = false;
  int? _feedId;
  PodcastPreference? _prefs;
  bool _skipOutro = false;
  Duration? _rangeEnd;
  List<PodcastChapter> _chapterSelection = const [];
  List<PodcastChapter> _remoteChapters = const [];
  bool _partialEnded = false;
  bool get _isPartial =>
      _rangeEnd != null || _chapterSelection.isNotEmpty || _partialEnded;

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
    _cancelMixed();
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
    if (finished == null || _ref.read(mixedPlaybackProvider) != null) return;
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
          chapters: chaptersFromEpisode(next.content, summary: next.summary));
    } catch (error) {
      const AppLogger('Podcast').error('Unable to advance queue', error: error);
    }
  }

  PodcastController(this._ref) : super(const PodcastPlayerState()) {
    _meter = _ref.read(usageMeterProvider);
    _service = _ref.read(podcastServiceProvider);
    WidgetsBinding.instance.addObserver(this);
    _ref.listen(accountSwitchProvider, (_, account) {
      _cancelMixed();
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
    final finished = current.status == PlaybackStatus.completed;
    final completed = finished && !_isPartial;
    if (current.audioUrl != episode.url || (!current.isActive && !finished)) {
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

  PodcastPlayerState _withChapters(PodcastPlayerState player) {
    final chapters = _remoteChapters;
    return player.copyWith(
      selectedChapters: state.selectedChapters,
      chapters: chapters.isEmpty ? null : chapters,
      currentChapterIndex: chapters.isEmpty
          ? null
          : chapters
              .lastIndexWhere((c) => c.startTime <= player.position)
              .clamp(0, chapters.length - 1),
    );
  }

  Future<void> _loadChapters(FeedItem episode, int generation) async {
    final chapters =
        await _ref.read(podcastChapterServiceProvider).load(episode);
    // A late response must not reinterpret selections made on the local list.
    if (!mounted ||
        generation != _generation ||
        chapters.isEmpty ||
        _ref.read(accountSwitchProvider) != episode.accountId ||
        state.selectedChapters.isNotEmpty ||
        _chapterSelection.isNotEmpty) {
      return;
    }
    _remoteChapters = chapters;
    if (state.audioUrl == episode.audioUrl) state = _withChapters(state);
  }

  void _listenToState() {
    _stateSubscription = _service.stateStream.listen((playerState) {
      if (!mounted || playerState.audioUrl != _episode?.url) return;
      final previous = state.status;
      // A failed mixed episode can still emit queued player events.
      if (_episode?.mixedGeneration != null &&
          previous == PlaybackStatus.error) {
        return;
      }
      final playing = state.isPlaying;
      state = _withChapters(playerState);
      if (state.isPlaying && _episode != null && _feedId != null) {
        _meter.start(this, _episode!.account, _feedId!, listening: true);
      } else {
        unawaited(_meter.stop(this));
      }
      if (state.isPlaying) {
        if (!_started && _episode != null) {
          _started = true;
          if (_episode!.mixedGeneration == null) {
            unawaited(_removeStarted(_episode!.id, _episode!.account));
          }
        }
        _ticker ??= Timer.periodic(const Duration(milliseconds: 250), (timer) {
          state = _withChapters(_service.currentState);
          if (_chapterEnd != null && state.position >= _chapterEnd!) {
            _sleepNow();
          } else if (_chapterSelection.isNotEmpty) {
            _enforceChapterSelection();
          } else if (_rangeEnd != null && state.position >= _rangeEnd!) {
            _partialEnded = true;
            _rangeEnd = null;
            unawaited(pause());
          } else if (!_isPartial && _skipOutro && state.duration > Duration.zero) {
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
        if (state.status == PlaybackStatus.error &&
            _episode?.mixedGeneration == _generation) {
          _failMixed();
        }
        if (state.status == PlaybackStatus.completed && _isPartial) {
          // The player can repeat EOF before the next stop or episode change.
          _partialEnded = true;
          _rangeEnd = null;
          _chapterSelection = const [];
          state = state.copyWith(status: PlaybackStatus.paused);
          unawaited(_save());
        } else if ((playing && state.status == PlaybackStatus.paused) ||
            state.status == PlaybackStatus.completed) {
          unawaited(_save());
        }
        if (state.status == PlaybackStatus.completed &&
            previous != PlaybackStatus.completed) {
          if (_ref.read(sleepTimerProvider) != null) {
            _cancelMixed();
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
            // Keep ownership even after cancellation: repeated EOF must never
            // fall through to the ordinary episode queue.
            final mixed = _episode?.mixedGeneration;
            if (mixed == null) {
              unawaited(_advance());
            } else if (mixed == _generation) {
              if (_started) {
                _advanceMixed();
              } else {
                _failMixed();
              }
            }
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
    final player = _withChapters(_service.currentState);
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

  void _cancelMixed() {
    _ref.read(mixedPlaybackProvider.notifier).state = null;
  }

  void _failMixed() {
    final playback = _ref.read(mixedPlaybackProvider.notifier);
    final run = playback.state;
    if (run != null && !run.failed) {
      ++_generation;
      playback.state =
          MixedPlayback(run.account, run.items, run.index, failed: true);
    }
  }

  Future<void> playMixed(MixedQueueData queue) async {
    if (queue.items.isEmpty ||
        queue.account != _ref.read(accountSwitchProvider)) {
      return;
    }
    await _playMixedItem(
        MixedPlayback(queue.account, List.unmodifiable(queue.items), 0));
  }

  void _advanceMixed() {
    final run = _ref.read(mixedPlaybackProvider);
    if (run == null || run.failed) return;
    if (run.index + 1 == run.items.length) {
      _cancelMixed();
      return;
    }
    unawaited(
        _playMixedItem(MixedPlayback(run.account, run.items, run.index + 1)));
  }

  Future<void> _playMixedItem(MixedPlayback run) async {
    if (run.account != _ref.read(accountSwitchProvider)) return;
    final playback = _ref.read(mixedPlaybackProvider.notifier);
    playback.state = run;
    bool current() =>
        mounted &&
        playback.state == run &&
        _ref.read(accountSwitchProvider) == run.account;
    try {
      // Interrupt normal playback (including a pending ordinary queue advance)
      // before preparing either kind of item.
      if (_episode == null) {
        ++_generation;
      } else {
        await _stop(dismiss: false);
      }
      if (!current()) return;
      if (_ref.exists(narrationProvider)) {
        await _ref.read(narrationProvider.notifier).stop();
        if (!current()) return;
      }
      final db = AppDatabase.instance;
      final item = run.current;
      final row = await (db.select(db.feedItems)
            ..where((a) => a.id.equals(item.id)))
          .getSingleOrNull();
      if (!current()) return;
      if (_ref.exists(narrationProvider) &&
          _ref.read(narrationProvider) != null) {
        _cancelMixed();
        return;
      }
      if (row == null || row.accountId != run.account) {
        throw StateError('Missing mixed queue item');
      }
      if (item.kind == MixedKind.episode) {
        if (row.audioUrl?.isNotEmpty != true) throw StateError('Missing audio');
        await _startEpisode(episode: row, generation: _generation, mixed: true);
        return;
      }
      var completed = false;
      final content = row.content?.trim().isNotEmpty == true
          ? row.content!
          : row.summary ?? '';
      final ok = await _ref.read(narrationProvider.notifier).read(
          row.id, content, () async {},
          scope: run.account ?? 0, onCompleted: () => completed = true);
      if (!current()) return;
      if (!ok) throw StateError('Narration unavailable');
      if (completed) {
        _advanceMixed();
      } else {
        _cancelMixed();
      }
    } catch (error) {
      if (current()) {
        const AppLogger('Podcast')
            .error('Cannot play mixed queue', error: error);
        _failMixed();
      }
    }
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
    final pending = _generation;
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted ||
        pending != _generation ||
        episode.accountId != account ||
        _ref.read(accountSwitchProvider) != account) {
      return;
    }
    final generation = ++_generation;
    _cancelMixed();
    if (_ref.exists(narrationProvider)) {
      await _ref.read(narrationProvider.notifier).stop();
      if (!mounted || generation != _generation) return;
    }
    await _startEpisode(
        episode: episode,
        generation: generation,
        feedTitle: feedTitle,
        chapters: chapters,
        startPosition: startPosition,
        rangeEnd: rangeEnd);
  }

  Future<void> _startEpisode({
    required FeedItem episode,
    required int generation,
    String? feedTitle,
    List<PodcastChapter>? chapters,
    Duration? startPosition,
    Duration? rangeEnd,
    bool mixed = false,
  }) async {
    final audioUrl = episode.audioUrl!;
    final account = episode.accountId;
    if (_episode?.id == episode.id &&
        _episode?.mixedGeneration == null &&
        state.isActive) {
      _partialEnded = false;
      _chapterSelection = const [];
      if (state.selectedChapters.isNotEmpty) {
        state = state.copyWith(selectedChapters: const <int>{});
      }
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
      _chapterSelection = const [];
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
    _partialEnded = false;
    _episode = (
      id: episode.id,
      account: account,
      url: audioUrl,
      mixedGeneration: mixed ? generation : null
    );
    _remoteChapters = const [];
    _chapterSelection = const [];
    if (state.selectedChapters.isNotEmpty) {
      state = state.copyWith(selectedChapters: const <int>{});
    }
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
    // Partial playback can save an unfinished position at the very end.
    final durationMs =
        (saved?.durationMs ?? 0) > 0 ? saved!.durationMs : duration * 1000;
    final atEnd =
        mixed && durationMs > 0 && (saved?.positionMs ?? 0) >= durationMs;
    final resumeAt = startPosition ??
        (saved == null || saved.completed || atEnd
            ? freshStart
            : Duration(
                milliseconds: (saved.positionMs - (prefs?.rewind ?? 0) * 1000)
                    .clamp(0, saved.positionMs)));
    _skipOutro = (prefs?.outro ?? 0) > 0 && startPosition == null;
    _rangeEnd = rangeEnd != null &&
            (startPosition == null || rangeEnd > startPosition)
        ? rangeEnd
        : null;
    final resolvedChapters = chapters == null || chapters.isEmpty
        ? chaptersFromEpisode(episode.content, summary: episode.summary)
        : chapters;
    unawaited(_loadChapters(episode, generation));
    await _service.play(
      showSpeed: prefs?.speed,
      audioUrl: audioUrl,
      localPath: localPath,
      episodeTitle: episode.title,
      feedTitle: feedTitle,
      artworkUrl: episode.imageUrl,
      chapters: resolvedChapters,
      startPosition: resumeAt,
    );
    if (mounted &&
        generation == _generation &&
        _service.currentState.status == PlaybackStatus.error) {
      state = _service.currentState;
      if (mixed) throw StateError('Episode unavailable');
    }
  }

  Future<void> pauseForNarration() async {
    _cancelMixed();
    ++_generation;
    if (_episode != null) await _service.pause();
  }

  /// Toggles play/pause.
  Future<void> togglePlayPause() async {
    if (_ref.exists(narrationProvider)) await _ref.read(narrationProvider.notifier).stop();
    if (!mounted) return;
    if (!state.isPlaying) _partialEnded = false;
    await _service.togglePlayPause();
  }

  /// Resumes playback.
  Future<void> resume() async {
    if (_ref.exists(narrationProvider)) await _ref.read(narrationProvider.notifier).stop();
    if (!mounted) return;
    _partialEnded = false;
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
    _partialEnded = false;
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
    _partialEnded = false;
    if (chapterIndex >= 0 && chapterIndex < state.chapters.length) {
      await _service.seekTo(state.chapters[chapterIndex].startTime);
    }
  }

  /// Checks or unchecks a chapter for partial-chapter playback.
  void toggleChapterSelected(int index) {
    if (index < 0 || index >= state.chapters.length) return;
    final selected = {...state.selectedChapters};
    if (!selected.remove(index)) selected.add(index);
    state = state.copyWith(selectedChapters: selected);
  }

  /// Plays only the checked chapters and stops at the end of the last one.
  Future<void> playSelectedChapters() async {
    final chapters = state.chapters;
    final indexes = state.selectedChapters
        .where((i) => i >= 0 && i < chapters.length)
        .toList()
      ..sort();
    if (_episode == null || indexes.isEmpty || !state.isActive) return;
    _cancelMixed();
    _rangeEnd = null;
    _partialEnded = false;
    _chapterSelection = [
      for (final i in indexes)
        _withChapterEnd(
          chapters[i],
          i + 1 < chapters.length ? chapters[i + 1].startTime : null,
        ),
    ];
    await seekTo(_chapterSelection.first.startTime);
    if (mounted && !state.isPlaying) await resume();
  }

  PodcastChapter _withChapterEnd(PodcastChapter chapter, Duration? nextStart) {
    final end = chapter.endTime;
    return PodcastChapter(
      title: chapter.title,
      startTime: chapter.startTime,
      endTime: end != null && end > chapter.startTime ? end : nextStart,
      imageUrl: chapter.imageUrl,
    );
  }

  void _enforceChapterSelection() {
    final position = state.position;
    PodcastChapter? current;
    PodcastChapter? next;
    for (final chapter in _chapterSelection) {
      if (chapter.startTime <= position) {
        current = chapter;
      } else {
        next = chapter;
        break;
      }
    }
    if (current == null) {
      if (next != null) unawaited(_service.seekTo(next.startTime));
      return;
    }
    final end = current.endTime;
    if (end == null || position < end) return;
    if (next != null) {
      unawaited(_service.seekTo(next.startTime));
      return;
    }
    _partialEnded = true;
    _chapterSelection = const [];
    unawaited(pause());
  }

  /// Explicit stop dismisses the home shortcut, unlike a session interruption.
  Future<void> stop() async {
    final run = _ref.read(mixedPlaybackProvider);
    _cancelMixed();
    if (run?.current.kind == MixedKind.article &&
        _ref.exists(narrationProvider)) {
      await _ref.read(narrationProvider.notifier).stop();
      return;
    }
    await _stop(dismiss: true);
  }

  Future<void> _stop({required bool dismiss}) async {
    unawaited(_meter.stop(this));
    setSleepTimer(null);
    final generation = ++_generation;
    _ticker?.cancel();
    _ticker = null;
    await _save();
    if (!mounted || generation != _generation) return;
    _rangeEnd = null;
    _partialEnded = false;
    _chapterSelection = const [];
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
    _remoteChapters = const [];
    state = const PodcastPlayerState();
    await _service.stop();
  }
}
