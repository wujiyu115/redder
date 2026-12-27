import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/article_summary.dart';
import 'package:reeder/features/article_detail/widgets/article_summary_sheet.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  const quote = 'The observatory opened for visitors today.';
  const extra = 'The museum publishes a free guide for every visitor.';

  test('selects intact sentences across the article, ignoring non-prose',
      () async {
    const source = '<nav>这里是一个不属于文章的导航链接。</nav>'
        '<h2>这里是一个不属于正文的文章标题。</h2>'
        '<p hidden>这里是一个被隐藏的文章段落。</p>'
        '<div aria-hidden="true"><p>另一处隐藏起来的文章段落。</p></div>'
        '<p style="display:none">不可见的内容不能包含在摘要里。</p>'
        '<pre>这里是一段不应该被提取的代码。</pre>'
        '<p>这里是第一段的背景介绍。研究团队将<em>观测</em>结果公开发布。</p>'
        '<p>Dr. Smith measured 3.5 metres &amp; checked again. $extra</p>'
        '<p>专家表示：“这将改善后续的观测工作。”最后这一段没有结束标点</p>';
    final lines = await ArticleSummarySentence.extract('观测', source);
    expect(lines.map((line) => line.text), [
      '研究团队将观测结果公开发布。',
      'Dr. Smith measured 3.5 metres & checked again.',
      '专家表示：“这将改善后续的观测工作。”',
    ]);
    for (final line in lines) {
      final matches = await line.locate('观测', source);
      expect(matches!.count, 1);
      expect(matches.source, source);
      expect(matches.content, contains('id="${matches.anchor}"'));
    }
  });

  test('empty, short and incomplete text never yields invented or cut lines',
      () async {
    for (final source in [
      '',
      '<img src="offline">',
      '<p>$quote</p>',
      '<p>$quote $quote</p>',
      '<p>........................</p><p>012345678901!</p>',
      '<p>${'超长' * 200}。$extra</p>',
      '<p>Do not join across</p><p>unrelated paragraphs</p>'
    ]) {
      expect(await ArticleSummarySentence.extract('', source), isEmpty);
    }
  });

  test('long documents preserve the exact body occurrence across isolates',
      () async {
    final source = '<h2>$quote</h2><p>$extra $quote</p>'
        '<p>${'filler ' * 4000}</p><p>The <b>observatory</b> opened for visitors today.</p>';
    final line = (await ArticleSummarySentence.extract(quote, source)).single;
    expect(line.text, quote);
    final hits = await line.locate(quote, source);
    expect(hits!.index, 3);
    expect(hits.count, 4);
    expect(hits.inTitle, isFalse);
    expect(hits.fraction, greaterThan(.9));
    expect(hits.markedTitle, isNotNull);
    expect(await line.locate(quote, '<p>$quote</p>'), isNull);
  });

  testWidgets('short article sheet explains why there are no excerpts',
      (tester) async {
    await tester.pumpWidget(ReederTheme(
      data: lightTheme,
      child: CupertinoApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
            builder: (context) => CupertinoButton(
                  onPressed: () => showArticleSummary(context, '', ''),
                  child: const Text('open'),
                )),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('摘录式摘要'), findsOneWidget);
    expect(find.textContaining('没有足够的完整句子'), findsOneWidget);
  });
}
