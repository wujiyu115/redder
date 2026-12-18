import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_edge_tts/flutter_edge_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/services/speech_cache.dart';
import 'speech_voice.dart';

/// Fetch the current sentence first. Two request lanes keep speculative work bounded.
class EdgeSpeech {
  final _buffer = <int, Future<Uint8List?>>{};
  final _requests = <FlutterEdgeTts>{};
  AudioPlayer? _player;
  Completer<Uint8List?>? _waiting;
  Duration _position = Duration.zero;
  int _session = 0;
  int _batch = 0;
  SpeechCache? _cache;
  final _files = <int, File>{};
  final _hits = <int>{};
  final _lanes = <int, Future<void>>{};
  int lookAhead = 2;

  void openArticle(int scope, int article) {
    _cache = SpeechCache(scope, article);
    lookAhead = 2;
  }

  void closeArticle() {
    unawaited(_cache?.trim());
    _cache = null;
  }

  static int windowFor(Duration latency) =>
      (2 + latency.inMilliseconds ~/ 500).clamp(2, 5);

  static Future<List<SpeechVoice>> voices() async {
    final client = FlutterEdgeTts(voice: SpeechVoice.xiaoxiao.name);
    try {
      final list = await client.getVoices().timeout(const Duration(seconds: 8));
      return [
        for (final v in list)
          if (SpeechVoice.supported(v.locale) &&
              RegExp(r'^[a-zA-Z0-9-]+Neural$').hasMatch(v.shortName))
            SpeechVoice(v.shortName, v.locale, v.gender.toLowerCase())
      ];
    } finally {
      await client.close();
    }
  }

  Future<Uint8List> synthesize(String text, SpeechVoice voice) async {
    final client = FlutterEdgeTts(
        voice: voice.name,
        voiceLocale: voice.locale,
        connectionTimeout: const Duration(seconds: 3));
    _requests.add(client);
    try {
      final result =
          await client.synthesize(text).timeout(const Duration(seconds: 5));
      return result.audioBytes;
    } finally {
      _requests.remove(client);
      unawaited(client.close());
    }
  }

  Future<Uint8List?> prepare(int index, String text, SpeechVoice voice) {
    _buffer.removeWhere((key, _) => key < index);
    _files.removeWhere((key, _) => key < index);
    _hits.removeWhere((key) => key < index);
    // Cancelling a socket during its handshake need not complete synthesize().
    final waiting = _waiting = Completer<Uint8List?>();
    preload(index, text, voice).then((bytes) {
      if (!waiting.isCompleted) waiting.complete(bytes);
    });
    return waiting.future
        .timeout(const Duration(seconds: 4), onTimeout: () => null);
  }

  Future<Uint8List?> preload(int index, String text, SpeechVoice voice) =>
      _buffer.putIfAbsent(index, () {
        final batch = _batch;
        final lane = index % 2;
        final previous = _lanes[lane];
        final result = _load(index, text, voice, batch, previous);
        _lanes[lane] = result.then<void>((_) {});
        return result;
      });

  Future<Uint8List?> _load(int index, String text, SpeechVoice voice, int batch,
      Future<void>? previous) async {
    if (index >= 0) {
      final file = await _cache?.file(voice.id, text);
      if (batch != _batch) return null;
      if (file != null) {
        _files[index] = file;
        try {
          final bytes = await file.readAsBytes();
          if (batch != _batch) return null;
          if (bytes.isNotEmpty) {
            _hits.add(index);
            return bytes;
          }
        } on FileSystemException {
          // Not yet cached or removed by the OS.
        }
      }
    }
    if (previous != null) await previous;
    if (batch != _batch) return null;
    try {
      final timer = Stopwatch()..start();
      final bytes = await synthesize(text, voice);
      if (batch != _batch || bytes.isEmpty) return null;
      if (index >= 0) lookAhead = windowFor(timer.elapsed);
      return bytes;
    } catch (_) {
      // A failed speculative request is handled only if playback reaches it.
      return null;
    }
  }

  Future<void> playedSentence(int index, Uint8List bytes, bool success) async {
    final file = _files.remove(index);
    if (file == null) return;
    if (_hits.remove(index)) {
      if (!success) {
        try {
          await file.delete();
        } on FileSystemException {
          // Concurrent eviction.
        }
      }
    } else if (success) {
      await _cache?.write(file, bytes);
    }
  }

  Future<bool> play(Uint8List bytes, double speed) async {
    final session = _session;
    final dir = await (await getTemporaryDirectory()).createTemp('reeder-tts-');
    try {
      final file = await File('${dir.path}/sentence.mp3').writeAsBytes(bytes);
      if (session != _session) return false;
      final player = _player ??= AudioPlayer();
      if (player.playing) await player.pause();
      if (session != _session) return false;
      await player.setFilePath(file.path, initialPosition: _position);
      if (session != _session) return false;
      await player.setSpeed(speed);
      if (session != _session) return false;
      await player.play();
      if (session != _session) return false;
      _position = Duration.zero;
      return player.processingState == ProcessingState.completed;
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<void> stop({bool keepPosition = false}) async {
    _session++;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(null);
    final player = _player;
    _player = null;
    if (keepPosition) {
      _position = player?.position ?? _position;
    } else {
      _position = Duration.zero;
      _batch++;
      _buffer.clear();
      _files.clear();
      _hits.clear();
      _lanes.clear();
      for (final request in _requests.toList()) {
        unawaited(request.close());
      }
    }
    await player?.dispose();
  }
}
