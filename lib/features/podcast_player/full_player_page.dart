import 'package:flutter/cupertino.dart';
import '../../shared/widgets/reeder_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/podcast_service.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_slider.dart';
import '../../shared/providers/settings_provider.dart';
import 'podcast_controller.dart';
import '../excerpts/excerpts.dart';
import '../excerpts/article_selection.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'sleep_timer_button.dart';
import 'chapter_strings.dart';

/// Full-screen podcast player page.
///
/// Displays:
/// - Large artwork
/// - Episode title and feed title
/// - Playback progress slider
/// - Time labels (current / remaining)
/// - Transport controls (skip back 15s, play/pause, skip forward 30s)
/// - Speed control button
/// - Volume slider
/// - Chapter list (if available)
class FullPlayerPage extends ConsumerStatefulWidget {
  const FullPlayerPage({super.key});

  @override
  ConsumerState<FullPlayerPage> createState() => _FullPlayerPageState();
}

class _FullPlayerPageState extends ConsumerState<FullPlayerPage> {
  bool _showChapters = false;
  double _pull = 0;

  Future<void> _timestamp() async {
    try {
      final entry =
          await ref.read(podcastControllerProvider.notifier).bookmarkPosition();
      if (!mounted || entry == null) return;
      final note = await editNote(context, entry.label, initial: entry.note);
      if (!mounted ||
          note == null ||
          (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
        return;
      }
      await updateNote(entry, note);
      if (mounted) ref.invalidate(excerptsProvider);
    } catch (e) {
      if (mounted) {
        ReederToast.show(context,
            AppLocalizations.of(context)!.errorWithMessage(e.toString()),
            isError: true);
      }
    }
  }

  bool _handlePull(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.vertical) return false;
    if (event is ScrollStartNotification || event is ScrollUpdateNotification) {
      _pull = 0;
    }
    if (event is OverscrollNotification &&
        event.dragDetails != null &&
        event.overscroll < 0) {
      _pull -= event.overscroll;
    }
    if (event is ScrollEndNotification && _pull >= 64) {
      _pull = 0;
      if (ModalRoute.of(context)?.isCurrent == true) context.pop();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final hasEpisode =
        ref.watch(podcastControllerProvider.select((s) => s.hasEpisode));
    final mediaQuery = MediaQuery.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.nowPlaying,
        actions: [
          if (hasEpisode)
            ReederButton.icon(
              icon: const Icon(CupertinoIcons.bookmark),
              label: l10n.addTimestamp,
              onPressed: _timestamp,
            ),
          ReederButton.icon(
              icon: const Icon(CupertinoIcons.list_bullet),
              label: l10n.episodeQueue,
              onPressed: () => context.push('/episode-queue'))
        ],
        leading: ReederButton.icon(
            icon: const Icon(CupertinoIcons.chevron_down),
            label: l10n.collapsePlayer,
            onPressed: () => context.pop()),
      ),
      body: hasEpisode
          ? NotificationListener<ScrollNotification>(
              onNotification: _handlePull,
              child: _buildPlayer(context, theme, mediaQuery, l10n))
          : _buildEmpty(theme, l10n),
    );
  }

  Widget _buildEmpty(ReederThemeData theme, AppLocalizations l10n) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CupertinoIcons.mic_fill, color: theme.accentColor, size: 64),
          const SizedBox(height: AppDimensions.spacing),
          Text(
            l10n.noEpisodePlaying,
            style: theme.typography.listTitle.copyWith(
              color: theme.secondaryTextColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlayer(
    BuildContext context,
    ReederThemeData theme,
    MediaQueryData mediaQuery,
    AppLocalizations l10n,
  ) {
    // Fields read here change rarely (or on user action). Position/buffered
    // update every tick and are isolated in the _ProgressSlider Consumer.
    final artworkUrl =
        ref.watch(podcastControllerProvider.select((s) => s.artworkUrl));
    final episodeTitle =
        ref.watch(podcastControllerProvider.select((s) => s.episodeTitle));
    final feedTitle =
        ref.watch(podcastControllerProvider.select((s) => s.feedTitle));
    final chapters =
        ref.watch(podcastControllerProvider.select((s) => s.chapters));

    return SingleChildScrollView(
      physics:
          const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spacingXL,
      ),
      child: Column(
        children: [
          const SizedBox(height: AppDimensions.spacingXL),

          // ─── Artwork ────────────────────────────────────
          _LargeArtwork(
            artworkUrl: artworkUrl,
            theme: theme,
          ),

          const SizedBox(height: AppDimensions.spacingXL),

          // ─── Title Info ─────────────────────────────────
          Text(
            episodeTitle ?? l10n.unknownEpisode,
            style: theme.typography.articleTitle.copyWith(
              color: theme.primaryTextColor,
            ),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppDimensions.spacingXS),
          Text(
            feedTitle ?? '',
            style: theme.typography.body.copyWith(
              color: theme.secondaryTextColor,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),

          if (chapters.isNotEmpty)
            Consumer(builder: (context, ref, _) {
              final index = ref.watch(podcastControllerProvider
                  .select((s) => s.currentChapterIndex));
              if (index == null || index < 0 || index >= chapters.length) {
                return const SizedBox.shrink();
              }
              return Padding(
                  padding: const EdgeInsets.only(top: AppDimensions.spacingS),
                  child: Text(chapters[index].title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body
                          .copyWith(color: theme.accentColor)));
            }),
          const SizedBox(height: AppDimensions.spacing),

          // ─── Progress Slider (isolated rebuild scope) ───
          Consumer(
            builder: (context, ref, _) {
              final position = ref
                  .watch(podcastControllerProvider.select((s) => s.position));
              final duration = ref
                  .watch(podcastControllerProvider.select((s) => s.duration));
              return _ProgressSlider(
                position: position,
                duration: duration,
                onSeek: (p) {
                  ref.read(podcastControllerProvider.notifier).seekTo(p);
                },
                theme: theme,
              );
            },
          ),

          const SizedBox(height: AppDimensions.spacingS),

          // ─── Transport Controls (isolated rebuild scope) ─
          Consumer(
            builder: (context, ref, _) {
              final isPlaying = ref
                  .watch(podcastControllerProvider.select((s) => s.isPlaying));
              final isLoading = ref.watch(podcastControllerProvider
                  .select((s) => s.status == PlaybackStatus.loading));
              return _TransportControls(
                backward: ref.watch(skipBackwardSecondsProvider),
                forward: ref.watch(skipForwardSecondsProvider),
                isPlaying: isPlaying,
                isLoading: isLoading,
                onSkipBackward: () {
                  ref.read(podcastControllerProvider.notifier).skipBackward();
                },
                onTogglePlayPause: () {
                  ref
                      .read(podcastControllerProvider.notifier)
                      .togglePlayPause();
                },
                onSkipForward: () {
                  ref.read(podcastControllerProvider.notifier).skipForward();
                },
                theme: theme,
              );
            },
          ),

          const SizedBox(height: AppDimensions.spacingXL),

          // ─── Speed Button (isolated rebuild scope) ──────
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final speed = ref
                      .watch(podcastControllerProvider.select((s) => s.speed));
                  return GestureDetector(
                    onTap: () async {
                      await ref
                          .read(podcastControllerProvider.notifier)
                          .cycleSpeed();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimensions.spacingM,
                        vertical: AppDimensions.spacingS,
                      ),
                      decoration: BoxDecoration(
                        color: theme.secondaryBackgroundColor,
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusM),
                      ),
                      child: Text(
                        '${speed}x',
                        style: theme.typography.body.copyWith(
                          color: theme.accentColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: AppDimensions.spacing),
              const Flexible(child: SleepTimerButton()),
            ],
          ),

          // ─── Volume Slider (isolated rebuild scope) ─────
          const SizedBox(height: AppDimensions.spacing),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.spacing,
            ),
            child: Row(
              children: [
                Icon(CupertinoIcons.volume_down,
                    color: theme.secondaryTextColor),
                Expanded(
                  child: Consumer(
                    builder: (context, ref, _) {
                      final volume = ref.watch(
                          podcastControllerProvider.select((s) => s.volume));
                      return ReederSlider(
                        value: volume,
                        min: 0.0,
                        max: 1.0,
                        onChanged: (value) {
                          ref
                              .read(podcastControllerProvider.notifier)
                              .setVolume(value);
                        },
                      );
                    },
                  ),
                ),
                Icon(CupertinoIcons.volume_up, color: theme.secondaryTextColor),
              ],
            ),
          ),

          // ─── Chapters ──────────────────────────────────
          if (chapters.isNotEmpty) ...[
            const SizedBox(height: AppDimensions.spacingXL),
            GestureDetector(
              onTap: () => setState(() => _showChapters = !_showChapters),
              behavior: HitTestBehavior.opaque,
              child: Row(
                children: [
                  Text(
                    l10n.chapters,
                    style: theme.typography.sectionHeader.copyWith(
                      color: theme.secondaryTextColor,
                    ),
                  ),
                  const SizedBox(width: AppDimensions.spacingS),
                  Text(
                    _showChapters ? '▼' : '▶',
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.secondaryTextColor,
                    ),
                  ),
                ],
              ),
            ),
            if (_showChapters)
              Consumer(
                builder: (context, ref, _) {
                  final state = ref.watch(podcastControllerProvider.select(
                      (s) => (s.currentChapterIndex, s.selectedChapters)));
                  final selected = state.$2;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (selected.isNotEmpty)
                        Align(
                          alignment: Alignment.centerRight,
                          child: ReederButton.text(
                            label: PodcastChapterStrings.of(context)
                                .playSelected(selected.length),
                            onPressed: () => ref
                                .read(podcastControllerProvider.notifier)
                                .playSelectedChapters(),
                          ),
                        ),
                      _ChapterList(
                        chapters: chapters,
                        currentIndex: state.$1,
                        selected: selected,
                        onToggle: (index) => ref
                            .read(podcastControllerProvider.notifier)
                            .toggleChapterSelected(index),
                        onChapterTap: (index) {
                          ref
                              .read(podcastControllerProvider.notifier)
                              .seekToChapter(index);
                        },
                        theme: theme,
                      ),
                    ],
                  );
                },
              ),
          ],

          // Bottom padding
          SizedBox(
              height: mediaQuery.padding.bottom + AppDimensions.spacingXXL),
        ],
      ),
    );
  }
}

/// Large artwork display.
class _LargeArtwork extends StatelessWidget {
  final String? artworkUrl;
  final ReederThemeData theme;

  const _LargeArtwork({this.artworkUrl, required this.theme});

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final size = (screen.height * 0.31).clamp(88.0, screen.width * 0.65);

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppDimensions.radiusL),
      child: SizedBox(
        width: size,
        height: size,
        child: artworkUrl != null && artworkUrl!.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: artworkUrl!,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => _defaultArtwork(size),
              )
            : _defaultArtwork(size),
      ),
    );
  }

  Widget _defaultArtwork(double size) {
    return Container(
      width: size,
      height: size,
      color: theme.secondaryBackgroundColor,
      child: Center(
          child: Icon(CupertinoIcons.mic_fill,
              color: theme.accentColor, size: size * .32)),
    );
  }
}

/// Playback progress slider with time labels.
class _ProgressSlider extends StatelessWidget {
  final Duration position;
  final Duration duration;
  final void Function(Duration) onSeek;
  final ReederThemeData theme;

  const _ProgressSlider({
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final progress = duration.inMilliseconds > 0
        ? position.inMilliseconds / duration.inMilliseconds
        : 0.0;

    return Column(
      children: [
        // Slider
        ReederSlider(
          value: progress.clamp(0.0, 1.0),
          disabled: duration <= Duration.zero,
          min: 0.0,
          max: 1.0,
          onChangeEnd: (value) {
            final newPosition = Duration(
              milliseconds: (value * duration.inMilliseconds).round(),
            );
            onSeek(newPosition);
          },
        ),

        // Time labels
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.spacingXS,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(position),
                style: theme.typography.caption.copyWith(
                  color: theme.secondaryTextColor,
                ),
              ),
              Text(
                duration > position
                    ? '-${_formatDuration(duration - position)}'
                    : '–:––',
                style: theme.typography.caption.copyWith(
                  color: theme.secondaryTextColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

/// Transport controls (skip back, play/pause, skip forward).
class _TransportControls extends StatelessWidget {
  final int backward;
  final int forward;
  final bool isPlaying;
  final bool isLoading;
  final VoidCallback onSkipBackward;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSkipForward;
  final ReederThemeData theme;

  const _TransportControls({
    required this.backward,
    required this.forward,
    required this.isPlaying,
    required this.isLoading,
    required this.onSkipBackward,
    required this.onTogglePlayPause,
    required this.onSkipForward,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Skip backward 15s
        GestureDetector(
          onTap: onSkipBackward,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 60,
            height: 60,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.gobackward,
                    semanticLabel: AppLocalizations.of(context)!.skipBackward,
                    color: theme.primaryTextColor),
                Text(
                  '$backward',
                  style: theme.typography.caption.copyWith(
                    color: theme.secondaryTextColor,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(width: AppDimensions.spacingXL),

        // Play/Pause
        GestureDetector(
          onTap: onTogglePlayPause,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.accentColor,
            ),
            child: Center(
              child: isLoading
                  ? const CupertinoActivityIndicator()
                  : Icon(
                      isPlaying
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      size: 32,
                      semanticLabel: isPlaying
                          ? AppLocalizations.of(context)!.pauseEpisode
                          : AppLocalizations.of(context)!.playEpisode,
                      color: theme.backgroundColor),
            ),
          ),
        ),

        const SizedBox(width: AppDimensions.spacingXL),

        // Skip forward 30s
        GestureDetector(
          onTap: onSkipForward,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 60,
            height: 60,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.goforward,
                    semanticLabel: AppLocalizations.of(context)!.skipForward,
                    color: theme.primaryTextColor),
                Text(
                  '$forward',
                  style: theme.typography.caption.copyWith(
                    color: theme.secondaryTextColor,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Chapter list display.
class _ChapterList extends StatelessWidget {
  final List<PodcastChapter> chapters;
  final int? currentIndex;
  final Set<int> selected;
  final void Function(int) onToggle;
  final void Function(int) onChapterTap;
  final ReederThemeData theme;

  const _ChapterList({
    required this.chapters,
    this.currentIndex,
    required this.selected,
    required this.onToggle,
    required this.onChapterTap,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppDimensions.spacingS),
      child: Column(
        children: [
          for (int i = 0; i < chapters.length; i++)
            GestureDetector(
              onTap: () => onChapterTap(i),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: AppDimensions.spacingM,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: theme.separatorColor,
                      width: AppDimensions.separatorThickness,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    // Playing indicator
                    SizedBox(
                      width: 24,
                      child: i == currentIndex
                          ? Text(
                              '▶',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.accentColor,
                              ),
                            )
                          : Text(
                              '${i + 1}',
                              style: theme.typography.caption.copyWith(
                                color: theme.tertiaryTextColor,
                              ),
                            ),
                    ),
                    const SizedBox(width: AppDimensions.spacingS),

                    // Chapter title
                    Expanded(
                      child: Text(
                        chapters[i].title,
                        style: theme.typography.body.copyWith(
                          color: i == currentIndex
                              ? theme.accentColor
                              : theme.primaryTextColor,
                          fontWeight: i == currentIndex
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    // Time
                    Text(
                      _formatDuration(chapters[i].startTime),
                      style: theme.typography.caption.copyWith(
                        color: theme.tertiaryTextColor,
                      ),
                    ),

                    // Select for partial playback
                    const SizedBox(width: AppDimensions.spacingS),
                    Semantics(
                      button: true,
                      checked: selected.contains(i),
                      label: PodcastChapterStrings.of(context)
                          .selectChapterNamed(chapters[i].title),
                      child: GestureDetector(
                        onTap: () => onToggle(i),
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding:
                              const EdgeInsets.all(AppDimensions.spacingXS),
                          child: Icon(
                            selected.contains(i)
                                ? CupertinoIcons.check_mark_circled_solid
                                : CupertinoIcons.circle,
                            size: 22,
                            color: selected.contains(i)
                                ? theme.accentColor
                                : theme.tertiaryTextColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
