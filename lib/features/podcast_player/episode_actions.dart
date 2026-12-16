import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_section_header.dart';
import '../media/media_launcher.dart';
import '../../shared/widgets/reeder_more_button.dart';
import '../../shared/widgets/reeder_popup_menu.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../shared/providers/account_provider.dart';
import 'package:go_router/go_router.dart';
import 'show_settings.dart';
import 'episode_queue.dart';
import 'podcast_controller.dart';
import 'listening_progress.dart';

/// Separate controls keep opening the notes independent of playback.
class EpisodeActions extends ConsumerWidget {
  const EpisodeActions(
      {super.key,
      required this.item,
      required this.timelineId,
      this.feedTitle,
      this.showChapters = false});
  final FeedItem item;
  final String timelineId;
  final String? feedTitle;
  final bool showChapters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final progress = ref.watch(episodeProgressProvider(item.id)).valueOrNull;
    final duration = (progress?.durationMs ?? 0) > 0
        ? progress!.durationMs
        : (item.audioDuration ?? 0) * 1000;
    final elapsed = progress?.positionMs ?? 0;
    final label = progress?.completed == true
        ? text.playedEpisode
        : duration > elapsed
            ? text.episodeRemaining(
                DateFormatter.duration(((duration - elapsed) / 1000).ceil()))
            : elapsed > 0
                ? '${text.resumeListening} · ${DateFormatter.duration(elapsed ~/ 1000)}'
                : null;
    void play([Duration? start]) => launchMedia(context, ref, item,
        timelineId: timelineId, feedTitle: feedTitle, startPosition: start);
    final chapters = showChapters
        ? chaptersFromShowNotes(
            item.content?.isNotEmpty == true ? item.content : item.summary)
        : null;
    return Column(children: [
      Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.pagePaddingH),
          child: Row(children: [
            ReederButton.icon(
                label: text.playEpisode,
                icon: const Icon(CupertinoIcons.play_circle, size: 26),
                onPressed: play),
            Expanded(
                child: Text(label ?? text.playEpisode,
                    style: theme.typography.caption
                        .copyWith(color: theme.secondaryTextColor))),
            ReederMoreButton(onPressed: (position) async {
              final current = ref.read(podcastControllerProvider);
              final choice = await ReederPopupMenu
                  .show(context: context, position: position, items: [
                if (!current.isActive || current.audioUrl != item.audioUrl) ...[
                  ReederPopupMenuItem(id: 'next', label: text.playNext),
                  ReederPopupMenuItem(id: 'last', label: text.playLast),
                ],
                ReederPopupMenuItem(id: 'queue', label: text.episodeQueue),
                ReederPopupMenuItem(id: 'settings', label: text.showSettings),
              ]);
              if (!context.mounted || choice == null) return;
              if (choice == 'queue') {
                context.push('/episode-queue');
                return;
              }
              if (ref.read(accountSwitchProvider) != item.accountId) return;
              if (choice == 'settings') {
                await editShowSettings(context, ref, item);
                return;
              }
              try {
                await EpisodeQueue(item.accountId)
                    .add(item.id, first: choice == 'next');
                if (!context.mounted) return;
                ref.invalidate(episodeQueueProvider);
                ReederToast.show(context, text.queued);
              } catch (_) {
                if (context.mounted) {
                  ReederToast.show(context, text.queueFailed, isError: true);
                }
              }
            }),
          ])),
      if (chapters != null && chapters.isNotEmpty) ...[
        ReederSectionHeader(title: text.chapters),
        for (final chapter in chapters)
          ReederListTile(
              title: chapter.title,
              trailing:
                  Text(DateFormatter.duration(chapter.startTime.inSeconds)),
              onTap: () => play(chapter.startTime)),
      ],
    ]);
  }
}
