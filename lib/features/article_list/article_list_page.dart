import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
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
import '../../data/services/article_duplicates.dart';
import '../../data/services/reading_position_auto_sync.dart';
import '../../data/services/scroll_position_service.dart';
import '../../data/models/feed_item.dart';
import '../../data/models/tag.dart';
import '../../data/models/search_options.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../data/services/sync/sync_models.dart';
import '../article_detail/widgets/reading_shortcuts.dart';
import '../podcast_player/episode_actions.dart';
import '../media/media_launcher.dart';
import '../filter/filter_editor_strings.dart';
import '../mutes/mute_ui.dart';
import '../source_list/source_list_controller.dart';
import '../source_list/smart_lists.dart';
import 'article_highlights.dart';
import 'article_list_controller.dart';
import '../../shared/widgets/feed_icon.dart';
import 'article_list_strings.dart';
import 'article_sources.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import 'grouped_items.dart';
import 'widgets/article_list_item.dart';
import 'widgets/article_shortcut_actions.dart';
import 'swipe_action.dart';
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
  final bool startAtTop;

  const ArticleListPage({
    super.key,
    this.startAtTop = false,
    required this.timelineId,
  });

  @override
  ConsumerState<ArticleListPage> createState() => _ArticleListPageState();
}

class _ArticleListPageState extends ConsumerState<ArticleListPage> {
  final ScrollController _scrollController = ScrollController();
  final _shortcutFocus = FocusNode(debugLabel: 'timeline shortcuts');
  bool _openingArticle = false;
  bool _isRefreshing = false;
  Object? _window;
  int _move = 0;
  String _positionKey = '';
  Map<int, int> _rowIndices = const {};
  int _rowCount = 0;
  List<FeedItem>? _loadedItems;
  late ArticleSources _sources;
  late DuplicateVisibility _visibility;
  DuplicateArticleGroups _duplicateGroups = DuplicateArticleGroups.empty;
  ArticleSources? _duplicateGroupsSource;
  Map<int, int?>? _duplicateGroupsFolders;

  /// Cached reference to avoid using ref after dispose.
  late final ScrollPositionService _scrollService;

  ArticleListController get _listController =>
      ref.read(articleListControllerProvider(widget.timelineId).notifier);

  /// Rows that scrolled past the viewport, for "mark as read on scroll".
  final ScrollPastReporter _scrollPast = ScrollPastReporter();
  final _readHeights = <int, double>{};
  final _headers = ScrollPastReporter();
  final _headerHeights = <int, double>{};
  static const _readFade = Duration(milliseconds: 180);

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
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _shortcutFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _saveAnchor() {
    if (!mounted || _suppressScrollRead || !_scrollController.hasClients) return;
    final first = _scrollPast.firstVisible();
    final items = ref.read(articleListControllerProvider(widget.timelineId)).asData?.value.items;
    if (first == null || items == null || _window != _listController.window) return;
    final item = items.where((row) => row.id == first.$1).firstOrNull;
    if (item == null) return;
    unawaited(_scrollService.savePosition(
      timelineId: _positionKey, accountId: _listController.accountId,
      item: item, itemOffset: first.$2, pixels: _scrollController.offset,
    ));
  }

  void _startWindow() {
    final controller = _listController;
    if (_window == controller.window) return;
    final key = '${controller.accountId ?? 0}/${widget.timelineId}/'
        '${ref.read(sortOrderProvider).name}/${ref.read(hideReadArticlesProvider)}/'
        '${controller.readingLength?.name ?? 'any'}/${ref.read(groupByFeedProvider)}';
    // A cached manual refresh belongs to the previous visit, not this one.
    final start = _window == null ? widget.startAtTop : controller.refreshedWindow;
    final unreadStart = controller.unreadOnly && key != _positionKey;
    _readHeights.clear();
    _headerHeights.clear();
    final initial = _window == null && GoRouter.maybeOf(context) != null
        ? GoRouterState.of(context).extra
        : null;
    _window = controller.window;
    _positionKey = key;
    if (initial is TimelineJump) {
      _jump(initial);
    } else {
      unawaited(_restore(start: start, unreadStart: unreadStart));
    }
  }

  void _jump(TimelineJump jump) {
    if (_window == null) return;
    _shortcutFocus.requestFocus();
    unawaited(_restore(
        latest: jump == TimelineJump.latest, start: jump == TimelineJump.top));
  }

  FeedItem? get _shortcutItem {
    final row = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<ScrollPastProbe>();
    final focused = row?.reporter == _scrollPast ? row?.itemId : null;
    final bounds = focused == null ? null : _scrollPast.rowBounds()[focused];
    final id = bounds != null && bounds.bottom > 0 &&
        _scrollController.hasClients && bounds.top < _scrollController.position.viewportDimension
        ? focused
        : _scrollPast.firstVisible()?.$1;
    if (id == null) return null;
    final state = ref.read(articleListControllerProvider(widget.timelineId));
    return state.valueOrNull?.items.where((item) => item.id == id).firstOrNull;
  }

  void _scrollScreen(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    position.pointerScroll(direction * position.viewportDimension * .9);
  }

  Future<void> _restore({bool latest = false, bool start = false, bool unreadStart = false}) async {
    final move = ++_move;
    _suppressScrollRead = true;
    final controller = _listController;
    final oldest = ref.read(sortOrderProvider) == SortOrder.oldest;
    bool active() => mounted && move == _move && controller == _listController;
    try {
      final saved = latest || start ? null : await _scrollService.getPosition(_positionKey);
      if (!active()) return;
      if (!start && unreadStart) {
        start = saved == null;
        if (saved != null) {
          try {
            start = !await ref.read(readingPositionSyncProvider).timelineEnabled(controller.accountId);
          } catch (_) {
            // Leave the imported position intact if secure storage is locked.
            return;
          }
          if (!active()) return;
        }
      }
      if (!latest && !start && saved == null) return;
      final date = saved?.itemDate;
      final id = saved?.lastItemId;
      FeedItem? target;
      while (active()) {
        final state = ref.read(articleListControllerProvider(widget.timelineId)).asData?.value;
        if (state == null || state.items.isEmpty) return;
        if (start || (latest && !oldest)) {
          target = state.items.first;
          break;
        }
        if (!latest && date != null && id != null) {
          final ascendingId = oldest || widget.timelineId.startsWith('tag_');
          target = state.items.where((row) {
            final order = row.publishedAt.compareTo(date);
            if (order != 0) return oldest ? order > 0 : order < 0;
            return ascendingId ? row.id >= id : row.id <= id;
          }).firstOrNull;
          if (target != null) break;
        }
        if (!state.hasMore) {
          target = state.items.last;
          break;
        }
        await controller.loadMore(limit: 200);
        if (!active() || ref.read(articleListControllerProvider(widget.timelineId)).valueOrNull == state) return;
      }
      if (target == null) return;
      // Estimate the row once, then correct from mounted geometry for variable heights.
      for (var attempt = 0; attempt < 8; attempt++) {
        await WidgetsBinding.instance.endOfFrame;
        if (!active() || !_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (!pos.hasContentDimensions) continue;
        final anchorId =
            _visibility.anchorFor(_sources.indices[target.id] ?? target.id);
        final index = _rowIndices[anchorId];
        if (index == null || _rowCount == 0) return;
        final top = _scrollPast.topOf(anchorId);
        final rowHeight = (pos.maxScrollExtent + pos.viewportDimension) / _rowCount;
        final first = _scrollPast.firstVisible();
        final firstIndex = first == null ? null : _rowIndices[first.$1];
        final delta = top ?? (firstIndex == null ? index * rowHeight - pos.pixels
            : (index - firstIndex) * rowHeight + first!.$2);
        final y = start ? 0.0 : (pos.pixels + delta - (saved?.itemOffset ?? 0)).clamp(0.0, pos.maxScrollExtent);
        if ((y - pos.pixels).abs() < 1) break;
        pos.jumpTo(y);
      }
    } finally {
      if (active()) {
        _suppressScrollRead = false;
        if (latest || start) _saveAnchor();
      }
    }
  }

  Future<void> _showUpdates(Offset position) async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await ReederPopupMenu.show(context: context, position: position, items: [
      ReederPopupMenuItem(id: 'keep', label: l10n.keepPosition),
      ReederPopupMenuItem(id: 'latest', label: l10n.jumpToLatest),
      ReederPopupMenuItem(id: 'recent', label: l10n.last24Hours),
    ]);
    if (!mounted || choice == null) return;
    setState(() => _listController.updateCount = 0);
    if (choice == 'latest') return _restore(latest: true);
    if (choice == 'recent') {
      if (widget.timelineId == 'recent') {
        await _restore(start: true);
      } else {
        ref.invalidate(articleListControllerProvider('recent'));
        context.push('/timeline/recent?start=1');
      }
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final scrollingDown = position.pixels > (_lastScrollOffset ?? 0);
    _lastScrollOffset = position.pixels;

    if (!_suppressScrollRead && position.hasContentDimensions &&
        position.extentAfter < position.viewportDimension) {
      _listController.loadMore();
    }

    // Mark as read on scroll: only on the way down, so scrolling back up never
    // consumes unread articles the user is heading towards.
    if (scrollingDown && !_suppressScrollRead) {
      _scheduleScrollReadCheck();
    }
  }

  // Wait for the fling to settle. Removing a row above the viewport must
  // subtract its measured height from the offset in the same frame.
  void _removeOffscreen() {
    if (!mounted || !_scrollController.hasClients || _suppressScrollRead ||
        _scrollController.position.isScrollingNotifier.value) {
      return;
    }
    final controller = _listController;
    if (controller.pendingRemoval.isEmpty || controller.window != _window) return;
    final bounds = _scrollPast.rowBounds();
    final first = _scrollPast.firstVisible();
    if (first == null) return;
    final topIndex = _rowIndices[first.$1];
    if (topIndex == null) return;
    final viewport = _scrollController.position.viewportDimension;
    final remove = <int>{};
    var above = 0.0;
    for (final id in controller.pendingRemoval) {
      final main = _sources.indices[id] ?? id;
      final row = bounds[main];
      if (row != null && row.bottom > 0 && row.top < viewport) continue;
      final index = _rowIndices[main];
      if (index == null) continue;
      if (index < topIndex && main == id) {
        final height = row?.height ?? _readHeights[id];
        if (height == null) continue;
        above += height;
      }
      remove.add(id);
    }
    if (remove.isEmpty) return;
    if (above > 0 && ref.read(groupByFeedProvider)) {
      final remaining = <int>{};
      final removedAbove = <int>{};
      for (final row in _sources.rows) {
        if (!remove.contains(row.id)) {
          remaining.add(row.feedId);
        } else if (_rowIndices[row.id]! < topIndex) {
          removedAbove.add(row.feedId);
        }
      }
      for (final feed in removedAbove.difference(remaining)) {
        final height = _headerHeights[feed];
        if (height == null) return;
        above += height;
      }
    }
    controller.removeOffscreen(remove);
    _readHeights.removeWhere((id, _) => remove.contains(id));
    if (above > 0) {
      _scrollController.jumpTo((_scrollController.offset - above).clamp(0.0, double.infinity));
    }
  }

  bool _onScrollEnd(ScrollEndNotification notification) {
    if (notification.depth == 0 && !_suppressScrollRead && _lastScrollOffset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _removeOffscreen();
        _saveAnchor();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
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
    final provider = articleListControllerProvider(widget.timelineId);
    ref.listen(timelineJumpProvider(widget.timelineId), (_, jump) {
      if (jump == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) _jump(jump);
      });
    });
    ref.listen(timelineSyncProvider, (_, __) {
      if (_isRefreshing || _window == null) return;
      _saveAnchor();
      unawaited(_listController.reload());
    });
    ref.listen(provider, (previous, next) {
      if (next.asData?.value.layout != null && _listController.pendingRemoval.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _removeOffscreen());
      }
    });
    final layoutState = ref.watch(provider.select((value) {
      final layout = value.asData?.value.layout;
      return layout == null ? value : AsyncData(layout);
    }));
    final length = ref.watch(readingLengthProvider(widget.timelineId));
    final isCompact = ref.watch(compactModeProvider);
    final syncStatus = ref.watch(syncStatusProvider);
    final highlightProvider = articleHighlightsProvider(_listController.accountId);
    final layout = layoutState.asData?.value;
    final highlights = layout == null ? null : ref.watch(highlightProvider);
    // Restore the anchor only after we know which folded members remain visible.
    final listState = layout != null &&
            layout.items.isNotEmpty &&
            layout.foldedGroups.isNotEmpty
        ? highlights!.whenData((_) => layout)
        : layoutState;
    if (listState.hasValue && !listState.isLoading) _startWindow();
    final updates = _listController.updateCount;

    final sourceState = ref.watch(sourceListControllerProvider).valueOrNull;
    final title = _resolveTitle(widget.timelineId, l10n, sourceState);
    final showReadFilter = SmartList.from(widget.timelineId) == null && !widget.timelineId.startsWith('tag_') &&
        !widget.timelineId.startsWith('filter_');
    final unreadOnly = widget.timelineId == 'unread' || ref.watch(hideReadArticlesProvider);

    final scaffold = ReederScaffold(
      navBar: ReederNavBar(
        title: title,
        showBackButton: true,
        onBack: () => context.pop(),
        actions: [
          SyncIconButton(
            importAccountId: ref.watch(initialImportProvider),
            externalActive: _isRefreshing || syncStatus.valueOrNull == SyncStatus.syncing,
            label: l10n.refresh,
            successMessage: l10n.refreshComplete,
            errorMessage: l10n.refreshFailed,
            onSync: _onRefresh,
          ),
          if (listState.hasValue)
            TimelineControlButton(
              timelineId: widget.timelineId,
              title: title,
              onScrollToTop: _scrollToTop,
              firstVisibleId: () => _scrollPast.firstVisible()?.$1,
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
          if (updates > 0)
            Builder(builder: (context) => CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () {
                final box = context.findRenderObject()! as RenderBox;
                _showUpdates(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
              },
              child: Text(l10n.timelineUpdates(updates)),
            )),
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
              data: (state) => NotificationListener<ScrollStartNotification>(
                onNotification: (event) {
                  if (event.depth == 0 && _listController.pendingRemoval.isNotEmpty) {
                    for (final entry in _headers.rowBounds().entries) {
                      _headerHeights[entry.key] = entry.value.height;
                    }
                    final bounds = _scrollPast.rowBounds();
                    for (final id in _listController.pendingRemoval) {
                      final row = bounds[id];
                      if (row != null) _readHeights[id] = row.height;
                    }
                  }
                  if (event.depth == 0 && event.dragDetails != null) {
                    _move++;
                    _suppressScrollRead = false;
                  }
                  return false;
                },
                child: NotificationListener<ScrollEndNotification>(
                  onNotification: _onScrollEnd,
                  child: PullToRefresh(
                    onRefresh: _pullToRefresh,
                    child: AnimatedSwitcher(
                      duration: _readFade,
                      child: _buildList(context, state, theme, isCompact,
                          highlights: highlights?.valueOrNull,
                          unreadOnly: showReadFilter && unreadOnly),
                    ),
                  ),
                ),
              ),
              loading: () => ShimmerLoading(compact: isCompact),
              error: (e, _) => e is InvalidSavedSearch
                  ? ErrorState(
                      message: FilterEditorStrings.of(context).invalidTimeline,
                      retryLabel: l10n.editFilter,
                      onRetry: () => context
                          .push('/filter/${widget.timelineId.substring(7)}'),
                    )
                  : ErrorState(
                      message: l10n.failedToLoadArticles,
                      details: '$e',
                      retryLabel: l10n.retry,
                      onRetry: highlights?.hasError == true
                          ? () => ref.invalidate(highlightProvider)
                          : _pullToRefresh,
                    ),
            ),
          ),
        ],
      ),
    );
    return ReadingShortcuts(
      focusNode: _shortcutFocus,
      onAdjacent: ({required newer}) {
        final item = _shortcutItem;
        if (item != null) _openNextArticle(item, newer: newer);
      },
      onOpen: () {
        final item = _shortcutItem;
        if (item != null) openArticleExternally(context, item.url);
      },
      onLater: () {
        final item = _shortcutItem;
        if (item != null) _toggleLater(item.id);
      },
      onBookmark: () {
        final item = _shortcutItem;
        if (item != null) _toggleTag(item.id, bookmark: true);
      },
      onFavorite: () {
        final item = _shortcutItem;
        if (item != null) _toggleStarred(item.id, item.isStarred);
      },
      onTimeline: _jump,
      onSpace: (repeat) {
        final item = _shortcutItem;
        if (item == null || resolveMediaKind(item) == MediaKind.article) {
          _scrollScreen(1);
        } else if (!repeat) {
          playArticleMedia(context, ref, item, widget.timelineId,
              layout?.feedTitles[item.feedId]);
        }
      },
      onBackward: () => _scrollScreen(-1),
      child: scaffold,
    );
  }

  Widget _buildList(
    BuildContext context,
    ArticleListState state,
    ReederThemeData theme,
    bool isCompact, {
    required HighlightRules? highlights,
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
    if (!identical(state.items, _loadedItems)) {
      _loadedItems = state.items;
      _sources = ArticleSources(state.items);
      if (_sources.copies.isNotEmpty && state.hasMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients && _scrollController.position.extentAfter < 100) {
            _listController.loadMore();
          }
        });
      }
    }
    if (!identical(_duplicateGroupsSource, _sources) ||
        !identical(_duplicateGroupsFolders, state.feedFolders)) {
      _duplicateGroupsSource = _sources;
      _duplicateGroupsFolders = state.feedFolders;
      _duplicateGroups =
          DuplicateArticleGroups.build(_sources.rows, state.feedFolders);
    }
    _visibility = DuplicateVisibility(
        _duplicateGroups, state.foldedGroups, highlights ?? HighlightRules.empty);
    final visible = _sources.rows.where(_visibility.isVisible).toList();
    final groupedRows = ref.watch(groupByFeedProvider) ? _listController.groupedRows(visible) : null;
    final bodyRowCount = groupedRows?.length ?? visible.length;

    // Row id -> row index for the current window. Handed to the delegate's
    // `findChildIndexCallback`, which is what lets Flutter keep every surviving
    // row's Element/State when rows disappear above it (mark-read-on-scroll, or
    // hide-read dropping the article you just opened). Without it the whole
    // window below the gap is rebuilt from scratch.
    final indexById = <int, int>{};
    if (groupedRows == null) {
      for (var i = 0; i < visible.length; i++) {
        indexById[visible[i].id] = i;
      }
    } else {
      for (var i = 0; i < groupedRows.length; i++) {
        final row = groupedRows[i];
        if (row is GroupedArticle) indexById[row.item.id] = i;
      }
    }

    _rowIndices = indexById;
    _rowCount = bodyRowCount;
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
                return ScrollPastProbe(
                  itemId: feedId,
                  reporter: _headers,
                  child: _buildGroupHeader(state, feedId, itemCount, theme, isCompact),
                );
              case GroupedArticle(:final item):
                return _buildItemRow(
                  context,
                  state,
                  item,
                  isCompact,
                  highlights,
                );
            }
          }

          return _buildItemRow(
            context,
            state,
            visible[index],
            isCompact,
            highlights,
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
    bool isCompact,
    HighlightRules? highlights,
  ) {
    final provider = articleListControllerProvider(widget.timelineId);
    return KeyedSubtree(
      key: ValueKey<int>(item.id),
      child: ScrollPastProbe(
        itemId: item.id,
        reporter: _scrollPast,
        child: Consumer(builder: (context, ref, _) {
          final update = ref.watch(provider.select((s) => s.asData?.value.updates[item.id]));
          final current = update ?? item;
          return _itemContent(context, state, current, isCompact,
              highlights?.highlights(current) ?? false,
              highlights == null ? null : _visibility.foldableGroupSizes[item.id]);
        }),
      ),
    );
  }

  Widget _itemContent(BuildContext context, ArticleListState state,
      FeedItem item, bool isCompact, bool highlighted, int? foldableGroupSize) {
    final l10n = AppLocalizations.of(context)!;
    final audio = resolveMediaKind(item) == MediaKind.audio;
    void openDetails() => context.push('/timeline/${widget.timelineId}/article/${item.id}');
    void openItem() {
      if (audio) return openDetails();
      launchMedia(context, ref, item, timelineId: widget.timelineId,
          feedTitle: state.feedTitles[item.feedId], openArticle: openDetails);
    }

    void onLongPressAt(Offset position) => _showItemActions(context, position, item);
    final row = TweenAnimationBuilder<double>(
      tween: Tween(end: item.isRead ? 0.6 : 1.0),
      duration: _readFade,
      curve: Curves.easeOut,
      builder: (_, alpha, __) => isCompact
        ? ArticleListItemCompact(
            readAlpha: alpha,
            item: item,
            feedTitle: state.feedTitles[item.feedId],
            highlighted: highlighted,
            onTap: openItem,
            onLongPressAt: onLongPressAt,
          )
        : ArticleListItem(
            item: item,
            feedTitle: state.feedTitles[item.feedId],
            feedIconUrl: state.feedIcons[item.feedId],
            highlighted: highlighted,
            onTap: openItem,
            onLongPressAt: onLongPressAt,
            readAlpha: alpha,
            animate: false,
          ),
    );

    // A stable key per item is what makes `findChildIndexCallback` work: rows
    // keep their Element/State when the window shifts instead of being rebuilt.
    final copies = _sources.copies[item.id];
    Widget content = Focus(
      onKeyEvent: (node, event) {
        if (event.logicalKey != LogicalKeyboardKey.enter ||
            HardwareKeyboard.instance.logicalKeysPressed.length != 1) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) openItem();
        return KeyEventResult.handled;
      },
      child: Builder(builder: (context) => ColoredBox(
        color: Focus.of(context).hasFocus
            ? ReederTheme.of(context).accentColor.withValues(alpha: .12)
            : CupertinoColors.transparent,
        child: row,
      )),
    );
    if (audio) {
      content = Column(children: [content, EpisodeActions(item: item, timelineId: widget.timelineId, feedTitle: state.feedTitles[item.feedId])]);
    } else if (copies != null) {
      final text = AppLocalizations.of(context)!;
      final label = text.sourceCount(copies.length);
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [content,
        ReederButton.text(label: label, onPressed: () async {
          final chosen = await ReederDialog.show<int>(context: context, builder: (dialog) => ReederDialog(
            title: label, content: SizedBox(height: MediaQuery.sizeOf(dialog).height * .45, width: double.maxFinite,
              child: ListView.builder(itemCount: copies.length, itemBuilder: (_, index) {
                final copy = copies[index];
                return ReederListTile(title: state.feedTitles[copy.feedId] ?? copy.url, subtitle: copy.title, onTap: () => Navigator.pop(dialog, copy.id));
              })), actions: [ReederDialogAction(label: text.cancel)]));
          if (context.mounted && chosen != null) context.push('/timeline/${widget.timelineId}/article/$chosen');
        }),
      ]);
    }
    if (foldableGroupSize != null) {
      final strings = ArticleListStrings.of(context);
      final collapsed = state.foldedGroups.contains(item.id);
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        content,
        ReederButton.text(
          label: collapsed
              ? strings.unfoldDuplicates(foldableGroupSize)
              : strings.foldDuplicates(foldableGroupSize),
          onPressed: () => _listController.toggleDuplicateGroup(item.id),
        ),
      ]);
    }
    final swipeSettings = ref.watch(settingsProvider).valueOrNull;
    final leftAction = ArticleSwipeActionCodec.fromValue(
        swipeSettings?.swipeLeftAction ?? 'toggle_read');
    final rightAction = ArticleSwipeActionCodec.fromValue(
        swipeSettings?.swipeRightAction ?? 'toggle_star');
    final leftLongAction = ArticleSwipeActionCodec.fromValue(
        swipeSettings?.swipeLeftLongAction ?? 'none');
    final rightLongAction = ArticleSwipeActionCodec.fromValue(
        swipeSettings?.swipeRightLongAction ?? 'none');
    String swipeLabel(ArticleSwipeAction action) => switch (action) {
          ArticleSwipeAction.none => l10n.swipeActionNone,
          ArticleSwipeAction.toggleRead => l10n.swipeActionRead,
          ArticleSwipeAction.toggleStar => l10n.swipeActionStar,
          ArticleSwipeAction.later => l10n.swipeActionLater,
          ArticleSwipeAction.nextArticle => l10n.nextArticle,
        };
    content = ArticleSwipeItem(
      key: ValueKey('article-swipe-${item.id}'),
      leftAction: leftAction,
      rightAction: rightAction,
      leftLongAction: leftLongAction,
      rightLongAction: rightLongAction,
      leftLabel: swipeLabel(leftAction),
      rightLabel: swipeLabel(rightAction),
      leftLongLabel: swipeLabel(leftLongAction),
      rightLongLabel: swipeLabel(rightLongAction),
      onAction: (action) => _performSwipeAction(item, action),
      child: content,
    );
    return content;
  }

  Future<void> _performSwipeAction(
      FeedItem item, ArticleSwipeAction action) async {
    switch (action) {
      case ArticleSwipeAction.toggleRead:
        if (!await _toggleReadState(item.id, item.isRead)) return;
        break;
      case ArticleSwipeAction.toggleStar:
        await _toggleStarred(item.id, item.isStarred);
        break;
      case ArticleSwipeAction.later:
        await _toggleLater(item.id);
        break;
      case ArticleSwipeAction.nextArticle:
        await _openNextArticle(item);
        return;
      case ArticleSwipeAction.none:
        return;
    }
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    ReederToast.show(
      context,
      l10n.swipeActionDone,
      actionLabel: l10n.undo,
      onAction: () {
        switch (action) {
          case ArticleSwipeAction.toggleRead:
            _toggleReadState(item.id, !item.isRead);
          case ArticleSwipeAction.toggleStar:
            _toggleStarred(item.id, !item.isStarred);
          case ArticleSwipeAction.later:
            _toggleLater(item.id);
          case ArticleSwipeAction.nextArticle:
          case ArticleSwipeAction.none:
            break;
        }
      },
    );
  }

  /// Opens the next visible article in this timeline, matching list filters.
  Future<void> _openNextArticle(FeedItem item, {bool? newer}) async {
    if (_openingArticle) return;
    _openingArticle = true;
    final oldest = ref.read(sortOrderProvider) == SortOrder.oldest;
    final previous = newer != null && newer != oldest;
    try {
      final nextId = await adjacentArticleId(ref, widget.timelineId, item.id,
          newer: newer ?? oldest);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (nextId != null) {
        context.push('/timeline/${widget.timelineId}/article/$nextId');
      } else {
        showArticleNavigationMessage(context, previous: previous);
      }
    } catch (_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        showArticleNavigationMessage(context, previous: previous, failed: true);
      }
    } finally {
      _openingArticle = false;
    }
  }

  /// Opens the long-press action menu for [item] at [position].
  Future<void> _showItemActions(
    BuildContext context,
    Offset position,
    FeedItem item,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final strings = ArticleListStrings.of(context);
    final accountId = _listController.accountId;
    final provider = articleHighlightsProvider(accountId);
    final highlights = ref.read(provider).valueOrNull;
    final author = item.author?.trim() ?? '';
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
          id: 'mute',
          label: MuteText.of(context).mute,
          icon: const Text('🔇', style: TextStyle(fontSize: 16)),
        ),
        if (highlights != null)
          ReederPopupMenuItem(
            id: 'highlight_feed',
            label: highlights.highlightsFeed(item.feedId)
                ? strings.unhighlightFeed
                : strings.highlightFeed,
            icon: const Icon(CupertinoIcons.tag),
          ),
        if (highlights != null && author.isNotEmpty)
          ReederPopupMenuItem(
            id: 'highlight_author',
            label: highlights.highlightsAuthor(author)
                ? strings.unhighlightAuthor
                : strings.highlightAuthor,
            icon: const Icon(CupertinoIcons.person),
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
      case 'mute':
        if (!context.mounted) return;
        final changed = await showArticleMuteMenu(
          context,
          position,
          accountId: ref
              .read(articleListControllerProvider(widget.timelineId).notifier)
              .accountId,
          item: item,
        );
        if (!changed || !mounted) break;
        ref
            .read(articleListControllerProvider(widget.timelineId).notifier)
            .reload();
        ref.read(sourceListControllerProvider.notifier).scheduleReload();
        break;
      case 'toggle_read':
        await _toggleReadState(item.id, item.isRead);
        break;
      case 'highlight_feed':
      case 'highlight_author':
        if (highlights == null || accountId != _listController.accountId) return;
        try {
          if (selected == 'highlight_feed') {
            await ArticleHighlightStore.setFeed(accountId, item.feedId,
                highlighted: !highlights.highlightsFeed(item.feedId));
          } else {
            await ArticleHighlightStore.setAuthor(accountId, author,
                highlighted: !highlights.highlightsAuthor(author));
          }
          if (mounted) ref.invalidate(provider);
        } catch (_) {
          if (context.mounted) {
            ReederToast.show(context, strings.highlightFailed, isError: true);
          }
        }
        break;
    }
  }

  Future<void> _toggleLater(int itemId) => _toggleTag(itemId, bookmark: false);

  Future<void> _toggleTag(int itemId, {required bool bookmark}) async {
    final tagRepo = ref.read(tagRepositoryProvider);
    final tag = await (bookmark
        ? tagRepo.getBookmarksTag()
        : tagRepo.getLaterTag());
    if (tag == null) return;
    await tagRepo.toggleTag(tag.id, itemId);
    if (mounted) {
      ref.read(articleListControllerProvider(widget.timelineId).notifier).reload();
      // Keep the source list badge in sync.
      ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  /// Toggles the read/unread state of an article (with remote sync).
  Future<bool> _toggleReadState(int itemId, bool isCurrentlyRead) async {
    final syncBridge = ref.read(syncBridgeProvider);
    if (isCurrentlyRead) {
      await syncBridge.markAsUnreadWithSync([itemId]);
    } else {
      final text = AppLocalizations.of(context)!;
      try {
        await ReederToast.whileSlow(
            context, text.markingAsRead, syncBridge.markAsReadWithSync([itemId]));
      } catch (_) {
        if (mounted) ReederToast.show(context, text.markReadFailed, isError: true);
        return false;
      }
    }
    // Reload list to reflect changes
    if (mounted) {
      ref.read(articleListControllerProvider(widget.timelineId).notifier).reload();
      // Badge refresh only — coalesced so rapid toggles don't reload the whole
      // source list each time.
      ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
    return true;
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
    final smart = SmartList.from(timelineId);
    if (smart != null) return smart.label(l10n);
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
