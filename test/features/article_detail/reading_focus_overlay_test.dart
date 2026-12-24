import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/widgets/reading_focus_overlay.dart';

void main() {
  testWidgets('reading ruler follows actual paragraph bounds after scrolling',
      (tester) async {
    final body = GlobalKey();
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
          child: SizedBox(
        width: 300,
        height: 200,
        child: Stack(fit: StackFit.expand, children: [
          SingleChildScrollView(
              controller: controller,
              child: Column(key: body, children: const [
                SizedBox(height: 80),
                Text('One\nTwo', style: TextStyle(fontSize: 20, height: 1)),
                SizedBox(height: 60),
                Text('Three\nFour\nFive',
                    style: TextStyle(fontSize: 20, height: 1)),
                SizedBox(height: 200),
              ])),
          ReadingFocusOverlay(bodyKey: body, controller: controller),
        ]),
      )),
    ));
    final overlay = find.descendant(
        of: find.byType(ReadingFocusOverlay),
        matching: find.byType(CustomPaint));
    expect(
        overlay,
        paints
          ..rect(rect: const Rect.fromLTRB(0, 0, 300, 80))
          ..rect(rect: const Rect.fromLTRB(0, 120, 300, 200)));
    controller.jumpTo(110);
    await tester.pump();
    expect(
        overlay,
        paints
          ..rect(rect: const Rect.fromLTRB(0, 0, 300, 70))
          ..rect(rect: const Rect.fromLTRB(0, 130, 300, 200)));
  });
}
