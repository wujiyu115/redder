import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/dark_theme.dart';
import '../../core/theme/light_theme.dart';
import '../../core/theme/oled_theme.dart';
import '../../data/models/app_settings_helpers.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'app_icon_section.dart';
import 'settings_list.dart';

class ThemeSettingsPage extends ConsumerWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final current = ref.watch(settingsProvider).valueOrNull?.themeMode;
    final l10n = AppLocalizations.of(context)!;

    Widget option(ReederThemeMode mode, String title, String description,
        ReederThemeData sample,
        {bool last = false}) {
      final selected = current == mode;
      return Semantics(
        selected: selected,
        child: ReederListTile(
          title: title,
          subtitle: description,
          leading: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: sample.backgroundColor,
              borderRadius: BorderRadius.circular(AppDimensions.radiusM),
              border: Border.all(
                  color: selected ? theme.accentColor : theme.separatorColor),
            ),
            child: ExcludeSemantics(
                child: Text('Aa',
                    textScaler: TextScaler.noScaling,
                    style: sample.typography.body)),
          ),
          trailing: selected ? Text('✓', style: theme.typography.button) : null,
          showSeparator: !last,
          onTap: () {
            if (!selected) {
              ref.read(settingsProvider.notifier).setThemeMode(mode);
            }
          },
        ),
      );
    }

    return ReederScaffold(
      navBar: ReederNavBar(
          title: l10n.theme, showBackButton: true, onBack: () => context.pop()),
      body: SettingsList(children: [
        SettingsSection(title: l10n.automatic, children: [
          option(
              ReederThemeMode.system,
              l10n.themeSystem,
              l10n.themeSystemDesc,
              MediaQuery.platformBrightnessOf(context) == Brightness.dark
                  ? darkTheme
                  : lightTheme,
              last: true),
        ]),
        SettingsSection(title: l10n.appearance, children: [
          option(ReederThemeMode.light, l10n.themeLight, l10n.themeLightDesc,
              lightTheme),
          option(ReederThemeMode.dark, l10n.themeDark, l10n.themeDarkDesc,
              darkTheme),
          option(ReederThemeMode.oled, l10n.themeOled, l10n.themeOledDesc,
              oledTheme),
          option(ReederThemeMode.darkLight, l10n.themeDarkLight,
              l10n.themeDarkLightDesc, darkTheme,
              last: true),
        ]),
        const AppIconSection(),
      ]),
    );
  }
}
