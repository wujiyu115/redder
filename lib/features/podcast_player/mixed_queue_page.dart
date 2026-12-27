import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/error_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../article_detail/narration.dart';
import 'mixed_queue.dart';
import 'podcast_controller.dart';

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';
String _title(BuildContext context) => _zh(context) ? '混排队列' : 'Mixed queue';

class MixedQueueButton extends StatelessWidget {
  const MixedQueueButton({super.key});

  @override
  Widget build(BuildContext context) => ReederButton.icon(
        icon: Icon(CupertinoIcons.music_note_list,
            color: ReederTheme.of(context).accentColor),
        label: _title(context),
        onPressed: () => Navigator.of(context).push(CupertinoPageRoute(
          builder: (_) => const MixedQueuePage(),
        )),
      );
}

class MixedQueuePage extends ConsumerStatefulWidget {
  const MixedQueuePage({super.key});

  @override
  ConsumerState<MixedQueuePage> createState() => _MixedQueuePageState();
}

class _MixedQueuePageState extends ConsumerState<MixedQueuePage> {
  bool _saving = false;

  Future<void> _save(MixedQueueData data, List<MixedItem> items) async {
    if (_saving ||
        ref.read(mixedQueueProvider).asData?.value != data ||
        ref.read(accountSwitchProvider) != data.account) {
      return;
    }
    setState(() => _saving = true);
    try {
      await MixedQueue(data.account).save(items);
      if (mounted) ref.invalidate(mixedQueueProvider);
    } catch (_) {
      if (mounted) {
        ReederToast.show(context, AppLocalizations.of(context)!.queueFailed,
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final zh = _zh(context);
    final theme = ReederTheme.of(context);
    final queue = ref.watch(mixedQueueProvider);
    final run = ref.watch(mixedPlaybackProvider);
    final active = run != null && !run.failed;
    final paused = active && run.current.kind == MixedKind.article
        ? ref.watch(narrationProvider.select(
            (speech) => speech?.id == run.current.id ? speech?.paused : null))
        : null;
    final data = queue.asData?.value;
    String kind(MixedItem item) =>
        item.kind == MixedKind.article ? text.readAloud : text.podcast;
    return ReederScaffold(
      navBar: ReederNavBar(
        title: _title(context),
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
        actions: [
          if (paused != null)
            ReederButton.icon(
              label: paused ? text.resumeNarration : text.pauseNarration,
              icon: Icon(
                  paused ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
                  color: theme.accentColor),
              onPressed: ref.read(narrationProvider.notifier).togglePause,
            ),
          if (active)
            ReederButton.text(
                label: zh ? '停止' : 'Stop',
                onPressed: () =>
                    ref.read(podcastControllerProvider.notifier).stop())
          else if (data != null && data.items.isNotEmpty)
            ReederButton.text(
                label: zh ? '播放' : 'Play',
                disabled: _saving,
                onPressed: () => ref
                    .read(podcastControllerProvider.notifier)
                    .playMixed(data)),
        ],
      ),
      body: queue.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (e, _) => ErrorState(
            message: text.queueFailed,
            details: '$e',
            onRetry: () => ref.invalidate(mixedQueueProvider)),
        data: (data) => CustomScrollView(slivers: [
          if (run?.failed == true)
            SliverToBoxAdapter(
                child: ReederListTile(
              title: zh ? '无法播放，队列已停止' : 'Playback failed. Queue stopped.',
              subtitle: data.titles[run!.current.id],
            )),
          SliverReorderableList(
            itemCount: data.items.length,
            onReorder: (from, to) {
              if (active) return;
              final items = [...data.items];
              final item = items.removeAt(from);
              items.insert(to > from ? to - 1 : to, item);
              _save(data, items);
            },
            itemBuilder: (context, index) {
              final item = data.items[index];
              return ReederListTile(
                key: ValueKey(item),
                title: data.titles[item.id]!,
                subtitle: kind(item),
                leading: active
                    ? (run.current == item
                        ? Icon(CupertinoIcons.speaker_2_fill,
                            color: theme.accentColor,
                            semanticLabel: text.nowPlaying)
                        : Text('${index + 1}',
                            style: theme.typography.body
                                .copyWith(color: theme.secondaryTextColor)))
                    : ReorderableDragStartListener(
                        index: index,
                        child: SizedBox.square(
                            dimension: 44,
                            child: Icon(CupertinoIcons.line_horizontal_3,
                                color: theme.secondaryTextColor,
                                semanticLabel: zh ? '调整顺序' : 'Reorder'))),
                trailing: active
                    ? null
                    : ReederButton.icon(
                        label: text.removeQueued,
                        icon: Icon(CupertinoIcons.minus_circle,
                            color: theme.destructiveColor),
                        onPressed: () =>
                            _save(data, [...data.items]..removeAt(index)),
                      ),
              );
            },
          ),
          if (!active) ...[
            SliverToBoxAdapter(
                child: ReederListTile(
              title: zh ? '从原队列选入' : 'Add from your queues',
              subtitle: data.available.isEmpty
                  ? (zh
                      ? '请先将其他内容加入朗读或播客队列'
                      : 'Queue more articles or episodes to add them here.')
                  : (zh ? '混排不会改变原队列' : 'Your original queues stay unchanged.'),
            )),
            SliverList.builder(
              itemCount: data.available.length,
              itemBuilder: (context, index) {
                final item = data.available[index];
                return ReederListTile(
                  title: data.titles[item.id]!,
                  subtitle: kind(item),
                  trailing: Icon(CupertinoIcons.plus_circle,
                      color: theme.accentColor),
                  onTap: () => _save(data, [...data.items, item]),
                );
              },
            ),
          ],
        ]),
      ),
    );
  }
}
