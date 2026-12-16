import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../data/services/episode_downloads.dart';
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
import '../excerpts/excerpts.dart';
import '../excerpts/article_selection.dart';
import 'transcript.dart';
import '../../shared/widgets/reeder_dialog.dart';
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
    final status = ref.watch(downloadStatusProvider(item.id)).valueOrNull ??
        DownloadStatus.absent;
    final (downloadLabel, icon) = switch (status) {
      DownloadStatus.downloading => (
          text.pauseDownload,
          CupertinoIcons.pause_circle
        ),
      DownloadStatus.paused => (
          text.resumeDownload,
          CupertinoIcons.arrow_down_circle
        ),
      DownloadStatus.ready => (
          text.offlineAvailable,
          CupertinoIcons.checkmark_circle_fill
        ),
      DownloadStatus.full => (
          text.storageFull,
          CupertinoIcons.exclamationmark_circle
        ),
      DownloadStatus.failed => (
          text.downloadFailed,
          CupertinoIcons.arrow_clockwise_circle
        ),
      DownloadStatus.absent => (
          text.downloadEpisode,
          CupertinoIcons.arrow_down_circle
        ),
    };
    Future<void> download() async {
      final manager = ref.read(episodeDownloadsProvider);
      if (ref.read(accountSwitchProvider) != item.accountId) return;
      if (status == DownloadStatus.downloading) {
        await manager.pause(item.id);
        await manager.keep(item.id);
        return;
      }
      if (status == DownloadStatus.ready) return;
      await manager.start(item);
      if (!context.mounted) return;
      final result = await manager.status(item.id);
      if (context.mounted &&
          (result == DownloadStatus.failed || result == DownloadStatus.full)) {
        ReederToast.show(
            context,
            result == DownloadStatus.full
                ? text.storageFull
                : text.downloadFailed,
            isError: true);
      }
    }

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
    final marks = showChapters
        ? ref
            .watch(excerptsProvider((item.accountId, item.id)))
            .valueOrNull
            ?.where((e) => e.second != null)
            .toList()
        : null;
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
            ReederButton.icon(
                label: downloadLabel,
                icon: Icon(icon),
                disabled: status == DownloadStatus.ready,
                onPressed: download),
            ReederMoreButton(onPressed: (position) async {
              final current = ref.read(podcastControllerProvider);
              final choice = await ReederPopupMenu
                  .show(context: context, position: position, items: [
                if (!current.isActive || current.audioUrl != item.audioUrl) ...[
                  ReederPopupMenuItem(id: 'next', label: text.playNext),
                  ReederPopupMenuItem(id: 'last', label: text.playLast),
                  if (status == DownloadStatus.ready)
                    ReederPopupMenuItem(
                        id: 'cancel', label: text.deleteDownload),
                ],
                if (status == DownloadStatus.ready)
                  ReederPopupMenuItem(id: 'keep', label: text.keepDownload),
                if (status != DownloadStatus.absent &&
                    status != DownloadStatus.ready)
                  ReederPopupMenuItem(id: 'cancel', label: text.cancelDownload),
                ReederPopupMenuItem(id: 'queue', label: text.episodeQueue),
                ReederPopupMenuItem(id: 'settings', label: text.showSettings),
              ]);
              if (!context.mounted || choice == null) return;
              if (choice == 'queue') {
                context.push('/episode-queue');
                return;
              }
              if (ref.read(accountSwitchProvider) != item.accountId) return;
              if (choice == 'keep') {
                await ref.read(episodeDownloadsProvider).keep(item.id);
                return;
              }
              if (choice == 'cancel') {
                await ref.read(episodeDownloadsProvider).remove(item.id);
                return;
              }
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
      if (showChapters && item.transcriptUrl != null)
        ReederButton.text(
            label: text.transcript,
            onPressed: () => ReederDialog.show<void>(
                context: context,
                builder: (_) =>
                    TranscriptView(item: item, feedTitle: feedTitle))),
      if (marks != null && marks.isNotEmpty)
        ReederButton.text(
          label: '${text.myExcerpts} · ${marks.length}',
          onPressed: () async {
            final entry = await chooseHighlight(context, ref, marks);
            if (context.mounted && entry != null) {
              play(Duration(seconds: entry.second!));
            }
          },
        ),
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
