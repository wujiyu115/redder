import 'package:html/parser.dart' as html_parser;

class ArticleOutlineEntry {
  const ArticleOutlineEntry(
      {required this.title, required this.level, required this.anchor});
  final String title;
  final int level;
  final String anchor;
}

class ArticleOutline {
  ArticleOutline._(this.markup, this.entries);
  final String markup;
  final List<ArticleOutlineEntry> entries;

  factory ArticleOutline.parse(String source) {
    final document = html_parser.parseFragment(source);
    final entries = <ArticleOutlineEntry>[];
    var index = 0;
    for (final element in document.querySelectorAll('h1,h2,h3,h4,h5,h6')) {
      final title = element.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty) continue;
      final anchor = element.id.trim().isEmpty
          ? 'reeder-outline-${index++}'
          : element.id.trim();
      element.id = anchor;
      entries.add(ArticleOutlineEntry(
          title: title,
          level: int.parse(element.localName!.substring(1)),
          anchor: anchor));
    }
    return ArticleOutline._(document.outerHtml, entries);
  }
}
