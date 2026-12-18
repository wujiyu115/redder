import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_button.dart';
import '../../../shared/widgets/reeder_dialog.dart';
import '../../../shared/widgets/reeder_list_tile.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../home_layout.dart';

typedef ResumeItem = ({
  int id,
  int updatedMs,
  String title,
  String progress,
  VoidCallback open,
});

class ResumeTile extends ConsumerWidget {
  const ResumeTile({
    super.key,
    required this.accountId,
    required this.shortcut,
    required this.items,
  });

  final int? accountId;
  final ResumeShortcut shortcut;
  final List<ResumeItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final listening = shortcut == ResumeShortcut.listening;
    final label = listening ? text.resumeListening : text.resumeReading;
    final title = listening ? text.listeningList : text.readingList;
    final current = items.first;

    Future<bool> dismiss(ResumeItem? item) async {
      try {
        await shortcut.dismiss(accountId,
            itemId: item?.id, updatedMs: item?.updatedMs);
        if (context.mounted) ref.invalidate(homeLayoutProvider(accountId));
        return true;
      } catch (_) {
        if (context.mounted) {
          ReederToast.show(context, text.homeSaveFailed, isError: true);
        }
        return false;
      }
    }

    Widget close(VoidCallback onPressed) => ReederButton.icon(
          label: listening ? text.dismissListening : text.dismissReading,
          icon: const Icon(CupertinoIcons.xmark_circle),
          onPressed: onPressed,
        );

    Future<void> showList() async {
      final remaining = items.toList();
      final selected = await ReederDialog.show<ResumeItem>(
        context: context,
        builder: (dialog) => StatefulBuilder(builder: (context, update) {
          return ReederDialog(
            width: 380,
            title: '$title (${remaining.length})',
            content: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .5),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: remaining.length,
                itemBuilder: (_, index) {
                  final item = remaining[index];
                  return ReederListTile(
                    title: item.title,
                    subtitle: item.progress,
                    onTap: () => Navigator.pop(dialog, item),
                    trailing: close(() async {
                      if (!await dismiss(item) ||
                          !dialog.mounted ||
                          ModalRoute.of(dialog)?.isCurrent != true) {
                        return;
                      }
                      if (remaining.length == 1) {
                        Navigator.pop(dialog);
                      } else {
                        update(() => remaining.remove(item));
                      }
                    }),
                  );
                },
              ),
            ),
            actions: [
              ReederDialogAction(label: text.ok),
              ReederDialogAction(
                  label: text.dismissAllResume, onPressed: () => dismiss(null)),
            ],
          );
        }),
      );
      if (context.mounted) selected?.open();
    }

    return ReederListTile(
      title: current.title,
      subtitle: '$label · ${current.progress}',
      leading: Icon(listening ? CupertinoIcons.headphones : CupertinoIcons.book,
          color: theme.accentColor),
      onTap: current.open,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        ReederButton.icon(
          label: '$title (${items.length})',
          icon: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(CupertinoIcons.list_bullet, size: 18),
              const SizedBox(width: 3),
              Text('${items.length}',
                  style: theme.typography.caption
                      .copyWith(color: theme.accentColor)),
            ]),
          ),
          onPressed: showList,
        ),
        close(() => dismiss(current)),
      ]),
    );
  }
}
