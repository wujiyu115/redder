import 'package:flutter/cupertino.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_button.dart';

/// Marks a copy of the displayed text. Links, attributes and scripts aren't searchable.
class ArticleMatches {
  final String title;
  final String source;
  final String query;
  final _titleHits = <Match>[];
  final _hits = <List<dom.Element>>[];
  final _body = dom.Element.tag('div');
  int index = 0;
  int get count => _titleHits.length + _hits.length;
  bool get inTitle => index < _titleHits.length;
  late String content;
  late final String anchor;

  ArticleMatches(this.title, this.source, this.query) {
    content = source;
    if (query.isEmpty) return;
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    _titleHits.addAll(pattern.allMatches(title));
    _body.nodes.addAll(html.parseFragment(source).nodes.toList());
    var id = 'reeder-find';
    while (_body.querySelector('#$id') != null) {
      id += '-';
    }
    anchor = id;
    // Match across inline emphasis but never across paragraph boundaries.
    final nodes = <dom.Text>[];
    void flush() {
      if (nodes.isEmpty) return;
      final matches =
          pattern.allMatches(nodes.map((t) => t.data).join()).toList();
      final start = _hits.length;
      for (final _ in matches) {
        _hits.add([]);
      }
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
          final span = dom.Element.tag('span')
            ..text = text.substring(left, right);
          parent.insertBefore(span, node);
          _hits[start + i].add(span);
          from = right;
          if (match.end > end) break;
          i++;
        }
        if (from > 0) node.data = text.substring(from);
        offset = end;
      }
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

    visit(_body);
    move(0);
  }

  void move(int delta) {
    if (count == 0) return;
    index = (index + delta) % count;
    for (var i = 0; i < _hits.length; i++) {
      final active = i + _titleHits.length == index;
      for (final span in _hits[i]) {
        span.attributes['style'] =
            'color:#191919;background-color:${active ? '#ffab40' : '#ffec87'}';
        span.attributes.remove('id');
      }
      if (active) _hits[i].first.id = anchor;
    }
    if (_hits.isNotEmpty) content = _body.innerHtml;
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
      this.onOriginal});
  final TextEditingController controller;
  final ArticleMatches matches;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onMove;
  final VoidCallback onClose;
  final VoidCallback? onOriginal;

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
                      liveRegion: true,
                      child: Text('${matches.index + 1}/${matches.count}',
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
                  child: Text(t.noArticleHit,
                      style: theme.typography.caption
                          .copyWith(color: theme.secondaryTextColor))),
              if (onOriginal != null)
                ReederButton.text(label: t.openOriginal, onPressed: onOriginal)
            ]),
        ]));
  }
}
