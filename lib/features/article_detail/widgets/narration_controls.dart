import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_button.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';
import '../narration.dart';
import 'voice_picker.dart';

class NarrationControls extends ConsumerWidget {
  const NarrationControls(this.playback, {super.key, this.onSkip});
  final VoidCallback? onSkip;
  final NarrationState playback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final player = ref.read(narrationProvider.notifier);
    final lines = playback.document.sentences;
    final current = lines[playback.index];
    const speeds = ['0.75', '1', '1.25', '1.5', '1.75', '2'];
    return Row(children: [
      const SizedBox(width: 12),
      Expanded(
          child: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: () => showVoices(context, ref),
        child: Row(children: [
          Flexible(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(playback.voice?.displayName ?? text.chooseVoice,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.button),
                Text(
                    !current.chinese
                        ? text.englishVoice
                        : playback.voice?.cantonese == true
                            ? text.cantoneseVoice
                            : playback.voice?.mandarin == false
                                ? text.chineseVoice
                                : text.mandarinVoice,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.caption
                        .copyWith(color: theme.secondaryTextColor)),
              ])),
          Icon(CupertinoIcons.chevron_down, size: 13, color: theme.accentColor),
        ]),
      )),
      ReederButton.icon(
        label: text.previousParagraph,
        icon: const Icon(CupertinoIcons.backward_end_fill),
        disabled: playback.index == 0,
        onPressed: () => player.moveParagraph(-1),
      ),
      ReederButton.icon(
        label: playback.paused ? text.resumeNarration : text.pauseNarration,
        icon: Icon(playback.paused
            ? CupertinoIcons.play_fill
            : CupertinoIcons.pause_fill),
        onPressed: player.togglePause,
      ),
      ReederButton.icon(
        label: text.nextParagraph,
        icon: const Icon(CupertinoIcons.forward_end_fill),
        disabled: current.paragraph == lines.last.paragraph,
        onPressed: () => player.moveParagraph(1),
      ),
      if (onSkip != null)
        ReederButton.icon(
          label: text.nextArticle,
          icon: const Icon(CupertinoIcons.forward_fill),
          onPressed: onSkip!,
        ),
      Expanded(child: Center(child: Builder(builder: (button) {
        final rate =
            playback.speed.toString().replaceFirst(RegExp(r'\.0$'), '');
        return ReederButton.icon(
          label: '${text.narrationSpeed} $rate×',
          icon: FittedBox(
              child: Text('$rate×',
                  style: theme.typography.body
                      .copyWith(color: theme.accentColor))),
          onPressed: () async {
            final box = button.findRenderObject()! as RenderBox;
            final speed = await ReederPopupMenu.show(
                context: context,
                position: box.localToGlobal(Offset.zero),
                width: 124,
                items: [
                  for (final value in speeds)
                    ReederPopupMenuItem(
                        id: value, label: '$value×', isDisabled: value == rate)
                ]);
            if (context.mounted && speed != null) {
              player.setSpeed(double.parse(speed));
            }
          },
        );
      }))),
    ]);
  }
}
