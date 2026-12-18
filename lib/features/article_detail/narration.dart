import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:html/parser.dart' as html;

import '../../shared/providers/account_provider.dart';
import 'narration_document.dart';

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
      this.follow = true});
  final int id;
  final NarrationDocument document;
  final int index;
  final bool paused;
  final double speed;
  final bool follow;

  NarrationState copyWith(
          {int? index, bool? paused, double? speed, bool? follow}) =>
      NarrationState(id, document,
          index: index ?? this.index,
          paused: paused ?? this.paused,
          speed: speed ?? this.speed,
          follow: follow ?? this.follow);
}

Map<String, String>? _voice(List voices, bool chinese) {
  Map<String, String>? fallback;
  for (final voice in voices.whereType<Map>()) {
    final name = voice['name'];
    final locale = voice['locale'];
    if (name is! String ||
        locale is! String ||
        const {'1', 'true'}.contains('${voice['network_required']}')) {
      continue;
    }
    final tag = locale.replaceAll('_', '-').toLowerCase();
    // zh-HK is usually Cantonese. Never silently substitute it for Mandarin.
    if (chinese
        ? !const {'zh-cn', 'zh-hans-cn', 'cmn-cn', 'cmn-hans-cn', 'zh-hans'}
            .contains(tag)
        : !tag.startsWith('en-')) {
      continue;
    }
    final selected = {
      'name': name,
      'locale': locale,
      if (voice['identifier'] is String)
        'identifier': voice['identifier'] as String
    };
    if (tag == (chinese ? 'zh-cn' : 'en-us')) return selected;
    fallback ??= selected;
  }
  return fallback;
}

class Narration extends StateNotifier<NarrationState?> {
  Narration() : super(null);
  final _tts = FlutterTts();
  int _generation = 0;
  int _revision = 0;
  int _offset = 0;
  double _speed = 1;
  Future<void> _stopping = Future.value();
  Completer<int>? _interrupt;
  Completer<void>? _resume;
  bool missingMandarin = false;

  Future<void> stopArticle(int id) async {
    if (mounted && state?.id == id) await stop();
  }

  void _interruptSentence() {
    _revision++;
    final interrupt = _interrupt;
    _interrupt = null;
    if (interrupt == null || interrupt.isCompleted) return;
    // iOS sends didCancel without resolving the pending speak() call.
    _stopping = _tts.stop().then<void>((_) {});
    interrupt.complete(0);
  }

  Future<void> stop() {
    if (state == null) return _stopping;
    _generation++;
    _interruptSentence();
    _resume?.complete();
    _resume = null;
    state = null;
    return _stopping;
  }

  void togglePause() {
    final current = state;
    if (current == null) return;
    if (current.paused) {
      _resume?.complete();
      _resume = null;
    } else {
      _interruptSentence();
    }
    state = current.copyWith(paused: !current.paused);
  }

  void setSpeed(double speed) {
    final current = state;
    if (current == null || speed == current.speed) return;
    _speed = speed.clamp(.5, 2);
    _interruptSentence();
    state = current.copyWith(speed: _speed);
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
    state = current.copyWith(index: i, follow: true);
  }

  Future<bool> read(
      int id, String content, Future<void> Function() pausePodcast) async {
    missingMandarin = false;
    final document = NarrationDocument(content);
    final lines = document.sentences;
    if (lines.isEmpty) return false;
    final previous = stop();
    final generation = ++_generation;
    _offset = 0;
    state = NarrationState(id, document, speed: _speed);
    try {
      await previous;
      if (generation != _generation) return true;
      final voices = await _tts.getVoices as List? ?? const [];
      if (generation != _generation) return true;
      final mandarin = _voice(voices, true);
      final english = _voice(voices, false);
      if (mandarin == null && lines.any((s) => s.chinese)) {
        missingMandarin = true;
        return false;
      }
      if (english == null && lines.any((s) => !s.chinese)) return false;
      await _tts.awaitSpeakCompletion(true);
      if (generation != _generation) return true;
      bool? selected;
      double? rate;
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
        if (selected != line.chinese) {
          final voice = (line.chinese ? mandarin : english)!;
          final locale = voice['locale']!.replaceAll('_', '-');
          // A specific voice is authoritative even when the engine doesn't
          // accept the equivalent BCP 47 language alias.
          await _tts.setLanguage(line.chinese ? 'zh-CN' : locale);
          if (generation != _generation) return true;
          final accepted = await _tts.setVoice(voice);
          if (generation != _generation) return true;
          if (accepted != 1) {
            missingMandarin = line.chinese;
            return false;
          }
          selected = line.chinese;
        }
        if (rate != current.speed) {
          if (await _tts.setSpeechRate(.5 * current.speed) != 1) return false;
          rate = current.speed;
        }
        if (generation != _generation) return true;
        if (!ready) {
          await pausePodcast();
          if (generation != _generation) return true;
          await _tts.setIosAudioCategory(IosTextToSpeechAudioCategory.playback,
              [], IosTextToSpeechAudioMode.spokenAudio);
          ready = true;
        }
        if (generation != _generation || revision != _revision) continue;
        final start = _offset;
        final text = line.text.substring(start);
        final interrupt = _interrupt = Completer<int>();
        _tts.setErrorHandler((_) {
          if (_interrupt == interrupt && !interrupt.isCompleted) {
            interrupt.complete(0);
          }
        });
        _tts.setProgressHandler((utterance, from, end, word) {
          if (_interrupt == interrupt &&
              utterance == text &&
              from >= 0 &&
              from < text.length) {
            _offset = start + from;
          }
        });
        final result = await Future.any([_tts.speak(text), interrupt.future]);
        if (generation != _generation || revision != _revision) continue;
        _interrupt = null;
        if (result != 1) return false;
        _offset = 0;
        if (current.index + 1 == lines.length) return true;
        state = state!.copyWith(index: current.index + 1);
      }
      return true;
    } catch (_) {
      return generation != _generation;
    } finally {
      if (generation == _generation) {
        _interrupt = null;
        state = null;
      }
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
