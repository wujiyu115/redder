import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

class ArticleOutlineEntry {
  const ArticleOutlineEntry(
      {required this.title, required this.level, required this.anchor});
  final String title;
  final int level;
  final String anchor;
}

/// Find hits under one outline section, in document order.
///
/// Hits before the first section are not attributed to any section, so these
/// counts can add up to fewer than the article's find total.
class ArticleOutlineHits {
  const ArticleOutlineHits(
      {required this.entry, required this.firstHit, required this.count});
  final ArticleOutlineEntry entry;

  /// Global match index of the first hit in the section.
  final int firstHit;
  final int count;
}

class ArticleOutline {
  ArticleOutline._(
      this.markup, this.entries, this._paragraphs, this._count, this.hits);
  final String markup;
  final List<ArticleOutlineEntry> entries;
  final List<ArticleOutlineHits> hits;
  final Map<String, List<(int, int)>> _paragraphs;
  final int _count;

  static const _candidateSelector =
      'h1,h2,h3,h4,h5,h6,p,div,section,dt,[role="heading"]';

  static const _ignoredTags = {
    'script',
    'style',
    'noscript',
    'template',
    'svg',
    'canvas',
    'iframe',
    'audio',
    'video',
    'nav',
    'footer',
    'aside',
    'form',
    'button',
    'select',
    'textarea',
    'code',
    'pre',
    'table',
    'thead',
    'tbody',
    'tfoot',
    'tr',
    'td',
    'th',
    'figure',
    'figcaption',
    'blockquote',
  };

  static const _blockTags = {
    'address',
    'article',
    'aside',
    'blockquote',
    'div',
    'dl',
    'dt',
    'dd',
    'fieldset',
    'figcaption',
    'figure',
    'footer',
    'form',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'header',
    'hr',
    'li',
    'main',
    'nav',
    'ol',
    'p',
    'pre',
    'section',
    'table',
    'ul',
  };

  static final _spaces = RegExp(r'[\s\u00a0\u200b-\u200d\ufeff]+');
  static final _hiddenStyle = RegExp(
      r'(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden)\s*(?:!important\s*)?(?:;|$)',
      caseSensitive: false);
  static final _headingToken = RegExp(
      r'(?:^|[\s_-])(?:title|subtitle|sub-title|subhead|subheading|sub-heading|heading|headline|section-title|section-heading|chapter-title|article-title|article-subtitle)(?:$|[\s_-])',
      caseSensitive: false);
  static final _boldStyle = RegExp(r'font-weight\s*:\s*(?:bold|bolder|[6-9]00)',
      caseSensitive: false);
  static final _sentenceBreak = RegExp(r'[。；;]');
  static final _badTitleEnd = RegExp(r'[.．,，、。]$');
  static final _chapterCjk =
      RegExp(r'^第\s*[0-9零〇一二三四五六七八九十百千万两]+\s*(章|篇|卷|部|回|集|节)');
  static final _chapterEn = RegExp(
      r'^(chapter|part|section|appendix)\s+(?:[0-9]+|[ivxlcdm]+)\b',
      caseSensitive: false);
  static final _cnParen = RegExp(r'^[（(]?\s*[一二三四五六七八九十百千零〇两]+\s*[）)]');
  static final _cnUpper =
      RegExp(r'^[一二三四五六七八九十百千零〇两]+(?:\s*、|\s*[.．](?=\s|$|[\u3400-\u9fff]))');
  static final _arabicParen = RegExp(r'^[（(]\s*\d+\s*[）)]');
  static final _arabicDotted =
      RegExp(r'^(\d+(?:[.．]\d+)+)[.．]?(?=\s|$|[、:：)）]|[\u3400-\u9fff]{2})');
  static final _arabicSimple = RegExp(
      r'^\d+\s*(?:[、)）]|[:：](?=\s|$|[\u3400-\u9fff])|[.．](?=\s|$|[\u3400-\u9fff]))');

  static String _clean(String text) => text.replaceAll(_spaces, ' ').trim();

  static bool isIgnored(dom.Element element, {bool skipHeadings = false}) {
    dom.Node? node = element;
    while (node is dom.Element) {
      final tag = node.localName;
      if (tag != null && _ignoredTags.contains(tag)) return true;
      if (skipHeadings && _explicitLevel(node) != null) return true;
      if (node.attributes.containsKey('hidden') ||
          node.attributes['aria-hidden']?.toLowerCase() == 'true' ||
          _hiddenStyle.hasMatch(node.attributes['style'] ?? '')) {
        return true;
      }
      node = node.parent;
    }
    return false;
  }

  static int? _explicitLevel(dom.Element element) {
    final tag = element.localName;
    if (tag != null && tag.length == 2 && tag[0] == 'h') {
      final level = int.tryParse(tag.substring(1));
      if (level != null && level >= 1 && level <= 6) return level;
    }
    if (element.attributes['role']?.toLowerCase() == 'heading') {
      final level = int.tryParse(element.attributes['aria-level'] ?? '');
      return level == null ? 2 : level.clamp(1, 6).toInt();
    }
    return null;
  }

  static bool _isLeafBlock(dom.Element element) {
    // Stop at the first nested block instead of rescanning every container's
    // full subtree for each of its ancestors.
    final pending = <dom.Element>[...element.children];
    while (pending.isNotEmpty) {
      final child = pending.removeLast();
      if (_blockTags.contains(child.localName)) return false;
      pending.addAll(child.children);
    }
    return true;
  }

  static bool _hasHeadingSemantics(dom.Element element) {
    final attr = [
      element.attributes['class'] ?? '',
      element.attributes['id'] ?? '',
      element.attributes['itemprop'] ?? '',
    ].join(' ');
    return attr.isNotEmpty && _headingToken.hasMatch(attr);
  }

  static bool _fullyBold(dom.Element element) {
    final full = StringBuffer();
    final bold = StringBuffer();
    bool isBold(dom.Element e) =>
        e.localName == 'strong' ||
        e.localName == 'b' ||
        _boldStyle.hasMatch(e.attributes['style'] ?? '');
    void visit(dom.Node node, bool inherited) {
      if (node is dom.Text) {
        final text = _clean(node.data);
        if (text.isEmpty) return;
        full.write(text);
        if (inherited) bold.write(text);
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName;
      if (tag != null && _ignoredTags.contains(tag)) return;
      final next = inherited || isBold(node);
      for (final child in node.nodes) {
        visit(child, next);
      }
    }

    visit(element, isBold(element));
    final all = full.toString();
    return all.isNotEmpty && bold.toString() == all;
  }

  static int? _numberRank(String title) {
    var match = _chapterCjk.firstMatch(title);
    if (match != null) return match.group(1) == '节' ? 1 : 0;
    match = _chapterEn.firstMatch(title);
    if (match != null) {
      return match.group(1)!.toLowerCase() == 'section' ? 1 : 0;
    }
    match = _cnParen.firstMatch(title);
    if (match != null) {
      return title.substring(match.end).trim().isEmpty ? null : 3;
    }
    match = _cnUpper.firstMatch(title);
    if (match != null) {
      return title.substring(match.end).trim().isEmpty ? null : 2;
    }
    match = _arabicParen.firstMatch(title);
    if (match != null) {
      return title.substring(match.end).trim().isEmpty ? null : 5;
    }
    match = _arabicDotted.firstMatch(title);
    if (match != null) {
      if (title.substring(match.end).trim().isEmpty) return null;
      final depth = match.group(1)!.split(RegExp(r'[.．]')).length;
      return 4 + depth;
    }
    match = _arabicSimple.firstMatch(title);
    if (match != null) {
      return title.substring(match.end).trim().isEmpty ? null : 4;
    }
    return null;
  }

  static bool _rejectInferredTitle(String title) =>
      title.length < 2 ||
      title.length > 80 ||
      _sentenceBreak.hasMatch(title) ||
      _badTitleEnd.hasMatch(title);

  // ReadingProgress exposes the first 100 characters of the visible paragraph.
  static String _paragraphKey(String text) =>
      text.length > 100 ? text.substring(0, 100).trimRight() : text;

  String? anchorForParagraph(String? text, {double progress = 0}) {
    if (text == null) return null;
    final matches = _paragraphs[_paragraphKey(_clean(text))];
    if (matches == null) return null;
    // Use scroll progress only to disambiguate repeated text.
    final target = progress * (_count - 1);
    final closest = matches.reduce((a, b) =>
        (a.$1 - target).abs() <= (b.$1 - target).abs() ? a : b);
    return entries[closest.$2].anchor;
  }

  factory ArticleOutline.parse(String source) {
    final document = html_parser.parseFragment(source);
    final existingIds = <String>{
      for (final element in document.querySelectorAll('[id]'))
        if (element.id.trim().isNotEmpty) element.id.trim(),
    };
    final usedAnchors = <String>{};
    var generated = 0;

    String anchorFor(dom.Element element) {
      final current = element.id.trim();
      if (current.isNotEmpty && usedAnchors.add(current)) return current;
      var anchor = 'reeder-outline-${generated++}';
      while (existingIds.contains(anchor) || usedAnchors.contains(anchor)) {
        anchor = 'reeder-outline-${generated++}';
      }
      usedAnchors.add(anchor);
      return anchor;
    }

    final numberedRanks = <int>{};
    final candidates = <_OutlineCandidate>[];
    final paragraphs = <String, List<(int, int)>>{};
    var count = 0;
    for (final element in document.querySelectorAll(_candidateSelector)) {
      if (isIgnored(element)) continue;
      final explicit = _explicitLevel(element);
      if (explicit == null && !_isLeafBlock(element)) continue;
      final title = _clean(element.text);
      if (title.isEmpty) continue;
      late final rank = _numberRank(title);
      if (explicit != null) {
        candidates
            .add(_OutlineCandidate(element, title, explicitLevel: explicit));
      } else if (!_rejectInferredTitle(title) &&
          (rank != null ||
              _hasHeadingSemantics(element) ||
              _fullyBold(element))) {
        if (rank != null) numberedRanks.add(rank);
        candidates.add(_OutlineCandidate(element, title, numberRank: rank));
      }
      if (candidates.isNotEmpty) {
        (paragraphs[_paragraphKey(title)] ??= [])
            .add((count, candidates.length - 1));
      }
      count++;
    }

    final ranks = numberedRanks.toList()..sort();
    var headingLevel = 0;
    var structuralLevel = 0;
    final entries = <ArticleOutlineEntry>[];
    for (final candidate in candidates) {
      final int level;
      if (candidate.explicitLevel != null) {
        level = candidate.explicitLevel!;
        headingLevel = level;
        structuralLevel = level;
      } else if (candidate.numberRank != null) {
        final numbered =
            headingLevel + ranks.indexOf(candidate.numberRank!) + 1;
        level = numbered > 6 ? 6 : numbered;
        structuralLevel = level;
      } else {
        level = structuralLevel >= 6 ? 6 : structuralLevel + 1;
      }
      final anchor = anchorFor(candidate.element);
      candidate.element.id = anchor;
      entries.add(ArticleOutlineEntry(
          title: candidate.title, level: level, anchor: anchor));
    }
    final hits = entries.isNotEmpty && _hitMarker.hasMatch(source)
        ? _collectHits(document, entries)
        : const <ArticleOutlineHits>[];
    return ArticleOutline._(document.outerHtml, entries, paragraphs, count, hits);
  }

  static final _hitMarker = RegExp('data-find-hit', caseSensitive: false);

  /// Groups the `data-find-hit` markers [ArticleMatches] writes by section.
  static List<ArticleOutlineHits> _collectHits(
      dom.DocumentFragment document, List<ArticleOutlineEntry> entries) {
    final sections = {for (final entry in entries) entry.anchor: entry};
    final counts = <String, int>{};
    final first = <String, int>{};
    var current = '';
    void walk(dom.Node node) {
      if (node is dom.Element) {
        final id = node.attributes['id'];
        if (id != null && sections.containsKey(id)) current = id;
        final hit = int.tryParse(node.attributes['data-find-hit'] ?? '');
        if (hit != null && current.isNotEmpty) {
          counts[current] = (counts[current] ?? 0) + 1;
          first.putIfAbsent(current, () => hit);
        }
      }
      for (final child in node.nodes) {
        walk(child);
      }
    }

    walk(document);
    return [
      for (final entry in entries)
        if (counts[entry.anchor] != null)
          ArticleOutlineHits(
              entry: entry,
              firstHit: first[entry.anchor]!,
              count: counts[entry.anchor]!),
    ];
  }
}

class _OutlineCandidate {
  _OutlineCandidate(this.element, this.title,
      {this.explicitLevel, this.numberRank});
  final dom.Element element;
  final String title;
  final int? explicitLevel;
  final int? numberRank;
}
