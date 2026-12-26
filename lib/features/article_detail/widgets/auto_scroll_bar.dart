import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_button.dart';
import 'reading_shortcuts.dart';

final autoScrollSpeedProvider = StateProvider((ref) => 100);

class AutoScrollBar extends StatelessWidget {
  const AutoScrollBar(
      {super.key,
      required this.running,
      required this.speed,
      required this.onChange,
      required this.onToggle,
      required this.onClose});

  final bool running;
  final int speed;
  final ValueChanged<int> onChange;
  final VoidCallback onToggle, onClose;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final t = AppLocalizations.of(context)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.cardBackgroundColor,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: theme.separatorColor, width: .5),
        boxShadow: const [
          BoxShadow(
              color: Color(0x24000000), blurRadius: 14, offset: Offset(0, 3))
        ],
      ),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            ReederButton.icon(
                label: t.slowerScroll,
                icon: const Icon(CupertinoIcons.minus),
                disabled: speed <= 25,
                onPressed: () => onChange(speed - 25)),
            Flexible(
                child: SizedBox(
                    width: 64,
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('$speed%',
                            semanticsLabel:
                                "${readingText(context, '滚动速度 ', 'Scroll speed ')}$speed%",
                            style: theme.typography.listTitle)))),
            ReederButton.icon(
                label: t.fasterScroll,
                icon: const Icon(CupertinoIcons.plus),
                disabled: speed >= 250,
                onPressed: () => onChange(speed + 25)),
            Container(height: 18, width: .5, color: theme.separatorColor),
            ReederButton.icon(
                label: running ? t.pauseScroll : t.resumeScroll,
                icon: Icon(
                    running
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    color: theme.accentColor),
                onPressed: onToggle),
            ReederButton.icon(
                label: t.stopScroll,
                icon: const Icon(CupertinoIcons.xmark),
                onPressed: onClose),
          ])),
    );
  }
}
