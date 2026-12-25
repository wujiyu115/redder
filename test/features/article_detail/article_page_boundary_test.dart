import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/widgets/article_paging.dart';

void main() {
  late ScrollController scroll;
  late ArticlePagingState paging;

  Future<void> open(WidgetTester tester, List<Widget> blocks) async {
    final body = GlobalKey();
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(CupertinoApp(
      home: ReederTheme(
        data: lightTheme,
        child: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: ArticlePaging(
              controller: scroll,
              bodyKey: body,
              onExit: null,
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(key: body, children: blocks),
              ),
            ),
          ),
        ),
      ),
    ));
    paging = tester.state(find.byType(ArticlePaging));
  }

  testWidgets('long paragraphs turn on laid-out line boundaries',
      (tester) async {
    await open(tester, [
      const SizedBox(height: 37),
      Text('line\n' * 60, style: const TextStyle(fontSize: 20, height: 1)),
    ]);
    paging.turn(1);
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(197, .1));
    scroll.jumpTo(450);
    await tester.pumpAndSettle();
    paging.turn(-1);
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(257, .1));
  });

  testWidgets('tall images advance by a viewport and stop at the footer',
      (tester) async {
    await open(tester, const [
      SizedBox(height: 170),
      RawImage(width: 200, height: 650),
      SizedBox(height: 50),
    ]);
    for (final expected in [170, 370, 570, 670, 670]) {
      paging.turn(1);
      await tester.pumpAndSettle();
      expect(scroll.offset, expected);
    }
    paging.turn(-1);
    await tester.pumpAndSettle();
    expect(scroll.offset, 570);
  });
}
