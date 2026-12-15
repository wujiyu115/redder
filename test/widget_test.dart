// Basic smoke test for the Reeder app.
//
// Verifies that the app can be instantiated and rendered
// without throwing any errors.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/widgets.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/shared/providers/theme_provider.dart';
import 'package:reeder/features/settings/settings_page.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';

void main() {
  setUpAll(() async {
    // Initialize an in-memory database for testing
    await AppDatabase.initializeForTesting();
  });

  tearDownAll(() async {
    await AppDatabase.shutdown();
  });

  testWidgets('theme changes preserve the open settings route and navigator',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go('/settings');
    await tester.pumpAndSettle();
    final navigator = tester.state(find.byType(Navigator));
    container
        .read(themeModeProvider.notifier)
        .setThemeMode(ReederThemeMode.dark);
    await tester.pump();
    expect(find.byType(Navigator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(Navigator)), same(navigator));
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(ReederTheme.of(tester.element(find.byType(SettingsPage))).isDark,
        isTrue);
  });

  testWidgets('ReederApp smoke test - app renders without errors',
      (WidgetTester tester) async {
    // Build the app wrapped in ProviderScope and trigger a frame.
    await tester.pumpWidget(
      const ProviderScope(
        child: ReederApp(),
      ),
    );

    // Verify the app renders without throwing.
    expect(tester.takeException(), isNull);
  });
}
