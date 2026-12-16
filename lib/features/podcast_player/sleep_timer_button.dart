import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_slider.dart';
import 'podcast_controller.dart';

class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final current = ref.watch(sleepTimerProvider);
    final hasChapters = ref
        .watch(podcastControllerProvider.select((s) => s.chapters.isNotEmpty));
    final presets = [10, 15, 30, 45, 60];
    final label = switch (current?.mode) {
      null => text.sleepTimer,
      SleepMode.episode => text.sleepEpisode,
      SleepMode.chapter => text.sleepChapter,
      SleepMode.minutes => text.refreshIntervalMin(current!.minutes),
    };
    return ReederButton.text(
        label: label,
        onPressed: () async {
          final episode = ref.read(podcastControllerProvider).audioUrl;
          final options = {
            if (current != null) text.sleepCancel: null,
            for (final minutes in presets)
              text.refreshIntervalMin(minutes): (
                mode: SleepMode.minutes,
                minutes: minutes
              ),
            text.sleepCustom: (mode: SleepMode.minutes, minutes: 0),
            if (hasChapters)
              text.sleepChapter: (mode: SleepMode.chapter, minutes: 0),
            text.sleepEpisode: (mode: SleepMode.episode, minutes: 0),
          };
          final selected = await ReederDialog.show<String>(
              context: context,
              builder: (ctx) => ReederDialog(
                  title: text.sleepTimer,
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final entry in options.entries)
                      ReederOptionTile(
                          label: entry.key,
                          isSelected: current == entry.value,
                          onTap: () => Navigator.pop(ctx, entry.key)),
                  ]),
                  actions: [ReederDialogAction(label: text.cancel)]));
          if (!context.mounted || selected == null) return;
          final choice = options[selected];
          int? minutes = choice?.minutes ?? 0;
          if (selected == text.sleepCustom) {
            var value = current?.minutes.toDouble() ?? 30.0;
            if (value == 0) value = 30;
            minutes = await ReederDialog.show<int>(
                context: context,
                builder: (ctx) => StatefulBuilder(
                    builder: (ctx, update) => ReederDialog(
                            title: text.sleepCustom,
                            content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(text.refreshIntervalMin(value.round())),
                                  ReederSlider(
                                      value: value,
                                      min: 1,
                                      max: 120,
                                      divisions: 119,
                                      onChanged: (v) =>
                                          update(() => value = v)),
                                ]),
                            actions: [
                              ReederDialogAction(label: text.cancel),
                              ReederDialogAction(
                                  label: text.ok, value: value.round())
                            ])));
          }
          if (!context.mounted ||
              minutes == null ||
              episode != ref.read(podcastControllerProvider).audioUrl) {
            return;
          }
          ref
              .read(podcastControllerProvider.notifier)
              .setSleepTimer(choice?.mode, minutes: minutes);
        });
  }
}
