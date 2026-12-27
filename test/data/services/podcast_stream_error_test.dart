import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:reeder/data/services/podcast_service.dart';

class _Player extends Fake implements AudioPlayer {
  final events = StreamController<PlaybackEvent>.broadcast();
  final states = StreamController<PlayerState>.broadcast();

  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;
  @override
  Stream<PlayerState> get playerStateStream => states.stream;
  @override
  Duration get position => const Duration(seconds: 9);
  @override
  Duration get bufferedPosition => position;
  @override
  Duration get duration => const Duration(minutes: 4);
  @override
  double get speed => 1;
  @override
  double get volume => 1;
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<Duration?> setUrl(String url,
          {Map<String, String>? headers,
          Duration? initialPosition,
          bool preload = true,
          dynamic tag}) async =>
      duration;
  @override
  Future<void> play() async =>
      states.add(PlayerState(true, ProcessingState.ready));
}

void main() {
  test('mid-stream player error wins over late EOF, next episode can play',
      () async {
    final player = _Player();
    final service = PodcastService(player: player);
    final received = <PodcastPlayerState>[];
    final sub = service.stateStream.listen(received.add);
    await service.play(audioUrl: 'https://example.test/a');
    await pumpEventQueue();
    player.events.addError(StateError('decoder unavailable'));
    await pumpEventQueue();
    player.states.add(PlayerState(false, ProcessingState.completed));
    await pumpEventQueue();
    expect(received.map((s) => s.status),
        [PlaybackStatus.playing, PlaybackStatus.error]);
    expect(service.currentState.status, PlaybackStatus.error);
    await service.play(audioUrl: 'https://example.test/b');
    await pumpEventQueue();
    expect(received.last.status, PlaybackStatus.playing);
    expect(received.last.audioUrl, 'https://example.test/b');
    await sub.cancel();
    expect(player.events.hasListener, isFalse);
    expect(player.states.hasListener, isFalse);
    await player.events.close();
    await player.states.close();
  });
}
