import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/app_settings_helpers.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'settings_list.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;

    Widget link(
        String path, String title, String? detail, IconData icon, Color color,
        {bool last = false}) {
      return ReederListTile(
        title: title,
        subtitle: detail,
        leading: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(8)),
          child: Icon(icon, size: 19, color: const Color(0xFFFFFFFF)),
        ),
        showDisclosure: true,
        showSeparator: !last,
        onTap: () => context.push('/settings/$path'),
      );
    }

    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.settings,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: ref.watch(settingsProvider).when(
            loading: () => Center(child: Text(l10n.loading)),
            error: (e, _) =>
                Center(child: Text(l10n.errorWithMessage(e.toString()))),
            data: (settings) {
              final mode = switch (settings.themeMode) {
                ReederThemeMode.light => l10n.themeLight,
                ReederThemeMode.dark => l10n.themeDark,
                ReederThemeMode.oled => l10n.themeOled,
                ReederThemeMode.darkLight => l10n.themeDarkLight,
                ReederThemeMode.system => l10n.themeSystem,
              };
              final order = settings.sortOrder == 'oldest'
                  ? l10n.oldestFirst
                  : l10n.newestFirst;
              return SettingsList(children: [
                SettingsSection(title: l10n.appearanceAndReading, children: [
                  link(
                      'theme',
                      l10n.theme,
                      mode,
                      CupertinoIcons.circle_lefthalf_fill,
                      const Color(0xFF6258CC)),
                  link(
                      'reading',
                      l10n.reading,
                      '${settings.fontSize.toInt()} pt  ·  ${l10n.lineHeight} ${settings.lineHeight}×',
                      CupertinoIcons.textformat,
                      theme.accentColor),
                  link(
                      'timeline',
                      l10n.timeline,
                      '$order  ·  ${settings.hideReadArticles ? l10n.unread : l10n.all}',
                      CupertinoIcons.list_bullet,
                      const Color(0xFF168B82),
                      last: true),
                ]),
                SettingsSection(title: l10n.accountsAndData, children: [
                  link(
                      'accounts',
                      l10n.syncAccounts,
                      l10n.syncAccountsDesc,
                      CupertinoIcons.person_crop_circle,
                      const Color(0xFF3675CE)),
                  link('data', l10n.dataAndStorage, l10n.dataAndStorageDesc,
                      CupertinoIcons.square_stack, const Color(0xFFCF7623)),
                  link('feed-health', l10n.feedHealth, null,
                      CupertinoIcons.waveform_path_ecg, const Color(0xFF168B82),
                      last: true),
                ]),
                SettingsSection(children: [
                  link('about', l10n.aboutReeder, null,
                      CupertinoIcons.info_circle, const Color(0xFF717888),
                      last: true),
                ]),
                SettingsSection(children: [
                  ReederListTile(
                    title: l10n.resetAllSettings,
                    titleColor: theme.destructiveColor,
                    leading: Icon(CupertinoIcons.arrow_counterclockwise,
                        color: theme.destructiveColor),
                    showSeparator: false,
                    onTap: () => _confirmReset(context, ref, l10n),
                  ),
                ]),
              ]);
            },
          ),
    );
  }

  Future<void> _confirmReset(
      BuildContext context, WidgetRef ref, AppLocalizations l10n) async {
    final confirmed = await ReederDialog.show<bool>(
      context: context,
      builder: (_) => ReederDialog(
        title: l10n.resetAllSettings,
        message: l10n.resetSettingsMessage,
        actions: [
          ReederDialogAction(label: l10n.cancel, isDefault: true),
          ReederDialogAction(
              label: l10n.reset, isDestructive: true, value: true),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(settingsProvider.notifier).resetToDefaults();
    } catch (e) {
      if (context.mounted) {
        ReederToast.show(context, l10n.errorWithMessage(e.toString()),
            isError: true);
      }
    }
  }
}
