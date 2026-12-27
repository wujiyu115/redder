import 'package:flutter/foundation.dart' show compute;
import 'package:html/parser.dart' as html;

import 'article_outline.dart';
import 'widgets/article_find.dart';

class ArticleSummarySentence {
  const ArticleSummarySentence._(this.text, this.offset, this._score);

  final String text;
  final int offset;
  final int _score;

  static final _end = RegExp(r'''[。！？.!?]+[”’"'）)\]】」』]*''');
  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _abbreviation =
      RegExp(r'\b(?:Mr|Mrs|Ms|Dr|Prof|Sr|Jr|St|vs|e\.g|i\.e|[A-Z])\.$');
  static final _term = RegExp(r'[a-z]{4,}|(?=([\u3400-\u9fff]{2}))');
  static final _space = RegExp(r'\s+');

  static Iterable<String> _terms(String text) =>
      _term.allMatches(text.toLowerCase()).map((m) => m[1] ?? m[0]!);

  static Future<List<ArticleSummarySentence>> extract(
      String title, String source) async {
    final input = (title, source);
    if (source.length >= 20000) return compute(_extract, input);
    return _extract(input);
  }

  static List<ArticleSummarySentence> _extract((String, String) input) {
    final (title, source) = input;
    final terms = _terms(title).toSet();
    final candidates = <String, ArticleSummarySentence>{};
    var offset = 0;
    ArticleMatches.visitBlocks(html.parseFragment(source), (nodes) {
      final block = nodes.map((n) => n.data).join();
      final base = offset;
      offset += block.length;
      if (nodes.any((n) =>
          n.parent != null &&
          ArticleOutline.isIgnored(n.parent!, skipHeadings: true))) {
        return;
      }
      var start = 0;
      for (final end in _end.allMatches(block)) {
        if (end.end < block.length && '.!?'.contains(block[end.start])) {
          if (!_space.hasMatch(block[end.end])) continue;
          if (end[0] == '.' &&
              _abbreviation.hasMatch(
                  block.substring((end.end - 8).clamp(0, end.end), end.end))) {
            continue;
          }
        }
        final sentence = block.substring(start, end.end).trim();
        final lead = start == 0;
        final position = base + end.end - sentence.length;
        start = end.end;
        if (sentence.length < 10 || sentence.length > 360) continue;
        final key = sentence.replaceAll(_space, ' ');
        if (key.length < 10 || !_letter.hasMatch(key)) continue;
        final score =
            (lead ? 1 : 0) + (_terms(key).any(terms.contains) ? 2 : 0);
        if ((candidates[key]?._score ?? -1) < score) {
          candidates[key] = ArticleSummarySentence._(sentence, position, score);
        }
      }
    });
    final lines = candidates.values.toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    if (lines.length < 2) return [];
    // Prefer topic sentences in each part of the article, in reading order.
    final count = ((lines.length + 1) ~/ 2).clamp(1, 3);
    return [
      for (var i = 0; i < count; i++)
        lines
            .getRange((i * lines.length / count).round(),
                ((i + 1) * lines.length / count).round())
            .reduce((a, b) => a._score >= b._score ? a : b),
    ];
  }

  Future<ArticleMatches?> locate(String title, String source) async {
    final input = (title, source, this);
    if (source.length >= 20000) return compute(_locate, input);
    return _locate(input);
  }

  static ArticleMatches? _locate(
      (String, String, ArticleSummarySentence) input) {
    final (title, source, sentence) = input;
    final matches = ArticleMatches(title, source, sentence.text);
    return matches.selectBodyOffset(sentence.offset) ? matches : null;
  }
}
