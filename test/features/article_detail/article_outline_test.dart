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

  test('detects numbered headings beyond h1-h6 and keeps their depth', () {
    final outline = ArticleOutline.parse('''
      <h1>文章标题</h1>
      <p>正文第一段</p>
      <p>一、背景</p>
      <p>（一）起因</p>
      <p>1. 细节</p>
      <p>1.1 更深一层</p>
      <p>2. 这是一句普通正文，不应该成为目录。</p>
      <ul><li>1. 列表项</li></ul>
      <p>2024年回顾</p>
    ''');
    expect(outline.entries.map((e) => (e.title, e.level)), [
      ('文章标题', 1),
      ('一、背景', 2),
      ('（一）起因', 3),
      ('1. 细节', 4),
      ('1.1 更深一层', 5),
    ]);
    expect(outline.entries.map((e) => e.anchor), [
      'reeder-outline-0',
      'reeder-outline-1',
      'reeder-outline-2',
      'reeder-outline-3',
      'reeder-outline-4',
    ]);
  });

  test('detects clear subtitles without treating prose bold as headings', () {
    final outline = ArticleOutline.parse('''
      <h2>章节</h2>
      <p><strong>小标题</strong></p>
      <p><strong>另一个小标题</strong></p>
      <p><strong>这是一句完整的正文。</strong></p>
      <p><strong>粗体开头</strong>后面跟着普通正文</p>
      <div class="section-title">样式小标题</div>
      <p style="font-weight: 700">样式粗体</p>
      <p role="heading" aria-level="4">无障碍标题</p>
      <p>普通段落</p>
    ''');
    expect(outline.entries.map((e) => (e.title, e.level)), [
      ('章节', 2),
      ('小标题', 3),
      ('另一个小标题', 3),
      ('样式小标题', 3),
      ('样式粗体', 3),
      ('无障碍标题', 4),
    ]);
    expect(outline.markup, contains('<p id="reeder-outline-1"><strong>小标题'));
    expect(outline.markup, contains('<div class="section-title" id='));
  });

  test('ignores hidden headings and navigation chrome', () {
    final outline = ArticleOutline.parse('''
      <h1 style="display: none">隐藏标题</h1>
      <nav><h2>导航标题</h2></nav>
      <p hidden><strong>隐藏小标题</strong></p>
      <figure><figcaption><strong>图注</strong></figcaption></figure>
      <p><strong>可见小标题</strong></p>
    ''');
    expect(outline.entries.map((e) => e.title), ['可见小标题']);
  });

  test('keeps anchors unique when source ids collide', () {
    final outline = ArticleOutline.parse('''
      <p id="dup">1. 第一节</p>
      <p id="dup">2. 第二节</p>
      <h2 id="reeder-outline-0">已有锚点</h2>
      <p>3. 第三节</p>
    ''');
    expect(outline.entries.map((e) => (e.title, e.anchor)), [
      ('1. 第一节', 'dup'),
      ('2. 第二节', 'reeder-outline-1'),
      ('已有锚点', 'reeder-outline-0'),
      ('3. 第三节', 'reeder-outline-2'),
    ]);
    final ids = RegExp(r'\sid="([^"]+)"')
        .allMatches(outline.markup)
        .map((m) => m.group(1))
        .toList();
    expect(ids.toSet().length, ids.length);
  });

  test('matches visible paragraphs even when headings have scrolled away', () {
    final long = 'Long article paragraph ' * 8;
    final outline = ArticleOutline.parse('<p>Intro</p>'
        '<h2 id="one">First</h2><p>Repeated</p><p>$long</p>'
        '<p><b>Second</b></p><p>Some <a href="/">link</a></p><p>Repeated</p>');
    final second = outline.entries.last.anchor;
    expect(outline.anchorForParagraph('Intro'), isNull);
    expect(outline.anchorForParagraph(null), isNull);
    expect(outline.anchorForParagraph('First'), 'one');
    expect(outline.anchorForParagraph(long.substring(0, 100)), 'one');
    expect(outline.anchorForParagraph('Second'), second);
    expect(outline.anchorForParagraph('Some link', progress: 0), second);
    expect(outline.anchorForParagraph('Repeated', progress: 0), 'one');
    expect(outline.anchorForParagraph('Repeated', progress: 1), second);
  });
}
