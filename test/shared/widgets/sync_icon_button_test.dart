import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_nav_bar.dart';
import 'package:reeder/shared/widgets/sync_icon_button.dart';

void main() {
  Widget host(SyncIconButton button) => CupertinoApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ReederTheme(
          data: lightTheme,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 320,
              child: ReederNavBar(
                title: '美团技术团队',
                actions: [button],
              ),
            ),
          ),
        ),
      );

  testWidgets('automatic sync has a readable status and prevents a second tap',
      (tester) async {
    var refreshes = 0;
    Widget page(bool active) => host(SyncIconButton(
          onSync: () async => refreshes++,
          externalActive: active,
        ));
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(page(true));

    expect(find.text('同步中…'), findsOneWidget);
    expect(find.bySemanticsLabel('同步中…'), findsOneWidget);
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.text('美团技术团队'), findsOneWidget);
    await tester.tap(find.text('同步中…'));
    expect(refreshes, 0);

    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('同步中…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('同步中…'), findsNothing);
    expect(find.text('↻'), findsOneWidget);
  });

  testWidgets('fast manual refresh shows progress before reporting failure',
      (tester) async {
    await tester.pumpWidget(host(SyncIconButton(
      onSync: () async => throw StateError('Unavailable'),
      successMessage: '刷新完成',
      errorMessage: '刷新失败',
    )));
    await tester.tap(find.text('↻'));
    await tester.pump();
    expect(find.text('同步中…'), findsOneWidget);
    expect(find.text('刷新失败'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('同步中…'), findsNothing);
    expect(find.text('刷新失败'), findsOneWidget);
    expect(find.text('刷新完成'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
