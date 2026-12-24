import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:html/parser.dart' as html;

import '../../shared/providers/account_provider.dart';
import 'edge_speech.dart';
import 'narration_document.dart';
import 'speech_voice.dart';

final narrationProvider =
    StateNotifierProvider<Narration, NarrationState?>((ref) {
  final narration = Narration();
  ref.listen(accountSwitchProvider, (_, __) => unawaited(narration.stop()));
  return narration;
});

List<String> articleParagraphs(String source) {
  final body = html.parseFragment(source);
  for (final node in body.querySelectorAll(
      'script,style,noscript,template,[hidden],[aria-hidden="true"]')) {
    node.remove();
  }
  for (final block in body.querySelectorAll(
      'p,br,div,li,h1,h2,h3,h4,h5,h6,blockquote,section,article,pre,tr')) {
    block.append(html.parseFragment('\n'));
  }
  return (body.text ?? '')
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

class NarrationState {
  const NarrationState(this.id, this.document,
      {this.index = 0,
      this.paused = false,
      this.speed = 1,
      this.follow = true,
      this.voice});
  final int id;
  final NarrationDocument document;
  final int index;
  final bool paused;
  final double speed;
  final bool follow;
  final SpeechVoice? voice;

  NarrationState copyWith(
          {int? index,
          bool? paused,
          double? speed,
          bool? follow,
          SpeechVoice? voice}) =>
      NarrationState(id, document,
          index: index ?? this.index,
          paused: paused ?? this.paused,
          speed: speed ?? this.speed,
          follow: follow ?? this.follow,
          voice: voice ?? this.voice);
}

class Narration extends StateNotifier<NarrationState?> {
  Narration({EdgeSpeech? edge})
      : _edge = edge ?? EdgeSpeech(),
        super(null);
  final _tts = FlutterTts();
  final EdgeSpeech _edge;
  int _generation = 0;
  int _revision = 0;
  int _offset = 0;
  Future<void> _stopping = Future.value();
  Completer<int>? _interrupt;
  Completer<void>? _resume;
  bool missingMandarin = false;
  bool _preview = false;
  bool _fallback = false;
  String? _selected;
  double? _rate;
  VoicePreferences? _prefs;
  List<SpeechVoice> _local = [];

  Future<List<SpeechVoice>> systemVoices() async {
    try {
      final voices = await _tts.getVoices.timeout(const Duration(seconds: 3));
      return SpeechVoice.fromSystem(voices as List? ?? const []);
    } catch (_) {
      return [];
    }
  }

  Future<void> stopArticle(int id) async {
    if (mounted && state?.id == id) await stop();
  }

  void _interruptSentence({bool keepPosition = false}) {
    _revision++;
    final interrupt = _interrupt;
    _interrupt = null;
    final stopAudio = _edge.stop(keepPosition: keepPosition);
    _stopping = Future.wait([
      _stopping,
      stopAudio,
      if (interrupt != null && !interrupt.isCompleted)
        _tts.stop().then<void>((_) {}),
    ]).then<void>((_) {});
    // iOS sends didCancel without resolving the pending speak() call.
    if (interrupt != null && !interrupt.isCompleted) interrupt.complete(0);
  }

  Future<void> stop() {
    _generation++;
    _preview = false;
    _interruptSentence();
    _resume?.complete();
    _resume = null;
    _prefs = null;
    _edge.closeArticle();
    if (state != null) state = null;
    return _stopping;
  }

  void togglePause() {
    final current = state;
    if (current == null) return;
    if (current.paused) {
      _resume?.complete();
      _resume = null;
    } else {
      _interruptSentence(keepPosition: true);
    }
    state = current.copyWith(paused: !current.paused);
  }

  void setSpeed(double speed) {
    final current = state;
    if (current == null || speed == current.speed) return;
    speed = speed.clamp(.5, 2);
    _interruptSentence(keepPosition: true);
    state = current.copyWith(speed: speed);
    if (_prefs case final prefs?) {
      prefs.speed = speed;
      unawaited(prefs.save());
    }
  }

  void changeVoice(VoicePreferences prefs) {
    final current = state;
    if (current == null || prefs.scope != _prefs?.scope) return;
    _interruptSentence();
    _offset = 0;
    _fallback = false;
    _prefs = prefs;
    final chinese = current.document.sentences[current.index].chinese;
    state = current.copyWith(voice: prefs.resolve(chinese, _local));
  }

  void follow(bool enabled) {
    final current = state;
    if (current != null && current.follow != enabled) {
      state = current.copyWith(follow: enabled);
    }
  }

  void moveParagraph(int direction) {
    final current = state;
    if (current == null || (direction != -1 && direction != 1)) return;
    final lines = current.document.sentences;
    var i = current.index;
    final paragraph = lines[i].paragraph;
    while (i + direction >= 0 &&
        i + direction < lines.length &&
        lines[i].paragraph == paragraph) {
      i += direction;
    }
    if (direction > 0 && lines[i].paragraph == paragraph) return;
    while (i > 0 && lines[i - 1].paragraph == lines[i].paragraph) {
      i--;
    }
    _interruptSentence();
    _offset = 0;
    state = current.copyWith(
        index: i, follow: true, voice: _resolve(lines[i].chinese));
  }

  SpeechVoice? _resolve(bool chinese) =>
      _prefs?.resolve(chinese, _local, offline: _fallback);

  Future<bool> _configure(SpeechVoice voice, double speed, int revision) async {
    if (_selected != voice.id) {
      await _tts.setLanguage(voice.mandarin ? 'zh-CN' : voice.locale);
      if (revision != _revision) return false;
      if (await _tts.setVoice(voice.system!) != 1) return false;
      _selected = voice.id;
    }
    if (revision != _revision) return false;
    if (_rate != speed) {
      if (await _tts.setSpeechRate(.5 * speed) != 1) return false;
      _rate = speed;
    }
    return true;
  }

  Future<bool> _speak(String text, {bool preview = false}) async {
    final start = preview ? 0 : _offset;
    final remaining = text.substring(start);
    final interrupt = _interrupt = Completer<int>();
    _tts.setErrorHandler((_) {
      if (_interrupt == interrupt && !interrupt.isCompleted) {
        interrupt.complete(0);
      }
    });
    _tts.setProgressHandler((utterance, from, end, word) {
      if (!preview &&
          _interrupt == interrupt &&
          utterance == remaining &&
          from >= 0 &&
          from < remaining.length) {
        _offset = start + from;
      }
    });
    try {
      return await Future.any([_tts.speak(remaining), interrupt.future]) == 1;
    } finally {
      if (_interrupt == interrupt) _interrupt = null;
    }
  }

  Future<void> stopPreview() {
    if (_preview) {
      _preview = false;
      _interruptSentence();
    }
    return _stopping;
  }

  Future<bool> preview(SpeechVoice voice, String sample,
      Future<void> Function() pausePodcast) async {
    if (state != null && !state!.paused) return false;
    _interruptSentence();
    final revision = _revision;
    _preview = true;
    try {
      await _stopping;
      if (revision != _revision) return true;
      Uint8List? audio;
      if (voice.online) {
        audio = await _edge.prepare(-1, sample, voice);
        if (audio == null) return false;
      } else {
        await _tts.awaitSpeakCompletion(true);
        if (revision != _revision) return true;
        if (!await _configure(voice, 1, revision)) return false;
      }
      if (revision != _revision) return true;
      await pausePodcast();
      if (revision != _revision) return true;
      return audio == null
          ? await _speak(sample, preview: true)
          : await _edge.play(audio, 1);
    } catch (_) {
      return revision != _revision;
    } finally {
      if (revision == _revision) await stopPreview();
    }
  }

  Future<bool> read(
      int id, String content, Future<void> Function() pausePodcast,
      {int scope = 0,
      int startIndex = 0,
      NarrationDocument? prepared,
      void Function()? onFallback,
      void Function()? onCompleted}) async {
    missingMandarin = false;
    final document = prepared ?? NarrationDocument(content);
    final lines = document.sentences;
    if (lines.isEmpty) return false;
    final previous = stop();
    final generation = ++_generation;
    _offset = 0;
    _fallback = false;
    _selected = null;
    _rate = null;
    state = NarrationState(id, document)
        .copyWith(index: startIndex.clamp(0, lines.length - 1));
    try {
      await previous;
      if (generation != _generation) return true;
      final prefs = await VoicePreferences.load(scope);
      if (generation != _generation) return true;
      _prefs = prefs;
      _edge.openArticle(scope, id);
      _local = [];
      var systemReady = false;
      Future<void> loadSystem() async {
        if (systemReady) return;
        final voices = await systemVoices();
        if (generation != _generation) return;
        _local = voices;
        systemReady = true;
      }

      // Don't wait for the native voice catalogue before starting Edge.
      if (prefs.prefersSystem(lines[state!.index].chinese)) await loadSystem();
      if (generation != _generation) return true;
      for (final chinese in lines.map((s) => s.chinese).toSet()) {
        if (_resolve(chinese) == null) {
          missingMandarin = chinese;
          return false;
        }
      }
      state = state!.copyWith(
          speed: prefs.speed, voice: _resolve(lines[state!.index].chinese));
      var nativeConfigured = false;
      var ready = false;
      while (generation == _generation) {
        await _stopping;
        if (generation != _generation) return true;
        final current = state!;
        if (current.paused) {
          _resume = Completer<void>();
          await _resume!.future;
          continue;
        }
        final revision = _revision;
        final line = lines[current.index];
        if (!systemReady &&
            (_fallback || _prefs!.prefersSystem(line.chinese))) {
          await loadSystem();
          if (revision != _revision) continue;
        }
        final voice = _resolve(line.chinese);
        if (voice == null) {
          missingMandarin = line.chinese;
          return false;
        }
        if (voice.id != state!.voice?.id) state = state!.copyWith(voice: voice);
        Uint8List? audio;
        var accepted = true;
        if (voice.online) {
          audio = await _edge.prepare(current.index, line.text, voice);
        } else {
          if (!nativeConfigured) {
            await _tts.awaitSpeakCompletion(true);
            if (revision != _revision) continue;
            await _tts.setIosAudioCategory(
                IosTextToSpeechAudioCategory.playback,
                [],
                IosTextToSpeechAudioMode.spokenAudio);
            nativeConfigured = true;
          }
          if (revision != _revision) continue;
          try {
            accepted = await _configure(voice, current.speed, revision);
          } catch (_) {
            accepted = false;
          }
        }
        if (revision != _revision) continue;
        if (!ready && (voice.online ? audio != null : accepted)) {
          await pausePodcast();
          ready = true;
        }
        if (revision != _revision) continue;
        var success = false;
        if (!voice.online) {
          success = accepted && await _speak(line.text);
        } else if (audio != null) {
          for (var i = current.index + 1;
              i < lines.length && i <= current.index + _edge.lookAhead;
              i++) {
            if (!systemReady && _prefs!.prefersSystem(lines[i].chinese)) {
              continue;
            }
            final next = _resolve(lines[i].chinese);
            if (next != null && next.online) {
              unawaited(_edge.preload(i, lines[i].text, next));
            }
          }
          try {
            success = await _edge.play(audio, current.speed);
          } catch (_) {
            success = false;
          }
          if (revision != _revision) continue;
          await _edge.playedSentence(current.index, audio, success);
        }
        if (revision != _revision) continue;
        if (!success) {
          if (voice.online) {
            _fallback = true;
            await loadSystem();
            if (revision != _revision) continue;
          } else {
            _local = _local.where((v) => v.id != voice.id).toList();
          }
          final fallback = _resolve(line.chinese);
          if (fallback == null) {
            missingMandarin = line.chinese && (voice.online || !accepted);
            return false;
          }
          _interruptSentence();
          _offset = 0;
          state = state!.copyWith(voice: fallback);
          onFallback?.call();
          continue;
        }
        _offset = 0;
        final next = current.index + 1;
        if (next == lines.length) {
          onCompleted?.call();
          return true;
        }
        state =
            state!.copyWith(index: next, voice: _resolve(lines[next].chinese));
      }
      return true;
    } catch (_) {
      return generation != _generation;
    } finally {
      if (generation == _generation) await stop();
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
