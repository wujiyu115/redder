import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/feed.dart';
import '../../data/models/tag.dart';
import '../../data/services/sync/subscription_move.dart';
import '../../data/services/sync/sync_models.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../shared/widgets/shimmer_loading.dart';
import '../../shared/widgets/account_sync_progress.dart';
import '../../shared/widgets/sync_icon_button.dart';
import '../../shared/widgets/reeder_section_header.dart';
import '../../shared/widgets/reeder_popup_menu.dart';
import '../../shared/widgets/reeder_more_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_switch.dart';
import '../../core/utils/date_formatter.dart';
import '../media/media_launcher.dart';
import '../podcast_player/listening_progress.dart';
import '../podcast_player/podcast_controller.dart';
import '../article_detail/reading_store.dart';
import '../article_list/article_list_controller.dart';
import '../article_list/widgets/timeline_control_button.dart' show confirmMarkAllRead;
import '../filter/filter_controller.dart';
import '../mutes/mute_ui.dart';
import 'smart_lists.dart';
import 'home_layout.dart';
import 'source_list_controller.dart';
import 'tag_export_actions.dart';
import 'widgets/feed_drag.dart';
import 'widgets/resume_tile.dart';
import 'widgets/source_section.dart';
import 'widgets/source_item.dart';
import 'widgets/add_feed_dialog.dart';

/// The main navigation page of the Reeder app.
///
/// Displays the source list organized into sections:
/// - HOME: Unified timeline, category timelines
/// - FEEDS: Subscribed feeds grouped by type/folder
/// - TAGS: Built-in and custom tags
///
/// Supports long-press context menus for feed and folder management.
class SourceListPage extends ConsumerWidget {
  const SourceListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final sourceListState = ref.watch(sourceListControllerProvider);
    final l10n = AppLocalizations.of(context)!;

    // Watch active account info for display
    final activeAccountAsync = ref.watch(activeAccountInfoProvider);
    final syncStatus = ref.watch(syncStatusProvider);

    return ReederScaffold(
      navBar: ReederNavBar(
        title: activeAccountAsync.when(
          data: (account) => account != null
              ? '${account.serviceType.displayName} · ${account.username ?? l10n.appTitle}'
              : l10n.appTitle,
          loading: () => l10n.appTitle,
          error: (_, __) => l10n.appTitle,
        ),
        leading: const SizedBox.shrink(),
        actions: [
          ReederButton.icon(
            label: l10n.search,
            icon: const Icon(CupertinoIcons.search),
            onPressed: () => context.push('/search'),
          ),
          // Sync button (spins while syncing/refreshing)
          SyncIconButton(
            importAccountId: ref.watch(initialImportProvider),
            externalActive:
                syncStatus.valueOrNull == SyncStatus.syncing,
            successMessage: l10n.refreshComplete,
            errorMessage: l10n.refreshFailed,
            onSync: () =>
                ref.read(sourceListControllerProvider.notifier).triggerSync(),
          ),
          ReederButton.icon(
            label: l10n.settings,
            icon: const Icon(CupertinoIcons.gear),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: sourceListState.when(
        data: (state) => ref.watch(homeLayoutProvider(state.accountId)).when(
          data: (layout) => _buildContent(context, ref, state, theme, layout),
          loading: () => const ShimmerLoading(compact: false),
          error: (e, _) => Center(child: Text(l10n.errorWithMessage(e.toString()))),
        ),
        loading: () => const ShimmerLoading(compact: false),
        error: (e, _) => Center(child: Text(l10n.errorWithMessage(e.toString()))),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    SourceListState state,
    ReederThemeData theme,
    HomeLayout layout,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final expanded = layout.expanded;
    _SourceRow header(HomeSection section, String title, {Widget? trailing}) =>
        _SourceRow.header(
          title: title,
          trailing: trailing,
          expanded: expanded(section),
          onTap: () => _saveLayout(ref, layout.toggleSection(section)),
        );
    _SourceRow filterRow(Filter filter) => _SourceRow.filter(
          filter: filter,
          onTap: () => context.push('/timeline/filter_${filter.id}'),
          onLongPressAt: (position) =>
              _showFilterContextMenu(context, ref, filter, theme, position),
        );

    // Only resolve saved timelines, including feeds inside collapsed folders.
    final pins = layout.pins;
    final pinned = <String, _SourceRow>{};
    if (pins.isNotEmpty) {
      for (final feed in state.feeds) {
        final id = 'feed_${feed.id}';
        if (pins.contains(id)) pinned[id] = _SourceRow.feed(feed: feed, pinned: true);
      }
      for (final folder in state.folders) {
        final id = 'folder_${folder.id}';
        if (pins.contains(id)) pinned[id] = _SourceRow.folder(folder: folder, pinned: true);
      }
      for (final filter in state.filters) {
        final id = 'filter_${filter.id}';
        if (pins.contains(id)) pinned[id] = filterRow(filter);
      }
    }

    // The builder mounts only the rows around the viewport, including feeds
    // within expanded folders.
    final hasFeeds = state.feeds.isNotEmpty;
    final accountId = state.accountId;
    final owner = ref.read(syncEngineProvider).statusAccountId;
    final importStatus = !hasFeeds && accountId != null && (owner == null || owner == accountId)
        ? ref.watch(syncStatusProvider).valueOrNull
        : null;
    final controller = ref.read(sourceListControllerProvider.notifier);
    bool isReadingShortcut(Tag tag) => tag.isBuiltIn &&
        (tag.name == TagNames.laterName || tag.name == TagNames.favoritesName);
    _SourceRow tagRow(Tag tag) => _SourceRow.tag(
          tag: tag,
          title: _localizedTagName(tag, l10n),
          icon: Icon(_tagIcon(tag.iconName), size: 18, color: theme.iconColor),
          onTap: () => context.push('/timeline/tag_${tag.id}'),
          onLongPressAt: (position) => _showTagContextMenu(
              context, ref, tag, state.accountId, theme, position),
        );
    // Keep resume rows in place while unread changes refresh their queries.
    final positions = ref.watch(continueReadingProvider(accountId)).valueOrNull;
    final reading = <ResumeItem>[
      if (positions != null)
        for (final position in positions)
          if (layout.showResume(ResumeShortcut.reading, position.id, position.updatedMs))
            (
              id: position.id,
              updatedMs: position.updatedMs,
              title: position.title,
              progress: '${(position.fraction * 100).round().clamp(1, 99)}%',
              open: () => context.push('/timeline/feed_${position.feedId}/article/${position.id}',
                  extra: {'forceReader': position.readerView}),
            ),
    ];
    final playerOpen = ref.watch(podcastControllerProvider.select((s) => s.audioUrl != null));
    final episodes = playerOpen ? null : ref.watch(continueListeningProvider(accountId)).valueOrNull;
    final listening = <ResumeItem>[
      if (episodes != null)
        for (final episode in episodes)
          if (layout.showResume(ResumeShortcut.listening, episode.id, episode.updatedMs))
            (
              id: episode.id,
              updatedMs: episode.updatedMs,
              title: episode.title,
              progress: DateFormatter.duration(episode.positionMs ~/ 1000),
              open: () async {
                final item = await ref.read(articleRepositoryProvider).getArticleById(episode.id);
                if (!context.mounted || item == null || item.accountId != accountId ||
                    ref.read(accountSwitchProvider) != accountId) {
                  return;
                }
                await launchMedia(context, ref, item, timelineId: 'podcasts',
                    feedTitle: state.feeds.where((feed) => feed.id == item.feedId).firstOrNull?.title);
              },
            ),
    ];
    final shortcuts = <_SourceRow>[
      if (listening.isNotEmpty)
        _SourceRow.resume(ResumeTile(accountId: accountId, shortcut: ResumeShortcut.listening, items: listening)),
      if (reading.isNotEmpty)
        _SourceRow.resume(ResumeTile(accountId: accountId, shortcut: ResumeShortcut.reading, items: reading)),
      header(HomeSection.reading, l10n.reading,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            onPressed: () => context.push('/notes'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 80),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(l10n.privateNotes,
                    style: theme.typography.button.copyWith(color: theme.accentColor)),
              ),
            ),
          ),
          ReederButton.icon(
            label: l10n.myExcerpts,
            icon: const Icon(CupertinoIcons.quote_bubble),
            onPressed: () => context.push('/excerpts'),
          ),
          SmartListsButton(state.accountId),
          ReederButton.icon(
            label: l10n.readingHistory,
            icon: const Icon(CupertinoIcons.arrow_counterclockwise),
            onPressed: () => context.push('/history'),
          ),
        ]),
      ),
      if (expanded(HomeSection.reading)) ...[
        _SourceRow.home(
          icon: Icon(CupertinoIcons.calendar, color: theme.iconColor, size: 18),
          title: l10n.last24Hours,
          onTap: () {
            ref.invalidate(articleListControllerProvider('recent'));
            context.push('/timeline/recent');
          },
          recent: true,
        ),
        _SourceRow.home(
          icon: Icon(CupertinoIcons.circle_filled, color: theme.accentColor, size: 12),
          title: l10n.unread,
          count: state.totalUnreadCount,
          onTap: () => context.push('/timeline/unread'),
        ),
        for (final tag in state.tags.where(isReadingShortcut)) tagRow(tag),
      ],
      header(HomeSection.content, l10n.contentTypes),
      if (expanded(HomeSection.content)) ...[
        _SourceRow.home(
          icon: Icon(CupertinoIcons.doc_text, size: 18, color: theme.iconColor),
          title: l10n.articles,
          count: state.articlesUnreadCount,
          onTap: () => context.push('/timeline/articles'),
        ),
        _SourceRow.home(
          icon: Icon(CupertinoIcons.headphones, size: 18, color: theme.iconColor),
          title: l10n.podcasts,
          count: state.podcastsUnreadCount,
          onTap: () => context.push('/timeline/podcasts'),
        ),
        _SourceRow.home(
          icon: Icon(CupertinoIcons.play_rectangle, size: 18, color: theme.iconColor),
          title: l10n.videos,
          count: state.videosUnreadCount,
          onTap: () => context.push('/timeline/videos'),
        ),
      ],
      if (pinned.isNotEmpty) ...[
        header(HomeSection.pinned, l10n.pinned),
        if (expanded(HomeSection.pinned))
          for (final id in pins)
            if (pinned[id] case final row?) row,
      ],
    ];
    final rows = <_SourceRow>[
      if (hasFeeds) ...shortcuts,
      header(HomeSection.feeds, l10n.feeds,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasFeeds)
              ReederButton.icon(
                label: l10n.addFeed,
                icon: const Icon(CupertinoIcons.add),
                onPressed: () => _showAddFeedDialog(context),
              ),
            ReederMoreButton(onPressed: (position) => _showSectionMenu(
              context, position, {
                if (hasFeeds)
                  (state.hideRead ? l10n.showAllFeeds : l10n.onlyUnreadFeeds): controller.toggleHideRead,
                (layout.showCounts ? l10n.hideHomeCounts : l10n.showHomeCounts):
                    () => _saveLayout(ref, layout.toggleCounts()),
                l10n.newFolder: () => _showCreateFolderDialog(context, ref, theme),
              },
            )),
          ],
        ),
      ),
      if (importStatus == SyncStatus.syncing)
        _SourceRow.feedMessage(trailing: AccountSyncProgress(accountId: accountId!))
      else if (importStatus == SyncStatus.error)
        _SourceRow.feedMessage(
          title: l10n.refreshFailed,
          trailing: ReederButton.text(label: l10n.syncAccounts,
            onPressed: () => context.push('/settings/accounts')),
        )
      else if (!hasFeeds)
        _SourceRow.feedMessage(
          title: l10n.noFeedsYet,
          trailing: ReederButton.filled(label: l10n.addFeed,
            onPressed: () => _showAddFeedDialog(context)),
        )
      else if (expanded(HomeSection.feeds) && state.hideRead && state.totalUnreadCount == 0)
        _SourceRow.feedMessage(
          title: l10n.noUnreadFeeds,
          trailing: ReederButton.text(label: l10n.showAllFeeds,
            onPressed: controller.toggleHideRead),
        ),
      if (expanded(HomeSection.feeds)) ...[
        for (final folder in state.folders)
          if (!state.hideRead || folder.unreadCount > 0) ...[
            _SourceRow.folder(folder: folder),
            if (folder.isExpanded)
              for (final feed in state.feedsByFolder[folder.id] ?? const <Feed>[])
                if (!state.hideRead || feed.unreadCount > 0)
                  _SourceRow.feed(feed: feed, indented: true),
          ],
        for (final feed in state.rootFeeds)
          if (!state.hideRead || feed.unreadCount > 0)
            _SourceRow.feed(feed: feed),
      ],
      if (!hasFeeds) ...shortcuts,
      header(HomeSection.tags, l10n.tags,
        trailing: ReederMoreButton(onPressed: (position) => _showSectionMenu(
          context, position, {
            l10n.newTag: () => _showCreateTagDialog(context, ref, theme),
          },
        )),
      ),
      if (expanded(HomeSection.tags))
        for (final tag in state.tags.where((tag) => !isReadingShortcut(tag))) tagRow(tag),
      header(HomeSection.filters, l10n.filters,
        trailing: ReederMoreButton(onPressed: (position) => _showSectionMenu(
          context, position, {
            l10n.newFilter: () => context.push('/filter/new'),
          },
        )),
      ),
      if (expanded(HomeSection.filters))
        for (final filter in state.filters) filterRow(filter),
    ];

    final list = CustomScrollView(
      // The empty library moves Add Feed above the reading shortcuts.
      key: ValueKey((state.accountId, hasFeeds)),
      slivers: [
        SliverList.builder(
          itemCount: rows.length,
          itemBuilder: (context, index) => _buildRow(
              context, ref, rows[index], state, theme, layout.showCounts),
        ),
        // Keep the tapped header still when collapsing near the bottom. The
        // extra space shrinks as the user scrolls back toward the top.
        SliverLayoutBuilder(builder: (context, constraints) {
          final position = Scrollable.of(context).position;
          final overscroll = position.hasContentDimensions &&
                  position.pixels > position.maxScrollExtent
              ? position.pixels - position.maxScrollExtent
              : 0.0;
          final space = constraints.remainingPaintExtent - overscroll;
          return SliverToBoxAdapter(
            child: SizedBox(
              height: space > AppDimensions.spacingXXL
                  ? space
                  : AppDimensions.spacingXXL,
            ),
          );
        }),
      ],
    );
    return FeedDragArea(
      key: ValueKey((accountId, ref.watch(accountSwitchProvider))),
      onMove: (feed, folderId) => _moveFeed(ref, feed, folderId),
      child: list,
    );
  }

  Widget _buildRow(
    BuildContext context,
    WidgetRef ref,
    _SourceRow row,
    SourceListState state,
    ReederThemeData theme,
    bool showCounts,
  ) {
    switch (row.type) {
      case _SourceRowType.resume:
        return row.trailing!;
      case _SourceRowType.header:
        return ReederSectionHeader(
          title: row.title!,
          trailing: row.trailing,
          expanded: row.expanded,
          onToggle: row.onTap,
          padding: const EdgeInsets.only(
            left: AppDimensions.listItemPaddingH,
            right: AppDimensions.spacingS,
            top: AppDimensions.spacingM,
          ),
        );

      case _SourceRowType.feedMessage:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppDimensions.pagePaddingH),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (row.title != null) ...[
                Text(row.title!, style: theme.typography.body.copyWith(color: theme.secondaryTextColor)),
                const SizedBox(height: AppDimensions.spacingS),
              ],
              row.trailing!,
            ],
          ),
        );

      case _SourceRowType.home:
        SourceItem shortcut(int count) => SourceItem(
              icon: row.icon,
              title: row.title!,
              count: count,
              showCount: showCounts,
              onTap: row.onTap,
            );
        if (!row.recent) return shortcut(row.count);
        return Consumer(builder: (_, ref, __) =>
            shortcut(ref.watch(recentUnreadCountProvider).valueOrNull ?? 0));

      case _SourceRowType.folder:
        final folder = row.folder!;
        void open() => context.push('/timeline/folder_${folder.id}');
        void menu(Offset position) => _showFolderContextMenu(
              context, ref, folder, theme, position,
            );
        if (row.pinned) {
          return SourceItem(
            icon: Icon(CupertinoIcons.folder, size: 18, color: theme.iconColor),
            title: folder.name,
            count: folder.unreadCount,
            showCount: showCounts,
            dimWhenRead: true,
            onTap: open,
            onLongPressAt: menu,
          );
        }
        return SourceSection(
          key: ValueKey(folder.id),
          folderId: folder.id,
          title: folder.name,
          iconName: folder.iconName,
          showIcon: ref.watch(showFolderIconsProvider),
          isExpanded: folder.isExpanded,
          unreadCount: folder.unreadCount,
          showCount: showCounts,
          onTap: open,
          onToggleExpanded: () => ref.read(sourceListControllerProvider.notifier).toggleFolderExpanded(folder.id),
          onLongPressAt: menu,
        );

      case _SourceRowType.feed:
        final feed = row.feed!;
        return SourceItem(
          key: ValueKey((row.pinned ? 'pin' : 'feed', feed.id)),
          title: feed.title,
          iconUrl: feed.iconUrl,
          dragHandle: row.pinned || (feed.folderId == null && state.folders.isEmpty)
              ? null
              : (icon) => FeedDragHandle(
                    feed: feed,
                    icon: icon,
                    onTap: () => _showMoveFeedDialog(
                        context, ref, feed, state.folders),
                  ),
          count: feed.unreadCount,
          showCount: showCounts,
          dimWhenRead: true,
          indented: row.indented,
          onTap: () {
            final timeline = 'feed_${feed.id}';
            // Start the local query before the first frame of the slide.
            ref.read(articleListControllerProvider(timeline).notifier).seedFeed(feed);
            context.push('/timeline/$timeline');
          },
          onLongPressAt: (position) => _showFeedContextMenu(
            context, ref, feed, state.folders, theme, position,
          ),
        );

      case _SourceRowType.tag:
        return SourceItem(
          icon: row.icon,
          title: row.title!,
          count: row.tag!.itemCount,
          showCount: showCounts,
          onTap: row.onTap,
          onLongPressAt: row.onLongPressAt,
        );

      case _SourceRowType.filter:
        final filter = row.filter!;
        return SourceItem(
          icon: Icon(CupertinoIcons.bolt, size: 18, color: theme.iconColor),
          title: filter.name,
          onTap: row.onTap,
          onLongPressAt: row.onLongPressAt,
        );
    }
  }

  Future<void> _saveLayout(WidgetRef ref, Future<void> save) async {
    final context = ref.context;
    try {
      await save;
      if (context.mounted) ref.invalidate(homeLayoutProvider);
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, AppLocalizations.of(context)!.homeSaveFailed,
            isError: true);
      }
    }
  }

  Future<String?> _showSourceMenu(BuildContext context, WidgetRef ref,
      Offset position, String timeline, List<ReederPopupMenuItem> items) async {
    final l10n = AppLocalizations.of(context)!;
    final source = ref.read(sourceListControllerProvider);
    if (!source.hasValue) return null;
    final scope = source.requireValue.accountId;
    final layout = ref.read(homeLayoutProvider(scope)).requireValue;
    final pinned = layout.pins.contains(timeline);
    final selected = await ReederPopupMenu.show(
      context: context,
      position: position,
      items: [
        ReederPopupMenuItem(id: 'pin', label: pinned ? l10n.unpin : l10n.pinToHome),
        ...items,
      ],
    );
    if (!context.mounted || selected == null) return null;
    final current = ref.read(sourceListControllerProvider).valueOrNull;
    if (current == null || current.accountId != scope) return null;
    if (selected != 'pin') return selected;
    await _saveLayout(ref, layout.setPinned(timeline, !pinned));
    return null;
  }

  Future<void> _showSectionMenu(BuildContext context, Offset position,
      Map<String, VoidCallback> actions) async {
    final selected = await ReederPopupMenu.show(
      context: context,
      position: position,
      items: [for (final label in actions.keys) ReederPopupMenuItem(id: label, label: label)],
    );
    if (context.mounted && selected != null) actions[selected]?.call();
  }

  String _localizedTagName(Tag tag, AppLocalizations l10n) {
    if (!tag.isBuiltIn) return tag.name;
    switch (tag.name) {
      case TagNames.laterName:
        return l10n.later;
      case TagNames.bookmarksName:
        return l10n.bookmark;
      case TagNames.favoritesName:
        return l10n.favorite;
      default:
        return tag.name;
    }
  }

  IconData _tagIcon(String? iconName) => switch (iconName) {
    'clock' => CupertinoIcons.clock,
    'bookmark' => CupertinoIcons.bookmark,
    'heart' => CupertinoIcons.heart,
    _ => CupertinoIcons.tag,
  };

  void _showAddFeedDialog(BuildContext context) {
    showAddFeedDialog(context);
  }

  // ─── Filter Context Menu ────────────────────────────────

  void _showFilterContextMenu(
    BuildContext context,
    WidgetRef ref,
    Filter filter,
    ReederThemeData theme,
    Offset position,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await _showSourceMenu(
      context, ref, position, 'filter_${filter.id}', [
        ReederPopupMenuItem(
          id: 'edit',
          label: l10n.editFilter,
        ),
        ReederPopupMenuItem(
          id: 'delete',
          label: l10n.deleteFilter,
          isDestructive: true,
        ),
      ],
    );

    if (selected == null || !context.mounted) return;

    switch (selected) {
      case 'edit':
        context.push('/filter/${filter.id}');
        break;
      case 'delete':
        _showDeleteFilterConfirmation(context, ref, filter, theme);
        break;
    }
  }

  // ─── Delete Filter Confirmation ─────────────────────────

  void _showDeleteFilterConfirmation(
    BuildContext context,
    WidgetRef ref,
    Filter filter,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.deleteFilter,
        message: l10n.deleteFilterConfirm(filter.name),
        actions: [
          ReederDialogAction(
            label: l10n.cancel,
            isDefault: true,
          ),
          ReederDialogAction(
            label: l10n.delete,
            isDestructive: true,
            onPressed: () {
              ref.read(filtersProvider.notifier).deleteFilter(filter.id);
            },
          ),
        ],
      ),
    );
  }

  // ─── Feed Context Menu ──────────────────────────────────

  void _showFeedContextMenu(
    BuildContext context,
    WidgetRef ref,
    Feed feed,
    List<Folder> folders,
    ReederThemeData theme,
    Offset position,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await _showSourceMenu(
      context, ref, position, 'feed_${feed.id}', [
        ReederPopupMenuItem(id: 'read', label: l10n.markAllAsRead),
        ReederPopupMenuItem(
          id: 'settings',
          label: l10n.feedSettings,
        ),
        ReederPopupMenuItem(
          id: 'rename',
          label: l10n.rename,
        ),
        ReederPopupMenuItem(
          id: 'move',
          label: l10n.moveTo,
          showSeparatorAfter: true,
        ),
        ReederPopupMenuItem(
          id: 'mute',
          label: MuteText.of(context).muteSource,
        ),
        ReederPopupMenuItem(
          id: 'refresh',
          label: l10n.refreshFeed,
        ),
        ReederPopupMenuItem(
          id: 'unsubscribe',
          label: l10n.unsubscribe,
          isDestructive: true,
        ),
      ],
    );

    if (selected == null || !context.mounted) return;

    switch (selected) {
      case 'read':
        final controller = ref.read(sourceListControllerProvider.notifier);
        await confirmMarkAllRead(context, feed.title,
            () => controller.markSourceRead(feedId: feed.id));
        break;
      case 'settings':
        _showFeedSettingsDialog(context, ref, feed, theme);
        break;
      case 'rename':
        _showRenameFeedDialog(context, ref, feed, theme);
        break;
      case 'move':
        _showMoveFeedDialog(context, ref, feed, folders);
        break;
      case 'mute':
        final changed = await showSourceMuteMenu(
          context,
          position,
          accountId: ref.read(sourceListControllerProvider).valueOrNull?.accountId,
          feedId: feed.id,
        );
        if (!changed || !context.mounted) break;
        ref.invalidate(articleListControllerProvider);
        await ref.read(sourceListControllerProvider.notifier).reload();
        break;
      case 'refresh':
        await _runDestructive(
          context, ref, l10n,
          () => ref.read(sourceListControllerProvider.notifier).refreshFeed(feed.id),
        );
        break;
      case 'unsubscribe':
        _showUnsubscribeConfirmation(context, ref, feed, theme);
        break;
    }
  }

  // ─── Unsubscribe Confirmation ─────────────────────────────

  void _showUnsubscribeConfirmation(
    BuildContext context,
    WidgetRef ref,
    Feed feed,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.unsubscribe,
        message: l10n.unsubscribeConfirm(feed.title),
        actions: [
          ReederDialogAction(
            label: l10n.cancel,
            isDefault: true,
          ),
          ReederDialogAction(
            label: l10n.unsubscribe,
            isDestructive: true,
            onPressed: () async {
              await _runDestructive(
                context, ref, l10n,
                () => ref
                    .read(sourceListControllerProvider.notifier)
                    .deleteFeed(feed.id),
              );
            },
          ),
        ],
      ),
    );
  }

  // ─── Move Feed to Folder ──────────────────────────────────

  Future<void> _moveFeed(WidgetRef ref, Feed feed, int? folderId) async {
    final state = ref.read(sourceListControllerProvider).asData?.value;
    if (state == null ||
        state.accountId != feed.accountId ||
        ref.read(accountSwitchProvider) != feed.accountId ||
        feed.folderId == folderId) {
      return;
    }
    // A sync can move or remove either row while the user is choosing a target.
    final current = state.feeds.where((f) => f.id == feed.id).firstOrNull;
    if (current == null ||
        current.accountId != feed.accountId ||
        current.folderId != feed.folderId) {
      return;
    }
    if (folderId != null && !state.folders.any((folder) =>
        folder.id == folderId && folder.accountId == feed.accountId)) {
      return;
    }
    final controller = ref.read(sourceListControllerProvider.notifier);
    final context = ref.context;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    String message;
    var failed = false;
    try {
      await controller.moveFeedToFolder(feed.id, folderId);
      message = isZh ? '订阅源已移动' : 'Feed moved';
    } on SubscriptionMoveFailure catch (error) {
      failed = true;
      message = switch (error) {
        SubscriptionMoveFailure.multipleFolders => isZh
            ? '订阅源属于多个文件夹，无法直接移到根目录'
            : 'Feeds in multiple folders cannot be moved to the root.',
        SubscriptionMoveFailure.unknownFolder => isZh
            ? '无法确认远端文件夹，已取消移动'
            : 'Move cancelled because the remote folder is unclear.',
        SubscriptionMoveFailure.unconfirmed => isZh
            ? '服务器未确认移动，请同步后检查'
            : 'Move not confirmed. Sync to check the result.',
      };
    } catch (_) {
      message = isZh ? '移动订阅源失败' : 'Could not move feed';
      failed = true;
    }
    if (context.mounted && ref.read(accountSwitchProvider) == feed.accountId &&
        ref.read(sourceListControllerProvider.notifier) == controller) {
      ReederToast.show(context, message, isError: failed);
    }
  }

  void _showMoveFeedDialog(
    BuildContext context,
    WidgetRef ref,
    Feed feed,
    List<Folder> folders,
  ) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.moveTo,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Root option
            _FolderOptionTile(
              label: l10n.noFolder,
              isSelected: feed.folderId == null,
              onTap: () {
                if (context.mounted) _moveFeed(ref, feed, null);
                Navigator.of(ctx).pop();
              },
            ),
            // Folder options
            for (final folder in folders)
              _FolderOptionTile(
                label: folder.name,
                isSelected: feed.folderId == folder.id,
                onTap: () {
                  if (context.mounted) _moveFeed(ref, feed, folder.id);
                  Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  // ─── Rename Feed Dialog ───────────────────────────────────

  void _showRenameFeedDialog(
    BuildContext context,
    WidgetRef ref,
    Feed feed,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<_TextInputDialogContentState>();

    void submit(String name) {
      if (name.isEmpty) return;
      _runDestructive(context, ref, l10n, () => ref
          .read(sourceListControllerProvider.notifier).renameFeed(feed.id, name));
      Navigator.of(context).pop();
    }

    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.rename,
        content: _TextInputDialogContent(
          key: key,
          initialText: feed.title,
          placeholder: l10n.rename,
          onSubmit: submit,
        ),
        actions: [
          ReederDialogAction(label: l10n.cancel),
          ReederDialogAction(
            label: l10n.save,
            isDefault: true,
            dismissOnTap: false,
            onPressed: () => submit(key.currentState?.value ?? ''),
          ),
        ],
      ),
    );
  }

  // ─── Feed Settings Dialog ─────────────────────────────────

  void _showFeedSettingsDialog(
    BuildContext context,
    WidgetRef ref,
    Feed feed,
    ReederThemeData theme,
  ) {
    ReederDialog.show(
      context: context,
      builder: (ctx) => _FeedSettingsDialog(feed: feed, ref: ref),
    );
  }

  // ─── Folder Context Menu ──────────────────────────────────

  void _showFolderContextMenu(
    BuildContext context,
    WidgetRef ref,
    Folder folder,
    ReederThemeData theme,
    Offset position,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await _showSourceMenu(
      context, ref, position, 'folder_${folder.id}', [
        ReederPopupMenuItem(id: 'read', label: l10n.markAllAsRead),
        ReederPopupMenuItem(
          id: 'rename',
          label: l10n.rename,
        ),
        ReederPopupMenuItem(
          id: 'delete',
          label: l10n.deleteFolder,
          isDestructive: true,
        ),
      ],
    );

    if (selected == null || !context.mounted) return;

    switch (selected) {
      case 'read':
        final controller = ref.read(sourceListControllerProvider.notifier);
        await confirmMarkAllRead(context, folder.name,
            () => controller.markSourceRead(folderId: folder.id));
        break;
      case 'rename':
        _showRenameFolderDialog(context, ref, folder, theme);
        break;
      case 'delete':
        _showDeleteFolderConfirmation(context, ref, folder, theme);
        break;
    }
  }

  // ─── Create Folder Dialog ─────────────────────────────────

  void _showCreateFolderDialog(
    BuildContext context,
    WidgetRef ref,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<_TextInputDialogContentState>();

    void submit(String name) {
      if (name.isEmpty) return;
      ref.read(sourceListControllerProvider.notifier).createFolder(name);
      Navigator.of(context).pop();
    }

    final reader = ref.read(activeAccountInfoProvider).valueOrNull?.serviceType ==
        SyncServiceType.reader;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.newFolder,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          _TextInputDialogContent(
            key: key,
            placeholder: l10n.folderName,
            onSubmit: submit,
          ),
          if (reader) Text(l10n.readerFolderHint, style: theme.typography.caption),
        ]),
        actions: [
          ReederDialogAction(label: l10n.cancel),
          ReederDialogAction(
            label: l10n.create,
            isDefault: true,
            dismissOnTap: false,
            onPressed: () => submit(key.currentState?.value ?? ''),
          ),
        ],
      ),
    );
  }

  // ─── Rename Folder Dialog ─────────────────────────────────

  void _showRenameFolderDialog(
    BuildContext context,
    WidgetRef ref,
    Folder folder,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<_TextInputDialogContentState>();

    void submit(String name) {
      if (name.isEmpty) return;
      _runDestructive(context, ref, l10n, () => ref
          .read(sourceListControllerProvider.notifier).renameFolder(folder.id, name));
      Navigator.of(context).pop();
    }

    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.renameFolder,
        content: _TextInputDialogContent(
          key: key,
          initialText: folder.name,
          placeholder: l10n.folderName,
          onSubmit: submit,
        ),
        actions: [
          ReederDialogAction(label: l10n.cancel),
          ReederDialogAction(
            label: l10n.rename,
            isDefault: true,
            dismissOnTap: false,
            onPressed: () => submit(key.currentState?.value ?? ''),
          ),
        ],
      ),
    );
  }

  // ─── Delete Folder Confirmation ───────────────────────────

  void _showDeleteFolderConfirmation(
    BuildContext context,
    WidgetRef ref,
    Folder folder,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.deleteFolder,
        message: l10n.deleteFolderConfirm(folder.name),
        actions: [
          ReederDialogAction(
            label: l10n.cancel,
            isDefault: true,
          ),
          ReederDialogAction(
            label: l10n.delete,
            isDestructive: true,
            onPressed: () async {
              await _runDestructive(
                context, ref, l10n,
                () => ref
                    .read(sourceListControllerProvider.notifier)
                    .deleteFolder(folder.id),
              );
            },
          ),
        ],
      ),
    );
  }

  // ─── Tag Context Menu ─────────────────────────────────────

  void _showTagContextMenu(
    BuildContext context,
    WidgetRef ref,
    Tag tag,
    int? accountId,
    ReederThemeData theme,
    Offset position,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await ReederPopupMenu.show(
      context: context,
      position: position,
      items: [
        ReederPopupMenuItem(
          id: 'export',
          label: tagExportLabel(
              context, '导出 JSON Feed', 'Export JSON Feed'),
        ),
        ReederPopupMenuItem(
          id: 'publish',
          label: tagExportLabel(
              context, '发布到 WebDAV…', 'Publish to WebDAV…'),
          showSeparatorAfter: !tag.isBuiltIn,
        ),
        if (!tag.isBuiltIn)
          ReederPopupMenuItem(
            id: 'rename',
            label: l10n.rename,
          ),
        if (!tag.isBuiltIn)
          ReederPopupMenuItem(
            id: 'delete',
            label: l10n.deleteTag,
            isDestructive: true,
          ),
      ],
    );

    if (selected == null || !context.mounted) return;

    switch (selected) {
      case 'export':
        await shareTagJsonFeed(context, ref, tag: tag, accountId: accountId);
        break;
      case 'publish':
        await publishTagJsonFeed(context, ref, tag: tag, accountId: accountId);
        break;
      case 'rename':
        _showRenameTagDialog(context, ref, tag, theme);
        break;
      case 'delete':
        _showDeleteTagConfirmation(context, ref, tag, theme);
        break;
    }
  }

  // ─── Create Tag Dialog ────────────────────────────────────

  void _showCreateTagDialog(
    BuildContext context,
    WidgetRef ref,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<_TextInputDialogContentState>();

    void submit(String name) {
      if (name.isEmpty) return;
      ref.read(sourceListControllerProvider.notifier).createTag(name);
      Navigator.of(context).pop();
    }

    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.newTag,
        content: _TextInputDialogContent(
          key: key,
          placeholder: l10n.tagName,
          onSubmit: submit,
        ),
        actions: [
          ReederDialogAction(label: l10n.cancel),
          ReederDialogAction(
            label: l10n.create,
            isDefault: true,
            dismissOnTap: false,
            onPressed: () => submit(key.currentState?.value ?? ''),
          ),
        ],
      ),
    );
  }

  // ─── Rename Tag Dialog ────────────────────────────────────

  void _showRenameTagDialog(
    BuildContext context,
    WidgetRef ref,
    dynamic tag,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<_TextInputDialogContentState>();

    void submit(String name) {
      if (name.isEmpty) return;
      ref.read(sourceListControllerProvider.notifier).renameTag(tag.id, name);
      Navigator.of(context).pop();
    }

    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.renameTag,
        content: _TextInputDialogContent(
          key: key,
          initialText: tag.name as String,
          placeholder: l10n.tagName,
          onSubmit: submit,
        ),
        actions: [
          ReederDialogAction(label: l10n.cancel),
          ReederDialogAction(
            label: l10n.rename,
            isDefault: true,
            dismissOnTap: false,
            onPressed: () => submit(key.currentState?.value ?? ''),
          ),
        ],
      ),
    );
  }

  // ─── Delete Tag Confirmation ──────────────────────────────

  void _showDeleteTagConfirmation(
    BuildContext context,
    WidgetRef ref,
    dynamic tag,
    ReederThemeData theme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.deleteTag,
        message: l10n.deleteTagConfirm(tag.name),
        actions: [
          ReederDialogAction(
            label: l10n.cancel,
            isDefault: true,
          ),
          ReederDialogAction(
            label: l10n.delete,
            isDestructive: true,
            onPressed: () async {
              await _runDestructive(
                context, ref, l10n,
                () => ref
                    .read(sourceListControllerProvider.notifier)
                    .deleteTag(tag.id),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Runs a destructive controller operation, surfacing a toast on
  /// success or failure. The page [context] stays valid after the
  /// confirm dialog auto-dismisses.
  ///
  // ponytail: no per-op success l10n key exists, so success reuses
  // refreshComplete. Add a dedicated "deleted" key when i18n grows it.
  Future<void> _runDestructive(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    Future<void> Function() op,
  ) async {
    try {
      await op();
      if (!context.mounted) return;
      ReederToast.show(context, l10n.refreshComplete);
    } catch (e) {
      if (!context.mounted) return;
      ReederToast.show(context, l10n.refreshFailed, isError: true);
    }
  }
}

// ─── Helper Widgets ─────────────────────────────────────────

/// A single flat row of data for the source list, used by the lazy
/// `ListView.builder` so row widgets are constructed on demand.
class _SourceRow {
  final _SourceRowType type;
  final String? title;
  final Widget? icon;
  final int count;
  final bool recent;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onLongPressAt;
  final Folder? folder;
  final bool indented;
  final bool pinned;
  final bool expanded;
  final Feed? feed;
  final Tag? tag;
  final Filter? filter;
  final Widget? trailing;

  const _SourceRow._({
    required this.type,
    this.title,
    this.icon,
    this.count = 0,
    this.recent = false,
    this.onTap,
    this.onLongPressAt,
    this.folder,
    this.indented = false,
    this.pinned = false,
    this.expanded = true,
    this.feed,
    this.tag,
    this.filter,
    this.trailing,
  });

  const _SourceRow.resume(Widget tile)
      : this._(type: _SourceRowType.resume, trailing: tile);
  const _SourceRow.header({required String title, Widget? trailing,
      required bool expanded, required VoidCallback onTap})
      : this._(type: _SourceRowType.header, title: title, trailing: trailing,
            expanded: expanded, onTap: onTap);
  const _SourceRow.feedMessage({String? title, required Widget trailing})
      : this._(type: _SourceRowType.feedMessage, title: title, trailing: trailing);
  const _SourceRow.home({
    required Widget icon,
    required String title,
    int count = 0,
    bool recent = false,
    VoidCallback? onTap,
  }) : this._(
          type: _SourceRowType.home,
          recent: recent,
          icon: icon,
          title: title,
          count: count,
          onTap: onTap,
        );
  const _SourceRow.folder({required Folder folder, bool pinned = false})
      : this._(type: _SourceRowType.folder, folder: folder, pinned: pinned);
  const _SourceRow.feed({required Feed feed, bool indented = false, bool pinned = false})
      : this._(type: _SourceRowType.feed, feed: feed, indented: indented, pinned: pinned);
  const _SourceRow.tag({
    required Tag tag,
    required String title,
    required Widget icon,
    VoidCallback? onTap,
    ValueChanged<Offset>? onLongPressAt,
  }) : this._(
          type: _SourceRowType.tag,
          tag: tag,
          title: title,
          icon: icon,
          onTap: onTap,
          onLongPressAt: onLongPressAt,
        );
  const _SourceRow.filter({
    required Filter filter,
    VoidCallback? onTap,
    ValueChanged<Offset>? onLongPressAt,
  }) : this._(
          type: _SourceRowType.filter,
          filter: filter,
          onTap: onTap,
          onLongPressAt: onLongPressAt,
        );
}

enum _SourceRowType {
  resume,
  feedMessage,
  header,
  home,
  folder,
  feed,
  tag,
  filter,
}

/// A dialog content widget that owns and disposes its own
/// [TextEditingController], fixing the controller leak that came from
/// creating the controller in a dialog-show helper method.
///
/// The parent dialog reads the current trimmed value via a
/// `GlobalKey<_TextInputDialogContentState>` for its Save action, and
/// wires [onSubmit] so the keyboard's "enter" path shares that same save.
class _TextInputDialogContent extends StatefulWidget {
  final String initialText;
  final String placeholder;
  final ValueChanged<String>? onSubmit;

  const _TextInputDialogContent({
    super.key,
    this.initialText = '',
    required this.placeholder,
    this.onSubmit,
  });

  @override
  State<_TextInputDialogContent> createState() =>
      _TextInputDialogContentState();
}

class _TextInputDialogContentState extends State<_TextInputDialogContent> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Current trimmed text, read by the dialog's Save action.
  String get value => _controller.text.trim();

  @override
  Widget build(BuildContext context) {
    return ReederTextField(
      controller: _controller,
      placeholder: widget.placeholder,
      autofocus: true,
      onSubmitted: (v) {
        final name = v.trim();
        if (name.isNotEmpty) widget.onSubmit?.call(name);
      },
    );
  }
}


/// A selectable folder option tile used in the move-to-folder dialog.
class _FolderOptionTile extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback? onTap;

  const _FolderOptionTile({
    required this.label,
    required this.isSelected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppDimensions.spacingS,
          horizontal: AppDimensions.spacing,
        ),
        child: Row(
          children: [
            const Text('📁', style: TextStyle(fontSize: 16)),
            const SizedBox(width: AppDimensions.spacingS),
            Expanded(
              child: Text(
                label,
                style: theme.typography.body.copyWith(
                  color: theme.primaryTextColor,
                ),
              ),
            ),
            if (isSelected)
              Text(
                '✓',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: theme.accentColor,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dialog for configuring individual feed settings.
///
/// Allows setting:
/// - Default viewer (Article / Reader / Browser)
/// - Auto Reader View toggle
class _FeedSettingsDialog extends ConsumerStatefulWidget {
  final Feed feed;
  final WidgetRef ref;

  const _FeedSettingsDialog({
    required this.feed,
    required this.ref,
  });

  @override
  ConsumerState<_FeedSettingsDialog> createState() =>
      _FeedSettingsDialogState();
}

class _FeedSettingsDialogState extends ConsumerState<_FeedSettingsDialog> {
  late ViewerType _selectedViewer;
  late bool _autoReaderView;
  late bool _notificationsEnabled;

  @override
  void initState() {
    super.initState();
    _selectedViewer = widget.feed.defaultViewer;
    _autoReaderView = widget.feed.autoReaderView;
    _notificationsEnabled = widget.feed.notificationsEnabled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);

    final l10n = AppLocalizations.of(context)!;

    return ReederDialog(
      title: l10n.feedSettings,
      width: 320,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Feed info
          Text(
            widget.feed.title,
            style: theme.typography.listTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            widget.feed.feedUrl,
            style: theme.typography.caption.copyWith(
              color: theme.tertiaryTextColor,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppDimensions.spacing),

          // Default Viewer
          Text(
            l10n.defaultViewer,
            style: theme.typography.sectionHeader.copyWith(
              color: theme.secondaryTextColor,
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),

          _ViewerOption(
            label: l10n.articleViewer,
            isSelected: _selectedViewer == ViewerType.article,
            onTap: () => setState(() => _selectedViewer = ViewerType.article),
          ),
          _ViewerOption(
            label: l10n.readerView,
            isSelected: _selectedViewer == ViewerType.reader,
            onTap: () => setState(() => _selectedViewer = ViewerType.reader),
          ),
          _ViewerOption(
            label: l10n.browser,
            isSelected: _selectedViewer == ViewerType.browser,
            onTap: () => setState(() => _selectedViewer = ViewerType.browser),
          ),

          const SizedBox(height: AppDimensions.spacing),

          // Auto Reader View
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.autoReaderView,
                  style: theme.typography.body,
                ),
              ),
              ReederSwitch(
                value: _autoReaderView,
                onChanged: (value) =>
                    setState(() => _autoReaderView = value),
              ),
            ],
          ),

          const SizedBox(height: AppDimensions.spacing),

          // Per-feed notifications
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.notifications,
                  style: theme.typography.body,
                ),
              ),
              ReederSwitch(
                value: _notificationsEnabled,
                onChanged: (value) =>
                    setState(() => _notificationsEnabled = value),
              ),
            ],
          ),
        ],
      ),
      actions: [
        ReederDialogAction(label: l10n.cancel),
        ReederDialogAction(
          label: l10n.save,
          isDefault: true,
          onPressed: () {
            final controller =
                widget.ref.read(sourceListControllerProvider.notifier);
            controller.setFeedDefaultViewer(
              widget.feed.id,
              _selectedViewer,
            );
            if (_autoReaderView != widget.feed.autoReaderView) {
              controller.toggleFeedAutoReaderView(widget.feed.id);
            }
            if (_notificationsEnabled != widget.feed.notificationsEnabled) {
              controller.setFeedNotificationsEnabled(
                widget.feed.id,
                _notificationsEnabled,
              );
            }
          },
        ),
      ],
    );
  }
}

/// A selectable viewer option row.
class _ViewerOption extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback? onTap;

  const _ViewerOption({
    required this.label,
    required this.isSelected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppDimensions.spacingXS),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.typography.body.copyWith(
                  color: theme.primaryTextColor,
                ),
              ),
            ),
            if (isSelected)
              Text(
                '✓',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: theme.accentColor,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
