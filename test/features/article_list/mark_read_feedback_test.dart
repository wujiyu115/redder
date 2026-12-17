import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_list/widgets/timeline_control_button.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  Future<void> confirm(WidgetTester tester, Completer<bool> result) async {
    const key = Key('source');
    await tester.pumpWidget(ReederTheme(
      data: lightTheme,
      child: const CupertinoApp(
        locale: Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SizedBox(key: key),
      ),
    ));
    final context = tester.element(find.byKey(key));
    unawaited(confirmMarkAllRead(context, '新闻', () => result.future));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部标为已读').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('正在标为已读…'), findsNothing);
  }

  testWidgets('a quick mark shows only the result', (tester) async {
    final result = Completer<bool>();
    await confirm(tester, result);
    result.complete(false);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('正在标为已读…'), findsNothing);
    expect(find.text('已标为已读'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  for (final (pending, message) in [
    (false, '已标为已读'),
    (true, '已标为已读，待同步'),
    (null, '无法将文章标为已读'),
  ]) {
    testWidgets('slow mark keeps feedback until $message', (tester) async {
      final result = Completer<bool>();
      await confirm(tester, result);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('正在标为已读…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      if (pending == null) {
        result.completeError(StateError('write failed'));
      } else {
        result.complete(pending);
      }
      await tester.pumpAndSettle();
      expect(find.text('正在标为已读…'), findsNothing);
      expect(find.text(message), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  }
}
