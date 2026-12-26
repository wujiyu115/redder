import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/article_find_scroll.dart';
import 'package:reeder/features/article_detail/article_outline.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';

const _source = '''
<p>前言 没有命中</p>
<h2>第一节</h2><p>关键词 一次，关键词 两次。</p>
<h2>第二节</h2><p>这一节没有。</p>
<h2>第三节</h2><p>关键词 三次。</p>''';

void main() {
  test('counts find hits per outline section and jumps to the first one', () {
    final matches = ArticleMatches('标题', _source, '关键词');
    expect(matches.count, 3);
    final outline = ArticleOutline.parse(matches.content);
    expect(outline.entries.map((entry) => entry.title), ['第一节', '第二节', '第三节']);

    final byTitle = {for (final hit in outline.hits) hit.entry.title: hit};
    expect(byTitle.keys, containsAll(['第一节', '第三节']));
    expect(byTitle['第一节']!.count, 2);
    expect(byTitle['第一节']!.firstHit, 0);
    expect(byTitle['第三节']!.count, 1);
    expect(byTitle['第三节']!.firstHit, 2);

    // Tapping a section moves the active hit into it.
    matches.move(byTitle['第三节']!.firstHit - matches.index);
    expect(matches.index, 2);
    expect(matches.inTitle, isFalse);

    // Sections are a subset of the hits, never more.
    expect(
        outline.hits.fold<int>(0, (sum, hit) => sum + hit.count),
        lessThanOrEqualTo(matches.count));
  });

  test('hits before the first section belong to no section', () {
    final matches = ArticleMatches(
        '标题', '<p>关键词 在正文之前</p><h2>第一节</h2><p>也没有。</p>', '关键词');
    expect(matches.count, 1);
    expect(ArticleOutline.parse(matches.content).hits, isEmpty);
  });

  testWidgets('closing find restores the reading offset', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final memory = FindScrollMemory();

    Widget content(double itemHeight) => Directionality(
          textDirection: TextDirection.ltr,
          child: ListView.builder(
            controller: controller,
            itemCount: 40,
            itemBuilder: (_, index) =>
                SizedBox(height: itemHeight, child: Text('$index')),
          ),
        );

    await tester.pumpWidget(content(50));
    controller.jumpTo(700);
    await tester.pump();
    expect(controller.offset, 700);

    // Opening find: the content is replaced and collapses for a few frames.
    memory.remember(controller);
    await tester.pumpWidget(content(0));
    await tester.pump();
    expect(controller.offset, 0);

    // Closing find: the rebuilt document grows back, then the offset returns.
    memory.restore(controller);
    await tester.pumpWidget(content(50));
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, 700);
  });
}
