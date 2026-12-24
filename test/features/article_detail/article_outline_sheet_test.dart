import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/article_outline.dart';
import 'package:reeder/features/article_detail/widgets/article_outline_sheet.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  testWidgets('outline sheet highlights current section and jumps on tap',
      (tester) async {
    final outline = ArticleOutline.parse('<h2>第一节</h2><h2>第二节</h2>');
    String? selected;
    await tester.pumpWidget(ReederTheme(
      data: lightTheme,
      child: CupertinoApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => showArticleOutline(
              context,
              outline,
              (anchor) => selected = anchor,
              currentAnchor: outline.entries.last.anchor,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('第一节'), findsOneWidget);
    expect(find.text('第二节'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('第二节')).style?.color,
      lightTheme.accentColor,
    );
    expect(
      tester.widget<Text>(find.text('第一节')).style?.color,
      lightTheme.primaryTextColor,
    );

    await tester.tap(find.text('第一节'));
    await tester.pumpAndSettle();
    expect(selected, outline.entries.first.anchor);
  });
}
