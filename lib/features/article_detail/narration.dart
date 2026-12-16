import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:html/parser.dart' as html;

import '../../shared/providers/account_provider.dart';

final narrationProvider = StateNotifierProvider<Narration, int?>((ref) {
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

class Narration extends StateNotifier<int?> with WidgetsBindingObserver {
  Narration() : super(null);
  final _tts = FlutterTts();
  int _generation = 0;
  Future<void>? _stopping;

  Future<void> stopArticle(int id) async {
    if (mounted && state == id) await stop();
  }

  Future<void> stop() {
    if (state == null) return _stopping ?? Future.value();
    _generation++;
    state = null;
    WidgetsBinding.instance.removeObserver(this);
    return _stopping =
        _tts.stop().then<void>((_) {}).whenComplete(() => _stopping = null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(stop());
  }

  Future<bool> read(
      int id, String content, Future<void> Function() pausePodcast) async {
    final parts = articleParagraphs(content);
    if (parts.isEmpty) return false;
    final previous = stop();
    final generation = ++_generation;
    state = id;
    WidgetsBinding.instance.addObserver(this);
    try {
      await previous;
      if (generation != _generation) return true;
      final voices = await _tts.getVoices;
      if (generation != _generation) return true;
      final language = RegExp(r'[\u3400-\u9fff]').hasMatch(parts.take(4).join())
          ? 'zh'
          : 'en';
      final voice = (voices as List)
          .whereType<Map>()
          .where((v) =>
              v['network_required'] != '1' &&
              v['name'] is String &&
              v['locale'].toString().startsWith(language))
          .firstOrNull;
      if (voice == null ||
          await _tts.setVoice(
                  {'name': voice['name'], 'locale': voice['locale']}) !=
              1) {
        return false;
      }
      await _tts.awaitSpeakCompletion(true);
      if (generation != _generation) return true;
      await pausePodcast();
      for (final text in parts) {
        // Stay below Android's utterance limit without splitting surrogate pairs.
        final runes = text.runes.toList();
        for (var start = 0; start < runes.length; start += 1800) {
          if (generation != _generation) return true;
          final end = (start + 1800).clamp(0, runes.length);
          if (await _tts.speak(String.fromCharCodes(runes, start, end)) != 1) {
            return generation != _generation;
          }
        }
      }
      return true;
    } catch (_) {
      return generation != _generation;
    } finally {
      if (generation == _generation) {
        WidgetsBinding.instance.removeObserver(this);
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
