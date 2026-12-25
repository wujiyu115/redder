import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/app_icon_service.dart';
import 'package:reeder/features/settings/app_icon_section.dart';
import 'package:reeder/shared/widgets/reeder_list_tile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(
        AppIconService.channel, (call) async => null);
  });

  tearDown(
      () => messenger.setMockMethodCallHandler(AppIconService.channel, null));

  Widget wrap(Widget child) => Directionality(
        textDirection: TextDirection.ltr,
        child: ReederTheme(
          data: lightTheme,
          child: MediaQuery(data: const MediaQueryData(), child: child),
        ),
      );

  int selectedIndex(WidgetTester tester) => tester
      .widgetList<ReederListTile>(find.byType(ReederListTile))
      .toList()
      .indexWhere((tile) => tile.trailing != null);

  testWidgets('shows the icon currently applied by the system', (tester) async {
    messenger.setMockMethodCallHandler(AppIconService.channel,
        (call) async => call.method == 'getIcon' ? 'forest' : null);

    await tester.pumpWidget(wrap(const AppIconSection()));
    await tester.pumpAndSettle();

    final tiles =
        tester.widgetList<ReederListTile>(find.byType(ReederListTile)).toList();
    expect(tiles.map((tile) => tile.title), ['Default', 'Sunset', 'Forest']);
    expect(selectedIndex(tester), 2);
  });

  testWidgets('tapping an icon switches it through the platform channel',
      (tester) async {
    String? requested;
    messenger.setMockMethodCallHandler(AppIconService.channel, (call) async {
      if (call.method == 'getIcon') return 'default';
      if (call.method == 'setIcon') {
        requested = (call.arguments as Map)['icon'] as String?;
      }
      return null;
    });

    await tester.pumpWidget(wrap(const AppIconSection()));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 0);

    await tester.tap(find.text('Sunset'));
    await tester.pumpAndSettle();

    expect(requested, 'sunset');
    expect(selectedIndex(tester), 1);
  });

  testWidgets('keeps the selection when the platform rejects the switch',
      (tester) async {
    messenger.setMockMethodCallHandler(AppIconService.channel, (call) async {
      if (call.method == 'getIcon') return 'default';
      throw PlatformException(code: 'icon_error');
    });

    await tester.pumpWidget(wrap(const AppIconSection()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Forest'));
    await tester.pumpAndSettle();

    expect(selectedIndex(tester), 0);
  });
}
