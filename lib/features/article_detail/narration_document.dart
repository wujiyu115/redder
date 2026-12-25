import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Speech and highlighting share offsets, including across inline links and emphasis.
class NarrationDocument {
  NarrationDocument(String source) {
    final body = html.parseFragment(source);
    final nodes = <dom.Text>[];
    final hasChinese = _han.hasMatch(body.text ?? '');
    var paragraph = 0;

    void flush() {
      final text = nodes.map((node) => node.data).join();
      var offset = 0;
      var nodeIndex = 0;
      var start = 0;
      for (final end in _boundaries(text)) {
        final newParagraph = text[end - 1] == '\n';
        final line = text.substring(start, end).trim();
        final index = sentences.length;
        if (line.isNotEmpty) {
          // Standalone dates and list numbers should not force an English voice.
          final chinese =
              _han.hasMatch(line) || (hasChinese && !_latin.hasMatch(line));
          sentences.add((text: line, paragraph: paragraph, chinese: chinese));
        }
        var anchored = false;
        while (start < end) {
          final node = nodes[nodeIndex];
          final length = node.data.length;
          final next = (offset + length).clamp(start, end);
          final part = text.substring(start, next);
          final parent = node.parentNode!;
          if (part.trim().isEmpty) {
            parent.insertBefore(dom.Text(part), node);
          } else {
            final span = dom.Element.tag('span')
              ..attributes['data-reeder-speech'] = '$index'
              ..text = part;
            if (!anchored) span.id = anchor(index);
            anchored = true;
            parent.insertBefore(span, node);
          }
          start = next;
          if (start == offset + length) {
            offset += length;
            nodeIndex++;
            node.remove();
          }
        }
        if (newParagraph) paragraph++;
      }
      nodes.clear();
      paragraph++;
    }

    void visit(dom.Node node) {
      if (node is dom.Text) {
        var parent = node.parentNode;
        var linked = false;
        while (parent != null) {
          if (parent is dom.Element && parent.localName == 'a') {
            linked = true;
            break;
          }
          parent = parent.parentNode;
        }
        final trimmed = node.data.trim();
        if (_url.hasMatch(trimmed) &&
            (linked || trimmed.length >= _longUrlLength)) {
          return;
        }
        if (node.data.isNotEmpty) nodes.add(node);
        return;
      }
      final element = node is dom.Element ? node : null;
      if (element != null &&
          (_skip.contains(element.localName) ||
              element.attributes.containsKey('hidden') ||
              _hidden.hasMatch(element.attributes['style'] ?? '') ||
              element.attributes['aria-hidden'] == 'true')) {
        return;
      }
      final block = _blocks.contains(element?.localName);
      if (block && element != null && !_hasBlockDescendant(element)) {
        final normalized = element.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (normalized.length >= 20 && _copyright.hasMatch(normalized)) {
          return;
        }
      }
      if (block && nodes.isNotEmpty) flush();
      for (final child in node.nodes.toList()) {
        visit(child);
      }
      if (block && nodes.isNotEmpty) flush();
    }

    visit(body);
    if (nodes.isNotEmpty) flush();
    markup = body.outerHtml;
  }

  final sentences = <({String text, int paragraph, bool chinese})>[];
  late final String markup;
  static String anchor(int index) => 'reeder-speech-$index';

  int? indexOfText(String part, {String? paragraph, double progress = 0}) {
    final whitespace = RegExp(r'[\s\uFFFC]+');
    String normalize(String value) => value.replaceAll(whitespace, '');
    final target = normalize(part);
    if (target.isEmpty) return null;
    // A selection can span multiple inline tags and sentence boundaries.
    final lines = sentences.map((s) => normalize(s.text)).toList();
    final text = lines.join();
    final context = normalize(paragraph ?? '');
    final useContext = context.contains(target) && text.contains(context);
    final needle = useContext ? context : target;
    final expected = text.length * progress;
    var match = text.indexOf(needle);
    if (match < 0) return null;
    for (var next = text.indexOf(needle, match + 1);
        next >= 0 && match < expected;
        next = text.indexOf(needle, next + 1)) {
      if ((next - expected).abs() >= (match - expected).abs()) break;
      match = next;
    }
    if (useContext) match += context.indexOf(target);
    for (var i = 0; i < lines.length; i++) {
      match -= lines[i].length;
      if (match < 0) return i;
    }
    return null;
  }

  static final _hidden = RegExp(
      r'(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden)\s*(?:!important\s*)?(?:;|$)',
      caseSensitive: false);
  static final _latin = RegExp('[a-zA-Z]');
  static final _url = RegExp(r'^(?:https?://|www\.)\S+$', caseSensitive: false);
  static const _longUrlLength = 60;

  static bool _hasBlockDescendant(dom.Element element) =>
      element.children.any((child) =>
          (child.localName != 'br' && _blocks.contains(child.localName)) ||
          _hasBlockDescendant(child));
  static final _copyright = RegExp(
      r'(?:copyright|all rights reserved|版权所有|版权声明|转载请注明)',
      caseSensitive: false);
  static final _han =
      RegExp(r'[\u3400-\u9fff\uf900-\ufaff\u{20000}-\u{323af}]', unicode: true);
  static final _end = RegExp(r'''[。！？!?]+[”’」』"']*|\.+[”’"']*(?=\s|$)|\n+|$''');
  static final _pause = RegExp(r'[，,；;\s]');
  // Bound unpunctuated runs for the speech engine and the visible highlight.
  static Iterable<int> _boundaries(String text) sync* {
    var start = 0;
    for (final match in _end.allMatches(text)) {
      while (match.end - start > 240) {
        var split = _pause
                .allMatches(text, start + 100)
                .takeWhile((m) => m.end <= start + 240)
                .lastOrNull
                ?.end ??
            start + 240;
        if ((text.codeUnitAt(split) & 0xfc00) == 0xdc00) split--;
        yield split;
        start = split;
      }
      if (match.end > start) yield match.end;
      start = match.end;
    }
  }

  static const _skip = {
    'script',
    'style',
    'noscript',
    'template',
    'audio',
    'video',
    'svg',
    'code'
  };
  static const _blocks = {
    'p',
    'br',
    'div',
    'li',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'section',
    'article',
    'pre',
    'tr',
    'td',
    'th',
    'figcaption'
  };
}
