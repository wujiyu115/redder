import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../shared/widgets/reeder_dialog.dart';
import '../../../shared/widgets/reeder_more_button.dart';
import '../../../shared/widgets/reeder_popup_menu.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../article_list_controller.dart';

class TimelineControlButton extends ConsumerWidget {
  const TimelineControlButton({
    super.key,
    required this.timelineId,
    required this.title,
    required this.onScrollToTop,
  });

  final String timelineId;
  final String title;
  final VoidCallback onScrollToTop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return ReederMoreButton(onPressed: (position) async {
      final selected = await ReederPopupMenu.show(
        context: context,
        position: position,
        items: [
          ReederPopupMenuItem(id: 'top', label: l10n.scrollToTop),
          ReederPopupMenuItem(
            id: 'read',
            label: l10n.markAllAsRead,
            isDestructive: true,
          ),
        ],
      );
      if (!context.mounted) return;
      if (selected == 'top') {
        onScrollToTop();
      } else if (selected == 'read') {
        ReederDialog.show(
          context: context,
          builder: (_) => ReederDialog(
            title: l10n.markAllAsRead,
            message: l10n.markAsReadInTimeline(title),
            actions: [
              ReederDialogAction(label: l10n.cancel, isDefault: true),
              ReederDialogAction(
                label: l10n.markAllAsRead,
                isDestructive: true,
                onPressed: () async {
                  try {
                    final pending = await ref
                        .read(
                            articleListControllerProvider(timelineId).notifier)
                        .markAllAsRead();
                    if (context.mounted) {
                      ReederToast.show(context,
                          pending ? l10n.readSyncPending : l10n.markedAsRead);
                    }
                  } catch (_) {
                    if (context.mounted) {
                      ReederToast.show(context, l10n.markReadFailed,
                          isError: true);
                    }
                  }
                },
              ),
            ],
          ),
        );
      }
    });
  }
}
