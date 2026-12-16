import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';
import '../../data/services/podcast_service.dart';
import 'podcast_controller.dart';

final systemPlaybackProvider = FutureProvider<void>((ref) async {
  if (!Platform.isAndroid && !Platform.isIOS) return;
  var disposed = false;
  ref.onDispose(() => disposed = true);
  try {
    final controller = ref.read(podcastControllerProvider.notifier);
    final handler = await AudioService.init(
      builder: () => PodcastAudioHandler(controller),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.reeder.reeder.playback',
        androidNotificationChannelName: 'Reeder',
        androidStopForegroundOnPause: false,
      ),
    );
    if (disposed) return;
    ref.listen(podcastControllerProvider, (_, state) => handler.publish(state),
        fireImmediately: true);
    // just_audio handles interruptions and headphone disconnects for this session.
    await (await AudioSession.instance)
        .configure(const AudioSessionConfiguration.speech());
  } catch (error) {
    const AppLogger('Podcast')
        .error('System media controls unavailable', error: error);
  }
});

class PodcastAudioHandler extends BaseAudioHandler {
  PodcastAudioHandler(this.controller);
  final PodcastController controller;
  String? _url;
  int _serial = 0;

  void publish(PodcastPlayerState state) {
    final url = state.audioUrl;
    if (url == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error ||
        state.status == PlaybackStatus.completed) {
      if (_url == null) return;
      _url = null;
      // A null item alone does not cancel an in-flight artwork download.
      mediaItem.add(const MediaItem(id: 'idle', title: ''));
      mediaItem.add(null);
      playbackState.add(PlaybackState());
      return;
    }
    final changed = _url != url;
    if (changed) {
      _url = url;
      _serial++;
    }
    final duration = state.duration > Duration.zero ? state.duration : null;
    final metadataChanged = changed || mediaItem.value?.duration != duration;
    if (metadataChanged) {
      final art = Uri.tryParse(state.artworkUrl ?? '');
      mediaItem.add(MediaItem(
        id: 'episode-$_serial',
        title: state.episodeTitle ?? '',
        artist: state.feedTitle,
        duration: duration,
        artUri: art != null && (art.isScheme('https') || art.isScheme('http'))
            ? art
            : null,
      ));
    }
    final previous = playbackState.value;
    final processing = state.status == PlaybackStatus.loading
        ? AudioProcessingState.buffering
        : AudioProcessingState.ready;
    if (!metadataChanged &&
        processing == previous.processingState &&
        previous.playing == state.isPlaying &&
        previous.speed == state.speed &&
        (state.position - previous.position).abs() <
            const Duration(milliseconds: 500)) {
      return;
    }
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.rewind,
        state.isPlaying ? MediaControl.pause : MediaControl.play,
        MediaControl.fastForward,
        MediaControl.stop
      ],
      androidCompactActionIndices: const [0, 1, 2],
      systemActions: const {MediaAction.seek},
      processingState: processing,
      playing: state.isPlaying,
      updatePosition: state.position,
      bufferedPosition: state.bufferedPosition,
      speed: state.speed,
    ));
  }

  @override
  Future<void> play() async {
    if (_url != null && !playbackState.value.playing) await controller.resume();
  }

  @override
  Future<void> pause() => controller.pause();
  @override
  Future<void> stop() => controller.stop();
  @override
  Future<void> rewind() => controller.skipBackward();
  @override
  Future<void> fastForward() => controller.skipForward();
  @override
  Future<void> skipToPrevious() => rewind();
  @override
  Future<void> skipToNext() => fastForward();
  @override
  Future<void> seek(Duration position) => controller.seekTo(position);
}
