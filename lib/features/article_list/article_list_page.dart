import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/pull_to_refresh.dart';
import '../../shared/widgets/shimmer_loading.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/error_state.dart';
import '../../shared/widgets/sync_icon_button.dart';
import '../../shared/widgets/reeder_popup_menu.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../../data/services/scroll_position_service.dart';
import '../../data/models/feed_item.dart';
import '../../data/models/tag.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../data/services/sync/sync_models.dart';
import '../media/media_launcher.dart';
import '../source_list/source_list_controller.dart';
import 'article_list_controller.dart';
import '../../shared/widgets/feed_icon.dart';
import 'grouped_items.dart';
import 'widgets/article_list_item.dart';
import 'widgets/article_list_item_compact.dart';
import 'widgets/timeline_control_button.dart';
import 'widgets/scroll_past_probe.dart';

/// The article list page displaying a timeline of feed items.
///
/// Supports multiple timeline types:
/// - Unified timeline (all feeds)
/// - Category timeline (articles/podcasts/videos)
/// - Folder timeline (feeds in a folder)
/// - Single feed timeline
/// - Tag timeline
class ArticleListPage extends ConsumerStatefulWidget {
  /// The timeline identifier (e.g., "all", "feed_123", "tag_5").
  final String timelineId;

  const ArticleListPage({
    super.key,
    required this.timelineId,
  });

  @override
  ConsumerState<ArticleListPage> createState() => _ArticleListPageState();
}

class _ArticleListPageState extends ConsumerState<ArticleListPage> {
  final ScrollController _scrollController = ScrollController();
  bool _isRefreshing = false;
  bool _hasRestoredPosition = false;

  /// Cached reference to avoid using ref after dispose.
  late final ScrollPositionService _scrollService;

  ArticleListController get _listController =>
      ref.read(articleListControllerProvider(widget.timelineId).notifier);

  /// Rows that scrolled past the viewport, for "mark as read on scroll".
  final ScrollPastReporter _scrollPast = ScrollPastReporter();

  /// Previous scroll offset, to tell down-scrolls from up-scrolls.
  double? _lastScrollOffset;

  /// Set while the list is programmatically positioned (e.g. restoring a saved
  /// scroll position) so rows above the viewport aren't marked read.
  bool _suppressScrollRead = false;

  /// Coalesces scrolled-past checks to one per frame.
  bool _scrollReadCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    _scrollService = ref.read(scrollPositionServiceProvider);
    _scrollController.addListener(_onScroll);
    _restoreScrollPosition();
  }

  @override
  void dispose() {
    final offset = _lastScrollOffset;
    if (offset != null) {
      _scrollService.savePositionImmediate(
        timelineId: widget.timelineId,
        scrollOffset: offset,
      );
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  /// Restores the saved scroll position for this timeline.
  Future<void> _restoreScrollPosition() async {
    final scrollService = ref.read(scrollPositionServiceProvider);
    final savedPosition = await scrollService.getPosition(widget.timelineId);
    if (savedPosition != null && mounted && !_hasRestoredPosition) {
      _hasRestoredPosition = true;
      // Wait for the list to be built before jumping to position
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients && mounted) {
          _suppressScrollRead = true;
          _scrollController.jumpTo(savedPosition.scrollOffset);
          _lastScrollOffset = savedPosition.scrollOffset;
          // Rows above a restored position were never actually read now.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _suppressScrollRead = false;
          });
        }
      });
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final scrollingDown = position.pixels > (_lastScrollOffset ?? 0);
    _lastScrollOffset = position.pixels;

    if (position.hasContentDimensions &&
        position.extentAfter < position.viewportDimension) {
      _listController.loadMore();
    }

    // Mark as read on scroll: only on the way down, so scrolling back up never
    // consumes unread articles the user is heading towards.
    if (scrollingDown && !_suppressScrollRead) {
      _scheduleScrollReadCheck();
    }
  }

  bool _onScrollEnd(ScrollEndNotification notification) {
    if (notification.depth == 0 && _lastScrollOffset != null) {
      _scrollService.savePositionDebounced(
        timelineId: widget.timelineId,
        scrollOffset: notification.metrics.pixels,
      );
    }
    return false;
  }

  /// Runs the scrolled-past check off the scroll notification.
  ///
  /// The check reads live render geometry and then updates provider state;
  /// both are safer after the current frame's layout finishes, and a frame of
  /// latency is invisible here (a row stays above the top for several frames).
  void _scheduleScrollReadCheck() {
    if (_scrollReadCheckScheduled) return;
    _scrollReadCheckScheduled = true;
    scheduleMicrotask(() {
      _scrollReadCheckScheduled = false;
      if (!mounted || _suppressScrollRead) return;
      if (!ref.read(markReadOnScrollProvider)) return;

      final scrolledPast = _scrollPast.collectScrolledPast();
      if (scrolledPast.isNotEmpty) {
        _listController.markReadOnScroll(scrolledPast);
      }
    });
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _onRefresh() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);

    try {
      await ref.read(articleListControllerProvider(widget.timelineId).notifier).refresh();
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  Future<void> _pullToRefresh() async {
    try {
      await _onRefresh();
    } catch (_) {
      if (mounted) ReederToast.show(context, AppLocalizations.of(context)!.refreshFailed, isError: true);
    }
  }

  Future<void> _setUnreadOnly(bool unreadOnly) async {
    final globalUnread = ref.read(hideReadArticlesProvider);
    if (widget.timelineId == 'unread') {
      if (unreadOnly) return;
      if (globalUnread) await ref.read(settingsProvider.notifier).toggleHideReadArticles();
      if (mounted) {
        ref.read(readingLengthProvider('all').notifier).state = ref.read(readingLengthProvider('unread'));
        ref.invalidate(articleListControllerProvider('all'));
        context.pushReplacement('/timeline/all');
      }
    } else if (globalUnread != unreadOnly) {
      await ref.read(articleListControllerProvider(widget.timelineId).notifier).toggleHideRead();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final listState = ref.watch(articleListControllerProvider(widget.timelineId));
    final length = ref.watch(readingLengthProvider(widget.timelineId));
    final isCompact = ref.watch(compactModeProvider);
    final syncStatus = ref.watch(syncStatusProvider);
    final markReadOnScroll = ref.watch(markReadOnScrollProvider);

    final sourceState = ref.watch(sourceListControllerProvider).valueOrNull;
    final title = _resolveTitle(widget.timelineId, l10n, sourceState);
    final showReadFilter = !widget.timelineId.startsWith('tag_') &&
        !widget.timelineId.startsWith('filter_');
    final unreadOnly = widget.timelineId == 'unread' || ref.watch(hideReadArticlesProvider);

    return ReederScaffold(
      navBar: ReederNavBar(
        title: title,
        showBackButton: true,
        onBack: () => context.pop(),
        actions: [
          SyncIconButton(
            externalActive: _isRefreshing || syncStatus.valueOrNull == SyncStatus.syncing,
            label: l10n.refresh,
            successMessage: l10n.refreshComplete,
            errorMessage: l10n.refreshFailed,
            onSync: _onRefresh,
          ),
          TimelineControlButton(
            timelineId: widget.timelineId,
            title: title,
            onScrollToTop: _scrollToTop,
          ),
        ],
      ),
      body: Column(
        children: [
          if (showReadFilter)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppDimensions.pagePaddingH, vertical: AppDimensions.spacingS),
              child: CupertinoSlidingSegmentedControl<bool>(
                groupValue: unreadOnly,
                backgroundColor: theme.cardBackgroundColor,
                thumbColor: theme.separatorColor,
                children: {
                  for (final entry in {true: l10n.unread, false: l10n.all}.entries)
                    entry.key: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppDimensions.spacingM),
                      child: Text(entry.value, style: theme.typography.body.copyWith(
                        color: entry.key == unreadOnly ? theme.primaryTextColor : theme.secondaryTextColor,
                      )),
                    ),
                },
                onValueChanged: (value) {
                  if (value != null) _setUnreadOnly(value);
                },
              ),
            ),
          if (length != null)
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => ref.read(readingLengthProvider(widget.timelineId).notifier).state = null,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(length == ReadingLength.short ? l10n.shortReads : l10n.longReads),
                const SizedBox(width: 6),
                Icon(CupertinoIcons.clear_circled, size: 18, semanticLabel: l10n.anyReadLength),
              ]),
            ),
          Expanded(
            child: listState.when(
              data: (state) => NotificationListener<ScrollEndNotification>(
                onNotification: _onScrollEnd,
                child: PullToRefresh(
                  onRefresh: _pullToRefresh,
                  child: _buildList(context, state, theme, isCompact, markReadOnScroll,
                      unreadOnly: showReadFilter && unreadOnly),
                ),
              ),
              loading: () => ShimmerLoading(compact: isCompact),
              error: (e, _) => ErrorState(
                message: l10n.failedToLoadArticles,
                details: '$e',
                onRetry: _pullToRefresh,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ArticleListState state,
    ReederThemeData theme,
    bool isCompact,
    bool markReadOnScroll, {
    required bool unreadOnly,
  }) {
    final l10n = AppLocalizations.of(context)!;

    if (state.items.isEmpty) {
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: unreadOnly
                ? EmptyState(icon: '✓', title: l10n.noUnreadArticles,
                    actionLabel: l10n.showReadArticles, onAction: () => _setUnreadOnly(false))
                : EmptyState.articles(onAction: () => context.push('/search')),
          ),
        ],
      );
    }

    // "Group by feed" reshapes the loaded window into feed sections. The
    // grouping is computed per build (O(n) over the loaded window) and keeps
    // the incoming sort order, so it never re-sorts behind the user's back.
    final groupedRows =
        ref.watch(groupByFeedProvider) ? groupItemsByFeed(state.items) : null;
    final bodyRowCount = groupedRows?.length ?? state.items.length;

    // Row id -> row index for the current window. Handed to the delegate's
    // `findChildIndexCallback`, which is what lets Flutter keep every surviving
    // row's Element/State when rows disappear above it (mark-read-on-scroll, or
    // hide-read dropping the article you just opened). Without it the whole
    // window below the gap is rebuilt from scratch.
    final indexById = <int, int>{};
    if (groupedRows == null) {
      for (var i = 0; i < state.items.length; i++) {
        indexById[state.items[i].id] = i;
      }
    } else {
      for (var i = 0; i < groupedRows.length; i++) {
        final row = groupedRows[i];
        if (row is GroupedArticle) indexById[row.item.id] = i;
      }
    }

    return ListView.custom(
      physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
      controller: _scrollController,
      padding: EdgeInsets.zero,
      childrenDelegate: SliverChildBuilderDelegate(
        (context, index) {
          if (index >= bodyRowCount) return _buildLoadingMore(theme, l10n);

          if (groupedRows != null) {
            switch (groupedRows[index]) {
              case FeedGroupHeader(:final feedId, :final itemCount):
                return _buildGroupHeader(
                  state,
                  feedId,
                  itemCount,
                  theme,
                  isCompact,
                );
              case GroupedArticle(:final item):
                return _buildItemRow(
                  context,
                  state,
                  item,
                  theme,
                  isCompact,
                  markReadOnScroll,
                );
            }
          }

          return _buildItemRow(
            context,
            state,
            state.items[index],
            theme,
            isCompact,
            markReadOnScroll,
          );
        },
        childCount: bodyRowCount + (state.hasMore ? 1 : 0),
        findChildIndexCallback: (key) {
          if (key is ValueKey<int>) return indexById[key.value];
          return null;
        },
      ),
    );
  }

  /// Bottom "loading more" row.
  Widget _buildLoadingMore(ReederThemeData theme, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.all(AppDimensions.spacing),
      child: Center(
        child: Text(
          l10n.loadingMore,
          style: theme.typography.caption.copyWith(
            color: theme.secondaryTextColor,
          ),
        ),
      ),
    );
  }

  /// Per-feed separator shown when "Group by Feed" is enabled.
  Widget _buildGroupHeader(
    ArticleListState state,
    int feedId,
    int itemCount,
    ReederThemeData theme,
    bool isCompact,
  ) {
    final title = state.feedTitles[feedId] ?? '';
    return Container(
      color: theme.secondaryBackgroundColor,
      padding: const EdgeInsets.only(
        left: AppDimensions.listItemPaddingH,
        right: AppDimensions.listItemPaddingH,
        top: AppDimensions.spacingS,
        bottom: AppDimensions.spacingXS,
      ),
      child: Row(
        children: [
          FeedIcon(
            iconUrl: state.feedIcons[feedId],
            title: title,
            size: 16,
          ),
          const SizedBox(width: AppDimensions.spacingS),
          Expanded(
            child: Text(
              title,
              style: theme.typography.sectionHeader.copyWith(
                color: theme.secondaryTextColor,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '$itemCount',
            style: theme.typography.caption.copyWith(
              color: theme.tertiaryTextColor,
            ),
          ),
        ],
      ),
    );
  }

  /// Builds a single article row (tap, long-press menu, scroll-read probe).
  Widget _buildItemRow(
    BuildContext context,
    ArticleListState state,
    FeedItem item,
    ReederThemeData theme,
    bool isCompact,
    bool markReadOnScroll,
  ) {
    void openItem() => launchMedia(
              context,
              ref,
              item,
              timelineId: widget.timelineId,
              feedTitle: state.feedTitles[item.feedId],
              openArticle: () => context.push(
                '/timeline/${widget.timelineId}/article/${item.id}',
              ),
            );

        // Long-press opens the action menu under the finger. The row keeps
        // tap-to-open; horizontal swipes are left to the back gesture and to
        // horizontal scrolling instead of stealing them for actions.
        void onLongPressAt(Offset position) =>
            _showItemActions(context, position, item);

        final row = isCompact
            ? ArticleListItemCompact(
                item: item,
                feedTitle: state.feedTitles[item.feedId],
                onTap: openItem,
                onLongPressAt: onLongPressAt,
              )
            : ArticleListItem(
                item: item,
                feedTitle: state.feedTitles[item.feedId],
                feedIconUrl: state.feedIcons[item.feedId],
                onTap: openItem,
                onLongPressAt: onLongPressAt,
                animate: false,
              );

        // Report the row's position so "mark as read on scroll" knows when it
        // has left the viewport. Only wrapped when the setting is on, so the
        // default path costs nothing.
    // A stable key per item is what makes `findChildIndexCallback` work: rows
    // keep their Element/State when the window shifts instead of being rebuilt.
    return KeyedSubtree(
      key: ValueKey<int>(item.id),
      child: markReadOnScroll
          ? ScrollPastProbe(
              itemId: item.id,
              reporter: _scrollPast,
              child: row,
            )
          : row,
    );
  }

  /// Opens the long-press action menu for [item] at [position].
  Future<void> _showItemActions(
    BuildContext context,
    Offset position,
    FeedItem item,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await ReederPopupMenu.show(
      context: context,
      position: position,
      items: [
        ReederPopupMenuItem(
          id: 'share',
          label: l10n.share,
          icon: const Text('↗', style: TextStyle(fontSize: 16)),
        ),
        ReederPopupMenuItem(
          id: 'toggle_star',
          label: item.isStarred ? l10n.unstar : l10n.star,
          icon: Text(
            item.isStarred ? '★' : '☆',
            style: const TextStyle(fontSize: 16),
          ),
        ),
        ReederPopupMenuItem(
          id: 'later',
          label: l10n.later,
          icon: const Text('🕐', style: TextStyle(fontSize: 16)),
        ),
        ReederPopupMenuItem(
          id: 'toggle_read',
          label: item.isRead ? l10n.markUnread : l10n.markRead,
          icon: Text(
            item.isRead ? '●' : '○',
            style: const TextStyle(fontSize: 16),
          ),
          showSeparatorAfter: false,
        ),
      ],
    );

    if (selected == null || !mounted) return;
    switch (selected) {
      case 'share':
        if (item.url.isNotEmpty) await Share.share(item.url);
        break;
      case 'toggle_star':
        await _toggleStarred(item.id, item.isStarred);
        break;
      case 'later':
        await _toggleLater(item.id);
        break;
      case 'toggle_read':
        await _toggleReadState(item.id, item.isRead);
        break;
    }
  }

  /// Toggles the "Later" tag on an article.
  Future<void> _toggleLater(int itemId) async {
    final tagRepo = ref.read(tagRepositoryProvider);
    final laterTag = await tagRepo.getLaterTag();
    if (laterTag != null) {
      await tagRepo.toggleTag(laterTag.id, itemId);
    }
    if (mounted) {
      ref.read(articleListControllerProvider(widget.timelineId).notifier).reload();
      // Keeps the "Later" badge on the source list in sync.
      ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  /// Toggles the read/unread state of an article (with remote sync).
  Future<void> _toggleReadState(int itemId, bool isCurrentlyRead) async {
    final syncBridge = ref.read(syncBridgeProvider);
    if (isCurrentlyRead) {
      await syncBridge.markAsUnreadWithSync([itemId]);
    } else {
      await syncBridge.markAsReadWithSync([itemId]);
    }
    // Reload list to reflect changes
    if (mounted) {
      ref.read(articleListControllerProvider(widget.timelineId).notifier).reload();
      // Badge refresh only — coalesced so rapid toggles don't reload the whole
      // source list each time.
      ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  /// Toggles the starred state of an article (with remote sync).
  Future<void> _toggleStarred(int itemId, bool isCurrentlyStarred) async {
    final syncBridge = ref.read(syncBridgeProvider);
    if (isCurrentlyStarred) {
      await syncBridge.markAsUnstarredWithSync([itemId]);
    } else {
      await syncBridge.markAsStarredWithSync([itemId]);
    }
    // Reload list to reflect changes
    if (mounted) {
      ref.read(articleListControllerProvider(widget.timelineId).notifier).reload();
      // The Favorites badge counts starred articles, so it moves too.
      ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  String _resolveTitle(String timelineId, AppLocalizations l10n, SourceListState? sources) {
    if (timelineId == 'all' || timelineId == 'unread') return l10n.timeline;
    if (timelineId == 'recent') return l10n.last24Hours;
    if (timelineId == 'articles') return l10n.timelineArticles;
    if (timelineId == 'podcasts') return l10n.podcasts;
    if (timelineId == 'videos') return l10n.videos;
    final separator = timelineId.indexOf('_');
    if (separator < 0) return l10n.timeline;
    final id = int.tryParse(timelineId.substring(separator + 1));
    return switch (timelineId.substring(0, separator)) {
      'feed' => sources?.feeds.where((feed) => feed.id == id).firstOrNull?.title ?? l10n.timelineFeed,
      'folder' => sources?.folders.where((folder) => folder.id == id).firstOrNull?.name ?? l10n.timelineFolder,
      'tag' => _tagTitle(sources?.tags.where((tag) => tag.id == id).firstOrNull, l10n),
      'filter' => sources?.filters.where((filter) => filter.id == id).firstOrNull?.name ?? l10n.timelineFilter,
      _ => l10n.timeline,
    };
  }

  String _tagTitle(Tag? tag, AppLocalizations l10n) {
    if (tag == null) return l10n.timelineTag;
    if (!tag.isBuiltIn) return tag.name;
    return switch (tag.name) {
      TagNames.laterName => l10n.later,
      TagNames.favoritesName => l10n.favorite,
      TagNames.bookmarksName => l10n.bookmark,
      _ => tag.name,
    };
  }
}
