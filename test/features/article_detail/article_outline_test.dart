import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/article_outline.dart';

void main() {
  test('extracts meaningful headings, keeps hierarchy, and adds stable anchors',
      () {
    final outline = ArticleOutline.parse('''
      <p>intro</p>
      <h1>第一章</h1>
      <h2 id="existing">已有标题</h2>
      <h3>  子标题\n  </h3>
      <h2><span> </span></h2>
      <p>body</p>
    ''');
    expect(outline.entries.map((e) => (e.title, e.level, e.anchor)), [
      ('第一章', 1, 'reeder-outline-0'),
      ('已有标题', 2, 'existing'),
      ('子标题', 3, 'reeder-outline-1'),
    ]);
    expect(outline.markup, contains('id="reeder-outline-0"'));
    expect(outline.markup, contains('id="existing"'));
  });

  test('does not create a directory for ordinary paragraphs', () {
    final outline = ArticleOutline.parse('<p>第一段</p><p>第二段</p>');
    expect(outline.entries, isEmpty);
    expect(outline.markup, contains('第一段'));
  });
}
