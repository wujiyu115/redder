import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../article_detail/widgets/reading_layout_panel.dart';
import '../article_detail/custom_font.dart';
import '../article_detail/reading_layout.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/app_settings_helpers.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/reading_goal_service.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_slider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../article_detail/widgets/voice_picker.dart';
import '../history/reading_goal.dart';
import '../history/usage_meter.dart';
import 'settings_list.dart';

class ReadingSettingsPage extends ConsumerStatefulWidget {
  const ReadingSettingsPage({super.key});

  @override
  ConsumerState<ReadingSettingsPage> createState() =>
      _ReadingSettingsPageState();
}

class _ReadingSettingsPageState extends ConsumerState<ReadingSettingsPage> {
  // Preview locally during a drag. Only the final step needs a database write.
  int? _fontLevel;
  int? _heightLevel;

  Future<void> _pickFont(AppSettingsTableData settings) async {
    final path = await CustomFontRegistry.pickAndLoad();
    if (!mounted || path == null) return;
    final layout = ReadingLayout.load(settings).withCustomFont(path);
    await ref.read(settingsProvider.notifier).saveReadingLayout(layout.save());
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(settingsProvider.notifier);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.reading,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: ref.watch(settingsProvider).when(
            loading: () => Center(child: Text(l10n.loading)),
            error: (_, __) => Center(child: Text(l10n.failedToLoadSettings)),
            data: (s) {
              final preview = s.copyWith(
                  fontSizeLevel: _fontLevel, lineHeightLevel: _heightLevel);
              return SettingsList(children: [
                SettingsSection(children: [
                  Padding(
                    padding: const EdgeInsets.all(AppDimensions.spacing),
                    child: Column(children: [
                      _slider(
                        l10n.fontSize,
                        (v) =>
                            '${s.copyWith(fontSizeLevel: v).fontSize.toInt()} pt',
                        preview.fontSizeLevel,
                        6,
                        (v) => setState(() => _fontLevel = v),
                        (v) async {
                          await notifier.setFontSizeLevel(v);
                          if (mounted && _fontLevel == v) {
                            setState(() => _fontLevel = null);
                          }
                        },
                      ),
                      _slider(
                        l10n.lineHeight,
                        (v) => '${s.copyWith(lineHeightLevel: v).lineHeight}×',
                        preview.lineHeightLevel,
                        4,
                        (v) => setState(() => _heightLevel = v),
                        (v) async {
                          await notifier.setLineHeightLevel(v);
                          if (mounted && _heightLevel == v) {
                            setState(() => _heightLevel = null);
                          }
                        },
                      ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppDimensions.spacingM),
                        decoration: BoxDecoration(
                          color: theme.isDark
                              ? theme.backgroundColor
                              : theme.secondaryBackgroundColor,
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusM),
                        ),
                        child: Text(l10n.previewText,
                            style: theme.typography.body.copyWith(
                                fontSize: preview.fontSize,
                                height: preview.lineHeight)),
                      ),
                    ]),
                  ),
                ]),
                SettingsSection(title: l10n.reading, children: [
                  ReederListTile(
                    title: l10n.customFont,
                    subtitle:
                        s.readingLayout?.contains('customFontPath') == true
                            ? l10n.customFontSelected
                            : l10n.customFontHint,
                    showDisclosure: true,
                    onTap: () => _pickFont(s),
                  ),
                  ReederListTile(
                    title: l10n.readingLayout,
                    showDisclosure: true,
                    onTap: () => showReadingLayout(context, ref),
                  ),
                  ReederListTile(
                    title: l10n.chooseVoice,
                    subtitle: l10n.voiceSelectionHint,
                    showDisclosure: true,
                    onTap: () => showVoices(context, ref),
                  ),
                  SettingsToggle(
                    title: l10n.bionicReading,
                    subtitle: l10n.bionicReadingDesc,
                    value: s.bionicReading,
                    onChanged: (_) => notifier.toggleBionicReading(),
                  ),
                  SettingsToggle(
                    title: l10n.fullscreenReading,
                    subtitle: l10n.fullscreenReadingDesc,
                    value: s.defaultFullscreenReading,
                    onChanged: (_) => notifier.toggleDefaultFullscreenReading(),
                    last: true,
                  ),
                ]),
                if (ref.watch(activeAccountIdProvider)
                    case AsyncData(value: final account))
                  _ReadingGoalSection(account: account),
                SettingsSection(title: l10n.podcastPlayback, children: [
                  SettingsPicker<double>(
                    title: l10n.playbackSpeedDefault,
                    value: s.playbackSpeed,
                    options: const [0.75, 1, 1.25, 1.5, 1.75, 2],
                    label: (v) =>
                        '${v.toString().replaceFirst(RegExp(r'\.0$'), '')}×',
                    onChanged: notifier.setPlaybackSpeed,
                  ),
                  SettingsPicker<int>(
                    title: l10n.skipForward,
                    value: s.skipForwardSeconds,
                    options: const [10, 15, 30, 45, 60],
                    label: (v) => '${v}s',
                    onChanged: notifier.setSkipForwardSeconds,
                  ),
                  SettingsPicker<int>(
                    title: l10n.skipBackward,
                    value: s.skipBackwardSeconds,
                    options: const [5, 10, 15, 30],
                    label: (v) => '${v}s',
                    onChanged: notifier.setSkipBackwardSeconds,
                    last: true,
                  ),
                ]),
              ]);
            },
          ),
    );
  }

  Widget _slider(String title, String Function(int) format, int level,
      int steps, ValueChanged<int> preview, ValueChanged<int> save) {
    final label = format(level);
    final theme = ReederTheme.of(context);
    void change(int value) {
      preview(value);
      save(value);
    }

    return Semantics(
      label: title,
      value: label,
      increasedValue: level < steps ? format(level + 1) : null,
      decreasedValue: level > 0 ? format(level - 1) : null,
      onIncrease: level < steps ? () => change(level + 1) : null,
      onDecrease: level > 0 ? () => change(level - 1) : null,
      excludeSemantics: true,
      child: Column(children: [
        Row(children: [
          Expanded(child: Text(title, style: theme.typography.body)),
          Text(label, style: theme.typography.button),
        ]),
        ReederSlider(
          value: level.toDouble(),
          max: steps.toDouble(),
          divisions: steps,
          onChanged: (v) => preview(v.round()),
          onChangeEnd: (v) => save(v.round()),
        ),
      ]),
    );
  }
}

class _ReadingGoalSection extends ConsumerWidget {
  const _ReadingGoalSection({required this.account});

  final int? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ReadingGoalText.of(context);
    final service = ref.watch(readingGoalServiceProvider);
    final goal = ref.watch(readingGoalProvider(account)).valueOrNull;
    if (goal == null) return const SizedBox.shrink();
    final progress =
        ref.watch(readingGoalProgressProvider(account)).valueOrNull;

    Future<void> save(ReadingGoalSettings next) async {
      await service.save(account, next);
      if (!context.mounted) return;
      ref.invalidate(readingGoalProvider(account));
      ref.invalidate(readingGoalProgressProvider(account));
    }

    Future<void> pickTime() async {
      final l10n = AppLocalizations.of(context)!;
      var minute = goal.dailyReminderMinute;
      final accepted = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(
          title: text.reminderTime,
          width: 340,
          content: SizedBox(
              height: 180,
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.time,
                use24hFormat: true,
                initialDateTime:
                    DateTime(2000, 1, 1, 0, goal.dailyReminderMinute),
                onDateTimeChanged: (value) =>
                    minute = value.hour * 60 + value.minute,
              )),
          actions: [
            ReederDialogAction(label: l10n.cancel),
            ReederDialogAction(label: l10n.save, value: true, isDefault: true),
          ],
        ),
      );
      if (accepted == true && context.mounted) {
        await save(goal.copyWith(dailyReminderMinute: minute));
      }
    }

    final options = {
      ...ReadingGoalService.minuteOptions,
      goal.dailyMinutes,
    }.toList()
      ..sort();
    final subtitle = progress == null
        ? null
        : '${text.progressValue(progress.readMinutes, progress.goalMinutes)}'
            '${progress.completed ? ' · ${text.completed}' : ''}';
    return SettingsSection(title: text.sectionTitle, children: [
      SettingsPicker<int>(
        title: text.goal,
        subtitle: subtitle,
        value: goal.dailyMinutes,
        options: options,
        label: text.minutes,
        onChanged: (minutes) => save(goal.copyWith(dailyMinutes: minutes)),
      ),
      SettingsToggle(
        title: text.reminder,
        subtitle: text.reminderDesc,
        value: goal.reminderEnabled,
        onChanged: (enabled) async {
          await save(goal.copyWith(reminderEnabled: enabled));
          if (enabled) {
            await NotificationService.instance.requestPermissions();
          }
        },
      ),
      SettingsToggle(
        title: text.dailyReminder,
        value: goal.dailyReminderEnabled,
        onChanged: (enabled) async {
          await save(goal.copyWith(dailyReminderEnabled: enabled));
          if (enabled &&
              !await NotificationService.instance.requestPermissions() &&
              context.mounted) {
            ReederToast.show(context, text.denied, isError: true);
          }
        },
      ),
      ReederListTile(
        title: text.reminderTime,
        showSeparator: false,
        showDisclosure: true,
        trailing: Text(
            '${(goal.dailyReminderMinute ~/ 60).toString().padLeft(2, '0')}:'
            '${(goal.dailyReminderMinute % 60).toString().padLeft(2, '0')}'),
        onTap: pickTime,
      ),
    ]);
  }
}
