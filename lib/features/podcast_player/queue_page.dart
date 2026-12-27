import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/error_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../media/media_launcher.dart';
import '../source_list/source_list_controller.dart';
import 'episode_queue.dart';
import 'listen_plan_page.dart';
import 'listen_plan_strings.dart';
import 'mixed_queue_page.dart';

class QueuePage extends ConsumerWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final queue = ref.watch(episodeQueueProvider);
    final store = EpisodeQueue(queue.valueOrNull?.$1);
    Future<void> update(Future<void> Function() action) async {
      if (!context.mounted ||
          ref.read(episodeQueueProvider).asData?.value != queue.valueOrNull) {
        return;
      }
      try {
        await action();
        if (context.mounted) ref.invalidate(episodeQueueProvider);
      } catch (_) {
        if (context.mounted) {
          ReederToast.show(context, text.queueFailed, isError: true);
        }
      }
    }

    return ReederScaffold(
      navBar: ReederNavBar(
          title: text.episodeQueue,
          showBackButton: true,
          onBack: () => context.pop(),
          actions: [
            const MixedQueueButton(),
            if (queue.valueOrNull != null)
              ReederButton.icon(
                  icon: const Icon(CupertinoIcons.time),
                  label: ListenPlanText.of(context).open,
                  onPressed: () async {
                    final account = queue.valueOrNull!.$1;
                    final added = await Navigator.of(context).push<bool>(
                        CupertinoPageRoute(
                            builder: (_) => ListenPlanPage(account: account)));
                    if (!context.mounted || added != true) return;
                    ref.invalidate(episodeQueueProvider);
                    ReederToast.show(context, text.queued);
                  }),
            if (queue.asData?.value.$2.isNotEmpty == true)
              ReederButton.icon(
                  icon: const Icon(CupertinoIcons.trash),
                  label: text.clearQueue,
                  onPressed: () async {
                    final confirmed = await ReederDialog.show<bool>(
                        context: context,
                        builder: (_) => ReederDialog(
                                title: text.clearQueue,
                                message: text.clearQueueConfirm,
                                actions: [
                                  ReederDialogAction(
                                      label: text.cancel, isDefault: true),
                                  ReederDialogAction(
                                      label: text.clear,
                                      value: true,
                                      isDestructive: true),
                                ]));
                    if (confirmed == true) await update(store.clear);
                  }),
          ]),
      body: queue.when(
          loading: () => const Center(child: CupertinoActivityIndicator()),
          error: (e, _) => ErrorState(
              message: text.queueFailed,
              details: '$e',
              onRetry: () => ref.invalidate(episodeQueueProvider)),
          data: (result) {
            final rows = result.$2;
            if (rows.isEmpty) {
              return EmptyState(icon: '♫', title: text.queueEmpty);
            }
            return ReorderableList(
                itemCount: rows.length,
                onReorder: (from, to) => update(
                    () => store.move(rows[from].id, to > from ? to - 1 : to)),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  return ReederListTile(
                      key: ValueKey(row.id),
                      title: row.title,
                      leading: ReorderableDragStartListener(
                          index: index,
                          child: SizedBox.square(
                              dimension: 44,
                              child: Icon(CupertinoIcons.line_horizontal_3,
                                  semanticLabel: text.reorderEpisode))),
                      trailing: ReederButton.icon(
                          label: text.removeQueued,
                          icon: const Icon(CupertinoIcons.minus_circle),
                          onPressed: () => update(() => store.remove(row.id))),
                      onTap: () async {
                        final episode = await ref
                            .read(articleRepositoryProvider)
                            .getArticleById(row.id);
                        if (!context.mounted ||
                            episode == null ||
                            episode.accountId != result.$1) {
                          return;
                        }
                        await launchMedia(context, ref, episode,
                            timelineId: 'podcasts');
                      });
                });
          }),
    );
  }
}
