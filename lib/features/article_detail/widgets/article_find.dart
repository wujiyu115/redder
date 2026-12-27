import 'package:flutter/cupertino.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_button.dart';
import 'reading_shortcuts.dart';
import '../article_outline.dart';

/// Marks a copy of the displayed text. Links, attributes and scripts aren't searchable.
class ArticleMatches {
  final String title;
  final String source;
  final String query;
  final _titleHits = <Match>[];
  final _offsets = <int>[];
  int _length = 0;
  int index = 0;
  int get count => _titleHits.length + _offsets.length;
  bool get inTitle => index < _titleHits.length;
  late String content;
  late final String _prefix;
  String get anchor => '$_prefix$index';
  double get fraction => _offsets[index - _titleHits.length] / _length;

  ArticleMatches(this.title, this.source, this.query) {
    content = source;
    if (query.isEmpty) return;
    final body = dom.Element.tag('div');
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    _titleHits.addAll(pattern.allMatches(title));
    body.nodes.addAll(html.parseFragment(source).nodes.toList());
    var prefix = 'reeder-find-';
    while (body.querySelector('[id^="$prefix"]') != null) {
      prefix += '-';
    }
    _prefix = prefix;
    // Match across inline emphasis but never across paragraph boundaries.
    visitBlocks(body, (nodes) {
      final textBlock = nodes.map((t) => t.data).join();
      final matches = pattern.allMatches(textBlock).toList();
      final start = count;
      _offsets.addAll(matches.map((m) => _length + m.start));
      _length += textBlock.length;
      var offset = 0, i = 0;
      for (final node in nodes) {
        final text = node.data;
        final end = offset + text.length;
        var from = 0;
        while (i < matches.length && matches[i].start < end) {
          final match = matches[i];
          final left = (match.start - offset).clamp(0, text.length);
          final right = (match.end - offset).clamp(0, text.length);
          final parent = node.parentNode!;
          if (left > from) {
            parent.insertBefore(dom.Text(text.substring(from, left)), node);
          }
          final id = '$_prefix${start + i}';
          final span = dom.Element.tag('span')
            ..attributes['data-reeder-find'] = id
            ..text = text.substring(left, right);
          // A match across inline tags has one anchor but several colored spans.
          if (match.start >= offset) {
            span.id = id;
            span.attributes['data-find-hit'] = '${start + i}';
          }
          parent.insertBefore(span, node);
          from = right;
          if (match.end > end) break;
          i++;
        }
        if (from > 0) node.data = text.substring(from);
        offset = end;
      }
    });
    if (_offsets.isNotEmpty) content = body.innerHtml;
  }

  bool selectBodyOffset(int offset) {
    final hit = _offsets.indexOf(offset);
    if (hit < 0) return false;
    index = _titleHits.length + hit;
    return true;
  }

  /// Keep summary offsets and find hits in the same text coordinate space.
  static void visitBlocks(dom.Node body, void Function(List<dom.Text>) onBlock) {
    final nodes = <dom.Text>[];
    void flush() {
      if (nodes.isEmpty) return;
      onBlock(nodes);
      nodes.clear();
    }

    void visit(dom.Node node) {
      if (node is dom.Text) {
        if (node.data.isNotEmpty) nodes.add(node);
        return;
      }
      if (node is! dom.Element) return;
      if (const {'style', 'script', 'template', 'noscript'}
              .contains(node.localName) ||
          node.attributes.containsKey('hidden')) {
        return;
      }
      final block = const {
        'p',
        'div',
        'li',
        'br',
        'hr',
        'td',
        'th',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'blockquote',
        'pre',
        'section'
      }.contains(node.localName);
      if (block) flush();
      for (final child in node.nodes.toList()) {
        visit(child);
      }
      if (block) flush();
    }

    for (final child in body.nodes.toList()) {
      visit(child);
    }
    flush();
  }

  void move(int delta) {
    if (count == 0) return;
    index = (index + delta) % count;
  }

  TextSpan? get markedTitle {
    if (_titleHits.isEmpty) return null;
    var offset = 0;
    final spans = <TextSpan>[];
    for (final (i, hit) in _titleHits.indexed) {
      spans.add(TextSpan(text: title.substring(offset, hit.start)));
      spans.add(TextSpan(
          text: hit[0],
          style: TextStyle(
              color: const Color(0xff191919),
              backgroundColor: Color(i == index ? 0xffffab40 : 0xffffec87))));
      offset = hit.end;
    }
    spans.add(TextSpan(text: title.substring(offset)));
    return TextSpan(children: spans);
  }
}

class ArticleFindBar extends StatelessWidget {
  const ArticleFindBar(
      {super.key,
      required this.controller,
      required this.matches,
      required this.onChanged,
      required this.onMove,
      required this.onClose,
      this.onOriginal,
      this.sections = const [],
      this.onSection});
  final TextEditingController controller;
  final ArticleMatches matches;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onMove;
  final VoidCallback onClose;
  final VoidCallback? onOriginal;

  /// Outline sections holding hits, in document order.
  final List<ArticleOutlineHits> sections;
  final ValueChanged<ArticleOutlineHits>? onSection;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final hasHits = matches.count > 0;
    return Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Column(children: [
          Row(children: [
            Expanded(
                child: CupertinoSearchTextField(
                    placeholder: t.findInArticle,
                    autofocus: matches.query.isEmpty,
                    style: theme.typography.body
                        .copyWith(color: theme.primaryTextColor),
                    onChanged: onChanged,
                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                    controller: controller)),
            if (hasHits)
              Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Semantics(
                      container: true,
                      liveRegion: matches.index == 0,
                      child: Text('${matches.index + 1}/${matches.count}',
                          semanticsLabel: readingText(
                              context,
                              '第 ${matches.index + 1} 个匹配，共 ${matches.count} 个',
                              'Result ${matches.index + 1} of ${matches.count}'),
                          style: theme.typography.caption
                              .copyWith(color: theme.secondaryTextColor)))),
            ReederButton.icon(
                label: t.previousHit,
                icon: const Icon(CupertinoIcons.chevron_up),
                disabled: !hasHits,
                onPressed: () => onMove(-1)),
            ReederButton.icon(
                label: t.nextHit,
                icon: const Icon(CupertinoIcons.chevron_down),
                disabled: !hasHits,
                onPressed: () => onMove(1)),
            ReederButton.icon(
                label: t.cancel,
                icon: const Icon(CupertinoIcons.xmark),
                onPressed: onClose),
          ]),
          if (matches.query.isNotEmpty && !hasHits)
            Row(children: [
              Expanded(
                  child: Semantics(
                      liveRegion: true,
                      child: Text(t.noArticleHit,
                          style: theme.typography.caption
                              .copyWith(color: theme.secondaryTextColor)))),
              if (onOriginal != null)
                ReederButton.text(label: t.openOriginal, onPressed: onOriginal)
            ]),
          if (sections.isNotEmpty)
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final section in sections)
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      onPressed: () => onSection?.call(section),
                      child: Text('${section.entry.title} · ${section.count}',
                          style: theme.typography.caption
                              .copyWith(color: theme.secondaryTextColor)),
                    ),
                ],
              ),
            ),
        ]));
  }
}
