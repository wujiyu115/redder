import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/repositories/settings_repository.dart';
import 'package:reeder/features/settings/timeline_settings_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/avatar_style_preference.dart';
import 'package:reeder/shared/widgets/reeder_option_tile.dart';

void main() {
  setUp(() async {
    await AppDatabase.initializeForTesting();
  });

  tearDown(() async {
    await AppDatabase.shutdown();
  });

  Future<void> pumpPage(WidgetTester tester, {Locale locale = const Locale('zh')}) async {
    await tester.pumpWidget(ProviderScope(
      child: ReederTheme(
        data: lightTheme,
        child: CupertinoApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const TimelineSettingsPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  bool selected(WidgetTester tester, String name) => tester
      .widget<ReederOptionTile>(find.byKey(ValueKey('avatar-style-$name')))
      .isSelected;

  testWidgets('avatar style choice persists without clobbering settings',
      (tester) async {
    await SettingsRepository().setSortOrder('oldest');
    await pumpPage(tester);
    expect(selected(tester, 'rounded'), isTrue);
    expect(selected(tester, 'circle'), isFalse);
    expect(selected(tester, 'square'), isFalse);

    final circle = find.byKey(const ValueKey('avatar-style-circle'));
    await tester.scrollUntilVisible(circle, 200);
    await tester.tap(circle);
    await tester.pumpAndSettle();
    expect(selected(tester, 'circle'), isTrue);
    final savedCircle = await SettingsRepository().getSettings();
    expect(savedCircle.avatarStyle, 'circle');
    expect(savedCircle.sortOrder, 'oldest');

    // Fresh provider tree reads the persisted value back.
    await pumpPage(tester);
    expect(selected(tester, 'circle'), isTrue);

    final square = find.byKey(const ValueKey('avatar-style-square'));
    await tester.ensureVisible(square);
    await tester.pumpAndSettle();
    await tester.tap(square);
    await tester.pumpAndSettle();
    expect(selected(tester, 'square'), isTrue);
    expect((await SettingsRepository().getSettings()).avatarStyle, 'square');
    expect(AvatarStyle.fromStored(null), AvatarStyle.rounded);
    expect(AvatarStyle.fromStored('unknown'), AvatarStyle.rounded);
  });

  testWidgets('avatar style labels follow the active locale', (tester) async {
    await pumpPage(tester, locale: const Locale('en'));
    await tester.scrollUntilVisible(find.text('AVATAR STYLE'), 200);
    await tester.pumpAndSettle();
    expect(find.text('AVATAR STYLE'), findsOneWidget);
    expect(find.text('Rounded'), findsOneWidget);
    expect(find.text('Circle'), findsOneWidget);
    expect(find.text('Square'), findsOneWidget);
  });
}
