import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import 'podcast_controller.dart';

class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final current = ref.watch(sleepTimerProvider);
    final label = switch (current?.mode) {
      null => text.sleepTimer,
      SleepMode.episode => text.sleepEpisode,
      SleepMode.chapter => text.sleepChapter,
      SleepMode.minutes => text.refreshIntervalMin(current!.minutes),
    };
    return ReederButton.text(
      label: label,
      onPressed: () async {
        final episode = ref.read(podcastControllerProvider);
        final choice =
            await ReederDialog.show<({SleepMode? mode, int minutes})>(
          context: context,
          builder: (_) => _SleepTimerDialog(
            initialMinutes:
                current?.mode == SleepMode.minutes ? current!.minutes : 30,
            hasTimer: current != null,
            hasChapters: episode.chapters.isNotEmpty,
          ),
        );
        if (!context.mounted ||
            choice == null ||
            episode.audioUrl != ref.read(podcastControllerProvider).audioUrl) {
          return;
        }
        ref
            .read(podcastControllerProvider.notifier)
            .setSleepTimer(choice.mode, minutes: choice.minutes);
      },
    );
  }
}

class _SleepTimerDialog extends StatefulWidget {
  final int initialMinutes;
  final bool hasTimer;
  final bool hasChapters;

  const _SleepTimerDialog(
      {required this.initialMinutes,
      required this.hasTimer,
      required this.hasChapters});

  @override
  State<_SleepTimerDialog> createState() => _SleepTimerDialogState();
}

class _SleepTimerDialogState extends State<_SleepTimerDialog> {
  static const _max = 120;
  late int minutes = widget.initialMinutes;
  late final ruler =
      PageController(initialPage: minutes - 1, viewportFraction: 1 / 21);

  @override
  void dispose() {
    ruler.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final text = AppLocalizations.of(context)!;
    final value = text.refreshIntervalMin(minutes);
    Widget shortcut(String label, SleepMode? mode) => ReederButton(
          label: label,
          color: mode == null ? theme.destructiveColor : theme.accentColor,
          padding: const EdgeInsets.symmetric(vertical: 12),
          onPressed: () => Navigator.pop(context, (mode: mode, minutes: 0)),
        );

    return ReederDialog(
      width: 320,
      title: text.sleepTimer,
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(
            child: Text(value,
                style: theme.typography.articleTitle.copyWith(
                    color: theme.accentColor,
                    fontFeatures: const [FontFeature.tabularFigures()]))),
        const SizedBox(height: 12),
        Semantics(
          slider: true,
          label: text.sleepTimer,
          value: value,
          increasedValue:
              minutes < _max ? text.refreshIntervalMin(minutes + 1) : null,
          decreasedValue:
              minutes > 1 ? text.refreshIntervalMin(minutes - 1) : null,
          onIncrease: minutes < _max ? () => ruler.jumpToPage(minutes) : null,
          onDecrease: minutes > 1 ? () => ruler.jumpToPage(minutes - 2) : null,
          excludeSemantics: true,
          child: SizedBox(
            height: 66,
            child: Stack(alignment: Alignment.topCenter, children: [
              PageView.builder(
                controller: ruler,
                itemCount: _max,
                onPageChanged: (index) => setState(() => minutes = index + 1),
                itemBuilder: (context, index) {
                  final minute = index + 1;
                  final major = minute % 5 == 0 || minute == 1;
                  return Column(children: [
                    SizedBox(
                        height: 32,
                        child: Center(
                            child: Container(
                          width: 1.5,
                          height: major ? 24 : 12,
                          color: major
                              ? theme.secondaryTextColor
                              : theme.tertiaryTextColor,
                        ))),
                    if (major)
                      Expanded(
                          child: OverflowBox(
                        maxWidth: 48,
                        child: Text('$minute',
                            style: theme.typography.caption
                                .copyWith(color: theme.secondaryTextColor)),
                      )),
                  ]);
                },
              ),
              IgnorePointer(
                  child: Container(
                      width: 3, height: 32, color: theme.accentColor)),
            ]),
          ),
        ),
        if (widget.hasChapters) shortcut(text.sleepChapter, SleepMode.chapter),
        shortcut(text.sleepEpisode, SleepMode.episode),
        if (widget.hasTimer) shortcut(text.sleepCancel, null),
      ]),
      actions: [
        ReederDialogAction(label: text.cancel),
        ReederDialogAction(
            label: text.ok,
            isDefault: true,
            value: (mode: SleepMode.minutes, minutes: minutes)),
      ],
    );
  }
}
