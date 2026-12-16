import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/services/podcast_service.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../settings/settings_list.dart';
import 'podcast_controller.dart';

Future<void> editShowSettings(
    BuildContext context, WidgetRef ref, FeedItem item) async {
  final text = AppLocalizations.of(context)!;
  final controller = ref.read(podcastControllerProvider.notifier);
  final defaults = PodcastPreference(
      feedId: item.feedId,
      intro: 0,
      outro: 0,
      rewind: 0,
      autoQueue: false,
      downloadLimit: 0,
      skipSilence: false,
      enhanceVoice: false,
      levelVolume: false,
      cleanPlayed: false);
  try {
    final dynamics = await PodcastService.supportsDynamics();
    var prefs = await controller.preferences(item.feedId) ?? defaults;
    if (!context.mounted || ref.read(accountSwitchProvider) != item.accountId) {
      return;
    }
    final result = await ReederDialog.show<PodcastPreference>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
              Widget time(String title, int value, ValueChanged<int> change) =>
                  SettingsPicker<int>(
                      title: title,
                      value: value,
                      options: const [
                        0,
                        5,
                        10,
                        15,
                        20,
                        30,
                        45,
                        60,
                        90,
                        120,
                        180,
                        300
                      ],
                      label: DateFormatter.duration,
                      onChanged: (seconds) => update(() => change(seconds)));
              return ReederDialog(
                  width: 380,
                  title: text.showSettings,
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    SettingsPicker<double>(
                        title: text.showSpeed,
                        value: prefs.speed ?? 0,
                        options: const [0, ...PodcastService.availableSpeeds],
                        label: (s) => s == 0 ? text.showDefault : '$s×',
                        onChanged: (s) => update(() => prefs =
                            prefs.copyWith(speed: Value(s == 0 ? null : s)))),
                    if (PodcastService.canSkipSilence)
                      SettingsToggle(
                          title: text.skipSilence,
                          value: prefs.skipSilence,
                          onChanged: (v) => update(
                              () => prefs = prefs.copyWith(skipSilence: v))),
                    if (dynamics) ...[
                      SettingsToggle(
                          title: text.enhanceVoice,
                          value: prefs.enhanceVoice,
                          onChanged: (v) => update(
                              () => prefs = prefs.copyWith(enhanceVoice: v))),
                      SettingsToggle(
                          title: text.levelVolume,
                          value: prefs.levelVolume,
                          onChanged: (v) => update(
                              () => prefs = prefs.copyWith(levelVolume: v))),
                    ],
                    time(text.skipIntro, prefs.intro,
                        (v) => prefs = prefs.copyWith(intro: v)),
                    time(text.skipOutro, prefs.outro,
                        (v) => prefs = prefs.copyWith(outro: v)),
                    time(text.resumeRewind, prefs.rewind,
                        (v) => prefs = prefs.copyWith(rewind: v)),
                    SettingsToggle(
                        title: text.autoQueue,
                        value: prefs.autoQueue,
                        onChanged: (v) =>
                            update(() => prefs = prefs.copyWith(autoQueue: v))),
                    SettingsPicker<int>(
                      title: text.autoDownload,
                      value: prefs.downloadLimit,
                      options: const [0, 1, 3, 5, 10, 20],
                      label: (n) => n == 0 ? text.never : text.keepLatest(n),
                      onChanged: (n) => update(
                          () => prefs = prefs.copyWith(downloadLimit: n)),
                    ),
                    if (prefs.downloadLimit > 0)
                      SettingsToggle(
                        title: text.cleanPlayed,
                        value: prefs.cleanPlayed,
                        onChanged: (value) => update(
                            () => prefs = prefs.copyWith(cleanPlayed: value)),
                      ),
                    ReederOptionTile(
                        label: text.reset,
                        isSelected: false,
                        onTap: () => update(() => prefs = defaults)),
                  ]),
                  actions: [
                    ReederDialogAction(label: text.cancel),
                    ReederDialogAction(
                        label: text.save, value: prefs, isDefault: true)
                  ]);
            }));
    if (result == null ||
        !context.mounted ||
        ref.read(accountSwitchProvider) != item.accountId) {
      return;
    }
    await controller.savePreferences(result, item.accountId);
  } catch (_) {
    if (context.mounted) {
      ReederToast.show(context, text.showSaveFailed, isError: true);
    }
  }
}
