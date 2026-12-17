import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../../data/models/feed_item.dart';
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
    required this.firstVisibleId,
  });

  final String timelineId;
  final String title;
  final VoidCallback onScrollToTop;
  final int? Function() firstVisibleId;

  Future<void> _markRange(
      BuildContext context, WidgetRef ref, int id, bool above) async {
    final text = AppLocalizations.of(context)!;
    final provider = articleListControllerProvider(timelineId);
    final controller = ref.read(provider.notifier);
    final window = controller.window;
    final item = ref
        .read(provider)
        .valueOrNull
        ?.items
        .where((row) => row.id == id)
        .firstOrNull;
    if (item == null) return;
    try {
      final ids = await controller.unreadRange(id, above: above);
      if (!context.mounted ||
          controller != ref.read(provider.notifier) ||
          window != controller.window) {
        return;
      }
      if (ids.isEmpty) {
        ReederToast.show(context, text.noUnreadArticles);
        return;
      }
      final confirm = await ReederDialog.show<bool>(
          context: context,
          builder: (_) => ReederDialog(
                title: above ? text.readAbove : text.readBelow,
                message: text.confirmReadRange(item.title, ids.length),
                actions: [
                  ReederDialogAction(label: text.cancel, isDefault: true),
                  ReederDialogAction(
                      label: text.markRead, value: true, isDestructive: true),
                ],
              ));
      if (confirm != true ||
          !context.mounted ||
          controller != ref.read(provider.notifier) ||
          window != controller.window) {
        return;
      }
      await _markRead(context, () => controller.markRangeAsRead(ids, window));
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, text.markReadFailed, isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final length = ref.watch(readingLengthProvider(timelineId));
    final lengths = {
      ReadingLength.short: l10n.shortReads,
      ReadingLength.long: l10n.longReads
    };
    return ReederMoreButton(onPressed: (position) async {
      final anchor = firstVisibleId();
      final selected = await ReederPopupMenu.show(
        context: context,
        position: position,
        items: [
          ReederPopupMenuItem(id: 'top', label: l10n.scrollToTop),
          if (SmartList.from(timelineId) == null &&
              timelineId != 'podcasts' &&
              timelineId != 'videos') ...[
            for (final entry in lengths.entries)
              ReederPopupMenuItem(
                  id: entry.key.name,
                  label: entry.value,
                  isDisabled: length == entry.key),
            if (length != null)
              ReederPopupMenuItem(id: 'any', label: l10n.anyReadLength),
          ],
          if (anchor != null) ...[
            ReederPopupMenuItem(id: 'above', label: l10n.readAbove),
            ReederPopupMenuItem(id: 'below', label: l10n.readBelow),
          ],
          ReederPopupMenuItem(
            id: 'read',
            label: l10n.markAllAsRead,
            isDestructive: true,
          ),
        ],
      );
      if (!context.mounted || selected == null) return;
      if (selected == 'top') {
        onScrollToTop();
      } else if (selected == 'above' || selected == 'below') {
        if (anchor != null) {
          await _markRange(context, ref, anchor, selected == 'above');
        }
      } else if (selected == 'read') {
        final controller =
            ref.read(articleListControllerProvider(timelineId).notifier);
        await confirmMarkAllRead(
            context,
            length == null ? title : '$title · ${lengths[length]}',
            controller.markAllAsRead);
      } else {
        ref.read(readingLengthProvider(timelineId).notifier).state =
            selected == 'any' ? null : ReadingLength.values.byName(selected);
      }
    });
  }
}

Future<void> confirmMarkAllRead(
    BuildContext context, String title, Future<bool> Function() apply) async {
  final text = AppLocalizations.of(context)!;
  final confirmed = await ReederDialog.show<bool>(
    context: context,
    builder: (_) => ReederDialog(
      title: text.markAllAsRead,
      message: text.markAsReadInTimeline(title),
      actions: [
        ReederDialogAction(label: text.cancel, isDefault: true),
        ReederDialogAction(
            label: text.markAllAsRead, value: true, isDestructive: true),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await _markRead(context, apply);
}

Future<void> _markRead(
    BuildContext context, Future<bool> Function() apply) async {
  final text = AppLocalizations.of(context)!;
  try {
    final pending =
        await ReederToast.whileSlow(context, text.markingAsRead, apply());
    if (context.mounted) {
      ReederToast.show(
          context, pending ? text.readSyncPending : text.markedAsRead);
    }
  } catch (_) {
    if (context.mounted) {
      ReederToast.show(context, text.markReadFailed, isError: true);
    }
  }
}
