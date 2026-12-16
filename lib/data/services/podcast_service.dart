import 'dart:io';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart' show PodcastPreference;
import 'package:just_audio/just_audio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/providers/settings_provider.dart';

/// Provider for the podcast service singleton.
///
/// Injects settings read-through callbacks so playback speed and skip
/// durations track the persisted settings (updated live when the user
/// changes them in Settings).
final podcastServiceProvider = Provider<PodcastService>((ref) {
  final service = PodcastService(
    getPlaybackSpeed: () => ref.read(playbackSpeedProvider),
    getSkipForwardSeconds: () => ref.read(skipForwardSecondsProvider),
    getSkipBackwardSeconds: () => ref.read(skipBackwardSecondsProvider),
  );
  ref.onDispose(() => service.dispose());
  return service;
});

/// Represents a chapter marker in a podcast episode.
class PodcastChapter {
  /// Chapter title.
  final String title;

  /// Start time of the chapter.
  final Duration startTime;

  /// Optional end time of the chapter.
  final Duration? endTime;

  /// Optional chapter image URL.
  final String? imageUrl;

  const PodcastChapter({
    required this.title,
    required this.startTime,
    this.endTime,
    this.imageUrl,
  });
}

/// Represents the current playback state.
enum PlaybackStatus {
  /// No audio loaded.
  idle,

  /// Audio is loading/buffering.
  loading,

  /// Audio is playing.
  playing,

  /// Audio is paused.
  paused,

  /// Playback completed.
  completed,

  /// An error occurred.
  error,
}

/// Current state of the podcast player.
class PodcastPlayerState {
  /// Current playback status.
  final PlaybackStatus status;

  /// Currently playing episode title.
  final String? episodeTitle;

  /// Currently playing feed title.
  final String? feedTitle;

  /// Episode artwork URL.
  final String? artworkUrl;

  /// Audio URL being played.
  final String? audioUrl;

  /// Current playback position.
  final Duration position;

  /// Total duration of the episode.
  final Duration duration;

  /// Buffered position.
  final Duration bufferedPosition;

  /// Current playback speed.
  final double speed;

  /// Current volume (0.0 to 1.0).
  final double volume;

  /// Parsed chapter markers.
  final List<PodcastChapter> chapters;

  /// Current chapter index.
  final int? currentChapterIndex;

  /// Error message if status is error.
  final String? errorMessage;

  const PodcastPlayerState({
    this.status = PlaybackStatus.idle,
    this.episodeTitle,
    this.feedTitle,
    this.artworkUrl,
    this.audioUrl,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.speed = 1.0,
    this.volume = 1.0,
    this.chapters = const [],
    this.currentChapterIndex,
    this.errorMessage,
  });

  /// Whether audio is currently playing.
  bool get isPlaying => status == PlaybackStatus.playing;

  /// Whether audio is loaded (playing or paused).
  bool get isActive =>
      status == PlaybackStatus.playing || status == PlaybackStatus.paused;

  /// Keep the player mounted during initial loading and seek buffering.
  bool get hasEpisode =>
      isActive || (status == PlaybackStatus.loading && audioUrl != null);

  /// Progress as a value between 0.0 and 1.0.
  double get progress {
    if (duration.inMilliseconds == 0) return 0.0;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  /// Remaining time.
  Duration get remaining => duration - position;

  PodcastPlayerState copyWith({
    PlaybackStatus? status,
    String? episodeTitle,
    String? feedTitle,
    String? artworkUrl,
    String? audioUrl,
    Duration? position,
    Duration? duration,
    Duration? bufferedPosition,
    double? speed,
    double? volume,
    List<PodcastChapter>? chapters,
    int? currentChapterIndex,
    String? errorMessage,
  }) {
    return PodcastPlayerState(
      status: status ?? this.status,
      episodeTitle: episodeTitle ?? this.episodeTitle,
      feedTitle: feedTitle ?? this.feedTitle,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      audioUrl: audioUrl ?? this.audioUrl,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      chapters: chapters ?? this.chapters,
      currentChapterIndex: currentChapterIndex ?? this.currentChapterIndex,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Service for managing podcast audio playback.
///
/// Wraps `just_audio` to provide:
/// - Play/pause/seek controls
/// - 15s rewind / 30s fast-forward
/// - Playback speed control (0.5x - 3.0x)
/// - Volume control
/// - Chapter marker parsing
/// - Position/duration/buffered streams
class PodcastService {
  final AudioPlayer _player = AudioPlayer();
  static const _effects = MethodChannel('reeder/show_effects');
  static bool get canSkipSilence => Platform.isAndroid;
  static bool _unavailable = false;
  static Future<bool> supportsDynamics() async {
    if (!Platform.isAndroid || _unavailable) return false;
    try {
      return await _effects.invokeMethod<bool>('supported') == true;
    } on Exception {
      return false;
    }
  }

  bool _attached = false;
  Future<void> setShowEffects(PodcastPreference? prefs) async {
    if (!Platform.isAndroid) return;
    final generation = _generation;
    final skip = prefs?.skipSilence ?? false;
    if (skip != _player.skipSilenceEnabled) {
      try {
        await _player.setSkipSilenceEnabled(skip);
      } on Exception {
        // Playback can continue on decoders without silence skipping.
      }
    }
    if (generation != _generation) return;
    final voice = prefs?.enhanceVoice ?? false;
    final level = prefs?.levelVolume ?? false;
    if (!_attached && (!voice && !level || _unavailable)) return;
    try {
      _attached = voice || level;
      await _effects.invokeMethod<void>('apply', {
        'session': _player.androidAudioSessionId, 'voice': voice, 'level': level,
      });
    } on Exception {
      _attached = false;
      _unavailable = true;
    }
  }

  /// Live-reads the persisted playback speed, applied at play/resume start.
  double? _showSpeed;
  final double Function()? _getPlaybackSpeed;

  /// Live-reads the persisted skip-forward seconds.
  final int Function()? _getSkipForwardSeconds;

  /// Live-reads the persisted skip-backward seconds.
  final int Function()? _getSkipBackwardSeconds;

  PodcastPlayerState _state = const PodcastPlayerState();

  /// Creates the service. Injects settings read-through callbacks so the
  /// player respects the persisted playback speed and skip durations.
  PodcastService({
    double Function()? getPlaybackSpeed,
    int Function()? getSkipForwardSeconds,
    int Function()? getSkipBackwardSeconds,
  })  : _getPlaybackSpeed = getPlaybackSpeed,
        _getSkipForwardSeconds = getSkipForwardSeconds,
        _getSkipBackwardSeconds = getSkipBackwardSeconds;

  /// Stream of player state updates.
  Stream<PodcastPlayerState> get stateStream => _createStateStream();

  /// Current player state.
  PodcastPlayerState get currentState => _state.copyWith(
        position: _player.position,
        duration: _player.duration ?? _state.duration,
        bufferedPosition: _player.bufferedPosition,
        currentChapterIndex: _getCurrentChapterIndex(),
      );
  int _generation = 0;

  /// Available playback speeds.
  static const List<double> availableSpeeds = [
    0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0,
  ];

  /// Creates a combined stream of all player state changes.
  Stream<PodcastPlayerState> _createStateStream() async* {
    // Listen to player state changes
    await for (final playerState in _player.playerStateStream) {
      PlaybackStatus status;
      switch (playerState.processingState) {
        case ProcessingState.idle:
          status = PlaybackStatus.idle;
          break;
        case ProcessingState.loading:
        case ProcessingState.buffering:
          status = PlaybackStatus.loading;
          break;
        case ProcessingState.ready:
          status = playerState.playing
              ? PlaybackStatus.playing
              : PlaybackStatus.paused;
          break;
        case ProcessingState.completed:
          status = PlaybackStatus.completed;
          break;
      }

      _state = _state.copyWith(
        status: status,
        position: _player.position,
        duration: _player.duration ?? _state.duration,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        volume: _player.volume,
        currentChapterIndex: _getCurrentChapterIndex(),
      );

      yield _state;
    }
  }

  /// Loads and plays an audio episode.
  Future<void> play({
    required String audioUrl,
    String? localPath,
    String? episodeTitle,
    String? feedTitle,
    String? artworkUrl,
    List<PodcastChapter>? chapters,
    Duration? startPosition,
    double? showSpeed,
    PodcastPreference? effects,
  }) async {
    _showSpeed = showSpeed;
    final generation = ++_generation;
    try {
      _state = PodcastPlayerState(
        status: PlaybackStatus.loading,
        episodeTitle: episodeTitle,
        feedTitle: feedTitle,
        artworkUrl: artworkUrl,
        audioUrl: audioUrl,
        chapters: chapters ?? [],
        position: Duration.zero,
        duration: Duration.zero,
      );

      final duration = localPath == null
          ? await _player.setUrl(audioUrl, initialPosition: startPosition)
          : await _player.setFilePath(localPath, initialPosition: startPosition);
      if (generation != _generation) return;
      _state = _state.copyWith(duration: duration ?? Duration.zero);

      await setShowEffects(effects);
      if (generation != _generation) return;
      // Apply persisted playback speed before playback begins.
      final speed = _showSpeed ?? _getPlaybackSpeed?.call() ?? 1.0;
      await _player.setSpeed(speed.clamp(0.5, 3.0));
      if (generation != _generation) return;
      _state = _state.copyWith(speed: speed.clamp(0.5, 3.0));

      await _player.play();
    } catch (e) {
      if (generation != _generation) return;
      _state = _state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  /// Resumes playback.
  Future<void> resume() async {
    // Re-apply persisted playback speed in case it changed while paused.
    final speed = _showSpeed ?? _getPlaybackSpeed?.call() ?? 1.0;
    final clamped = speed.clamp(0.5, 3.0);
    if (clamped != _player.speed) {
      await _player.setSpeed(clamped);
      _state = _state.copyWith(speed: clamped);
    }
    await _player.play();
  }

  /// Pauses playback.
  Future<void> pause() async {
    ++_generation;
    await _player.pause();
  }

  /// Toggles play/pause.
  Future<void> togglePlayPause() async {
    if (_player.playing) {
      await pause();
    } else {
      await resume();
    }
  }

  /// Seeks to a specific position.
  Future<void> seekTo(Duration position) async {
    await _player.seek(position);
  }

  /// Seeks relative to current position.
  Future<void> seekRelative(Duration offset) async {
    final newPosition = _player.position + offset;
    final clamped = Duration(
      milliseconds: newPosition.inMilliseconds.clamp(
        0,
        (_player.duration ?? Duration.zero).inMilliseconds,
      ),
    );
    await _player.seek(clamped);
  }

  /// Skips backward by the persisted skip-backward duration (default 15s).
  Future<void> skipBackward() async {
    final seconds = _getSkipBackwardSeconds?.call() ?? 15;
    await seekRelative(Duration(seconds: -seconds));
  }

  /// Skips forward by the persisted skip-forward duration (default 30s).
  Future<void> skipForward() async {
    final seconds = _getSkipForwardSeconds?.call() ?? 30;
    await seekRelative(Duration(seconds: seconds));
  }

  Future<void> setShowSpeed(double? speed) async {
    _showSpeed = speed;
    await setSpeed(speed ?? _getPlaybackSpeed?.call() ?? 1.0);
  }

  /// Sets the playback speed.
  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 3.0);
    await _player.setSpeed(clamped);
    _state = _state.copyWith(speed: clamped);
  }

  /// Cycles to the next available speed.
  Future<void> cycleSpeed() async {
    final currentIndex = availableSpeeds.indexOf(_state.speed);
    final nextIndex = (currentIndex + 1) % availableSpeeds.length;
    await setSpeed(availableSpeeds[nextIndex]);
  }

  /// Sets the volume (0.0 to 1.0).
  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    await _player.setVolume(clamped);
    _state = _state.copyWith(volume: clamped);
  }

  /// Seeks to a specific chapter.
  Future<void> seekToChapter(int chapterIndex) async {
    if (chapterIndex >= 0 && chapterIndex < _state.chapters.length) {
      await seekTo(_state.chapters[chapterIndex].startTime);
    }
  }

  /// Stops playback and resets state.
  Future<void> stop() async {
    final generation = ++_generation;
    await setShowEffects(null);
    if (generation != _generation) return;
    await _player.stop();
    if (generation == _generation) _state = const PodcastPlayerState();
  }

  /// Gets the current chapter index based on position.
  int? _getCurrentChapterIndex() {
    if (_state.chapters.isEmpty) return null;

    final position = _player.position;
    for (int i = _state.chapters.length - 1; i >= 0; i--) {
      if (position >= _state.chapters[i].startTime) {
        return i;
      }
    }
    return 0;
  }

  /// Disposes the audio player.
  void dispose() {
    _player.dispose();
  }
}
