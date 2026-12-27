import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../podcast_player/mixed_queue_page.dart';
import 'narration_queue.dart';

final narrationQueueItemsProvider =
    FutureProvider.autoDispose<List<FeedItem>>((ref) async {
  final account = await ref.watch(activeAccountIdProvider.future);
  final ids = await NarrationQueue.list(account);
  if (ids.isEmpty) return const [];
  final db = AppDatabase.instance;
  final rows =
      await (db.select(db.feedItems)..where((row) => row.id.isIn(ids))).get();
  final byId = {
    for (final row in rows)
      if (row.accountId == account) row.id: row
  };
  return [
    for (final id in ids)
      if (byId[id] case final row?) row
  ];
});

class NarrationQueuePage extends ConsumerWidget {
  const NarrationQueuePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final queue = ref.watch(narrationQueueItemsProvider);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.narrationQueue,
        showBackButton: true,
        onBack: () => context.pop(),
        actions: [
          const MixedQueueButton(),
          if (queue.valueOrNull?.isNotEmpty == true)
            ReederButton.icon(
              icon: const Icon(CupertinoIcons.trash),
              label: text.clearNarrationQueue,
              onPressed: () async {
                final account = await ref.read(activeAccountIdProvider.future);
                await NarrationQueue.clear(account);
                ref.invalidate(narrationQueueItemsProvider);
              },
            ),
        ],
      ),
      body: queue.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (_, __) => Center(child: Text(text.queueFailed)),
        data: (items) => items.isEmpty
            ? EmptyState(icon: '♫', title: text.narrationQueueEmpty)
            : ReorderableList(
                itemCount: items.length,
                onReorder: (from, to) async {
                  final ids = items.map((item) => item.id).toList();
                  final item = ids.removeAt(from);
                  ids.insert(to > from ? to - 1 : to, item);
                  final account =
                      await ref.read(activeAccountIdProvider.future);
                  await NarrationQueue.reorder(account, ids);
                  ref.invalidate(narrationQueueItemsProvider);
                },
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ReederListTile(
                    key: ValueKey(item.id),
                    title: item.title,
                    subtitle: item.url,
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: const Icon(CupertinoIcons.line_horizontal_3),
                    ),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      ReederButton.icon(
                        label: text.readAloud,
                        icon: const Icon(CupertinoIcons.play_fill),
                        onPressed: () => context.push(
                            '/timeline/all/article/${item.id}',
                            extra: {'queueScope': item.accountId ?? 0}),
                      ),
                      ReederButton.icon(
                        label: text.removeQueued,
                        icon: const Icon(CupertinoIcons.minus_circle),
                        onPressed: () async {
                          final account =
                              await ref.read(activeAccountIdProvider.future);
                          await NarrationQueue.remove(account, item.id);
                          ref.invalidate(narrationQueueItemsProvider);
                        },
                      ),
                    ]),
                    onTap: () =>
                        context.push('/timeline/all/article/${item.id}'),
                  );
                },
              ),
      ),
    );
  }
}
