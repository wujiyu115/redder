import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/database/app_database.dart';
import '../../data/models/app_settings_helpers.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/tag_repository.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../../data/models/feed_item.dart';
import '../../data/services/article_prefetch.dart';
import '../../data/services/image_cache_manager.dart';
import '../../data/services/reader_view_service.dart';
import '../../data/services/storage_cleanup.dart';
import '../../data/services/sync/sync_bridge.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import 'narration_queue.dart';
import '../article_list/article_list_controller.dart';
import '../source_list/source_list_controller.dart';

/// Provider family for article detail controllers, keyed by
/// `(articleId, timelineId)` — the timeline id lets [loadNextArticle] look
/// up the already-loaded article list for the same timeline instead of
/// querying the repo blind.
final articleDetailControllerProvider = StateNotifierProvider.autoDispose
    .family<ArticleDetailController, AsyncValue<ArticleDetailState>,
        (int, String)>(
  (ref, key) => ArticleDetailController(ref, key.$1, key.$2),
);

enum OfflineStatus { available, missingImages, imagesDisabled }

/// Controller for the article detail page.
///
/// Manages article data, read state, tag state, reader view,
/// and navigation to next/previous articles.
class ArticleDetailController
    extends StateNotifier<AsyncValue<ArticleDetailState>> {
  final Ref _ref;
  final int articleId;
  final String timelineId;

  late final ArticleRepository _articleRepo;
  late final FeedRepository _feedRepo;
  late final TagRepository _tagRepo;
  late final ReaderViewService _readerViewService;
  late final SyncBridge _syncBridge;

  /// Completed once the first load finished (successfully or not).
  ///
  /// `markAsRead()` fires from a post-frame callback that races the initial
  /// load: without this, the refresh saw `state == loading`, did nothing, and
  /// the page kept rendering the pre-read article (action bar still offering
  /// "mark as unread" on a just-read article).
  final Completer<void> _loaded = Completer<void>();

  ArticleDetailController(this._ref, this.articleId, this.timelineId)
      : super(const AsyncValue.loading()) {
    _articleRepo = _ref.read(articleRepositoryProvider);
    _feedRepo = _ref.read(feedRepositoryProvider);
    _tagRepo = _ref.read(tagRepositoryProvider);
    _readerViewService = ReaderViewService();
    _syncBridge = _ref.read(syncBridgeProvider);
    _loadArticle();
  }

  /// Loads the article and its associated data.
  Future<void> _loadArticle() async {
    try {
      final article = await _articleRepo.getArticleById(articleId);
      if (!mounted) return;
      if (article == null) {
        state = AsyncValue.error(
          Exception('Article not found'),
          StackTrace.current,
        );
        return;
      }

      // Get reading settings
      final settings = _ref.read(settingsProvider).valueOrNull;
      final fontSize = settings?.fontSize ?? 16.0;
      final lineHeight = settings?.lineHeight ?? 1.5;
      final bionicReading = settings?.bionicReading ?? false;

      // Feed info, tag states, the cached copy and the active account are
      // independent reads; awaiting them one by one added a drift round trip
      // each before the page could render.
      final (feed, tagInfo, cached, activeAccount) = await (
        _feedRepo.getFeedById(article.feedId),
        _loadTagStates(articleId, isStarred: article.isStarred),
        cachedArticle(article),
        _ref.read(accountSwitchProvider.notifier).resolve(),
      ).wait;
      if (!mounted) return;

      var saved = cached;
      if (saved != null && activeAccount != article.accountId) {
        saved = null;
      }
      var isAutoReader = (feed?.autoReaderView ?? false) ||
          (saved != null && timelineId == 'smart_offline');
      if (saved != null && !isAutoReader) {
        try {
          isAutoReader = (await Connectivity().checkConnectivity())
              .contains(ConnectivityResult.none);
        } catch (_) {
          // The Reader button still opens the cached copy on unsupported platforms.
        }
      }
      if (!mounted) return;

      state = AsyncValue.data(ArticleDetailState(
        article: article,
        feedTitle: feed?.title,
        feedIconUrl: feed?.iconUrl,
        feedSiteUrl: feed?.siteUrl,
        tagStates: tagInfo.states,
        laterTagId: tagInfo.laterTagId,
        bookmarksTagId: tagInfo.bookmarksTagId,
        isReaderView: isAutoReader,
        readerContent: saved,
        fontSize: fontSize,
        lineHeight: lineHeight,
        bionicReading: bionicReading,
      ));

      if (saved != null && _active(article)) {
        OfflineStatus status;
        try {
          status = await _offlineImages(article, saved, download: false);
        } catch (_) {
          // A cache inspection failure must not hide the saved article.
          status = OfflineStatus.missingImages;
        }
        if (_active(article) &&
            state.valueOrNull?.offlineStatus == null &&
            state.valueOrNull?.readerContent == saved) {
          state = AsyncValue.data(
              state.requireValue.copyWith(offlineStatus: status));
        }
      }

      // If auto reader view, load reader content
      if (isAutoReader && saved == null) {
        await _loadReaderContent();
      }
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    } finally {
      if (!_loaded.isCompleted) _loaded.complete();
    }
  }

  /// Loads tag states for the article plus the built-in tag IDs they belong to.
  Future<_TagInfo> _loadTagStates(int itemId, {bool isStarred = false}) async {
    // The built-in lookups and the item's tagged ids are independent; one
    // batched round trip replaces the five serial queries this used to run.
    final (laterTag, bookmarksTag, favoritesTag, taggedIds) = await (
      _tagRepo.getLaterTag(),
      _tagRepo.getBookmarksTag(),
      _tagRepo.getFavoritesTag(),
      _tagRepo.getTagIdsForItem(itemId),
    ).wait;

    final states = <int, bool>{};
    if (laterTag != null) {
      states[laterTag.id] = taggedIds.contains(laterTag.id);
    }
    if (bookmarksTag != null) {
      states[bookmarksTag.id] = taggedIds.contains(bookmarksTag.id);
    }
    if (favoritesTag != null) {
      // Favorites is the starring flag, not a `taggedItems` row.
      states[favoritesTag.id] = isStarred;
    }

    return _TagInfo(
      states: states,
      laterTagId: laterTag?.id,
      bookmarksTagId: bookmarksTag?.id,
    );
  }

  /// Marks the article as read (with remote sync).
  Future<void> markAsRead() async {
    await _syncBridge.markAsReadWithSync([articleId]);
    await _loaded.future;
    // Refresh the in-memory article too: without it the action bar kept showing
    // the pre-open state ("标为未读" highlighted on a just-read article).
    await _refreshArticle();
    // Coalesced: the source list is not visible while reading, and reloading it
    // here would compete with the article's own load / HTML parse / image
    // decode. `scheduleReload` folds a burst of opens into one refresh.
    if (mounted) {
      _ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  /// Re-reads the article row and folds it back into state.
  Future<void> _refreshArticle() async {
    if (!mounted) return;
    final updatedArticle = await _articleRepo.getArticleById(articleId);
    if (!mounted) return;
    final currentState = state.valueOrNull;
    if (currentState == null || updatedArticle == null) return;
    state = AsyncValue.data(currentState.copyWith(article: updatedArticle));
  }

  /// Marks the article as unread (with remote sync).
  Future<void> markAsUnread() async {
    await _syncBridge.markAsUnreadWithSync([articleId]);
    await _refreshArticle();
    if (mounted) {
      _ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  /// Toggles the starred state (with remote sync).
  Future<void> toggleStarred() async {
    final currentState = state.valueOrNull;
    if (currentState != null) {
      if (currentState.article.isStarred) {
        await _syncBridge.markAsUnstarredWithSync([articleId]);
      } else {
        await _syncBridge.markAsStarredWithSync([articleId]);
      }
      await _refreshArticle();
      // The Favorites built-in tag is a view over `isStarred`, so its badge and
      // timeline both move when the heart is tapped.
      if (mounted) {
        _ref.read(sourceListControllerProvider.notifier).scheduleReload();
      }
    }
  }

  /// Toggles a tag on the article.
  Future<void> toggleTag(int tagId) async {
    final isNowTagged = await _tagRepo.toggleTag(tagId, articleId);
    if (!mounted) return;
    final currentState = state.valueOrNull;
    if (currentState != null) {
      final updatedStates = Map<int, bool>.from(currentState.tagStates);
      updatedStates[tagId] = isNowTagged;
      state = AsyncValue.data(currentState.copyWith(
        tagStates: updatedStates,
      ));
    }
    // Tag badges on the source list are computed from the tagged-items table,
    // so they only move once the list reloads.
    _ref.read(sourceListControllerProvider.notifier).scheduleReload();
  }

  /// Toggles reader view mode.
  Future<void> toggleReaderView() async {
    final currentState = state.valueOrNull;
    if (currentState == null) return;

    final newIsReaderView = !currentState.isReaderView;

    state = AsyncValue.data(currentState.copyWith(
      isReaderView: newIsReaderView,
    ));

    if (newIsReaderView && currentState.readerContent == null) {
      await _loadReaderContent();
    }
  }

  /// Loads reader view content by extracting the main article text.
  Future<void> _loadReaderContent() async {
    final currentState = state.valueOrNull;
    if (currentState == null || currentState.isReaderLoading) return;
    state = AsyncValue.data(currentState.copyWith(isReaderLoading: true));

    String? readerContent;
    try {
      readerContent = await _readerViewService.extractContent(
        currentState.article.url,
        articleTitle: currentState.article.title,
        fallbackContent: currentState.displayContent,
      );
    } catch (_) {
      // The article stays in its feed view when neither source yields content.
    }

    if (!mounted) return;
    final latestState = state.valueOrNull;
    if (latestState == null) return;
    state = AsyncValue.data(latestState.copyWith(
      isReaderView: latestState.isReaderView && readerContent != null,
      isReaderLoading: false,
      readerContent: readerContent,
    ));
  }

  bool _active(FeedItem item) =>
      mounted &&
      !_ref.read(resettingDataProvider) &&
      _ref.read(accountSwitchProvider) == item.accountId;

  Future<OfflineStatus>? _savingOffline;

  Future<OfflineStatus> saveOffline() => _savingOffline ??=
      _saveOffline().whenComplete(() => _savingOffline = null);

  Future<OfflineStatus> _saveOffline() async {
    final current = state.requireValue;
    final article = current.article;
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (account != article.accountId || !_active(article)) {
      throw StateError('Inactive account');
    }
    var body = await cachedArticle(article);
    if (body == null && _active(article)) {
      final raw = current.readerContent ??
          await _readerViewService.extractContent(
            article.url,
            articleTitle: article.title,
            fallbackContent: current.displayContent,
          );
      if (_active(article)) body = await cacheArticleBody(article, raw);
    }
    if (body == null || !_active(article)) {
      throw StateError('Article unavailable');
    }
    _ref.invalidate(articleListControllerProvider(SmartList.offline.timeline));
    final status = await _offlineImages(article, body, download: true);
    if (!_active(article) ||
        await cachedArticle(article) != body ||
        !_active(article)) {
      throw StateError('Offline copy unavailable');
    }
    state = AsyncValue.data(state.requireValue.copyWith(
      readerContent: body,
      offlineStatus: status,
    ));
    return status;
  }

  Future<OfflineStatus> _offlineImages(FeedItem item, String body,
      {required bool download}) async {
    final urls = articleImageUrls(item, body);
    if (urls.isEmpty) return OfflineStatus.available;
    final settings = _ref.read(settingsProvider).valueOrNull ??
        await _ref.read(settingsRepositoryProvider).getSettings();
    if (!settings.cacheImages || !_active(item)) {
      return OfflineStatus.imagesDisabled;
    }
    final cache = _ref.read(reederImageCacheManagerProvider);
    if (download) {
      try {
        for (final url in urls) {
          if (!_active(item) || !_ref.read(cacheImagesProvider)) break;
          try {
            if (await cache.getFileFromCache(url) != null) continue;
            if (!_active(item) || !_ref.read(cacheImagesProvider)) break;
            await cache.downloadFile(url);
          } catch (_) {
            // One failed image must not block the rest of the article.
          }
        }
      } finally {
        final latest = mounted ? _ref.read(settingsProvider).valueOrNull : null;
        await cache
            .enforceSizeCap((latest ?? settings).maxCacheSizeMB * 1024 * 1024);
      }
    }
    // A successful download may itself have evicted an earlier image.
    for (final url in urls) {
      if (!_active(item) || !_ref.read(cacheImagesProvider)) {
        return OfflineStatus.imagesDisabled;
      }
      try {
        if (await cache.getFileFromCache(url) == null) {
          return OfflineStatus.missingImages;
        }
      } catch (_) {
        return OfflineStatus.missingImages;
      }
    }
    return OfflineStatus.available;
  }

  Future<void> addToNarrationQueue() async {
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    await NarrationQueue.add(account, articleId);
  }

  /// Shares the article URL.
  Future<void> share() async {
    final currentState = state.valueOrNull;
    if (currentState == null) return;

    await Share.share(
      currentState.article.url,
      subject: currentState.article.title,
    );
  }

  /// Loads the next article in the timeline.
  ///
  /// Uses the same sort direction and visibility as the list.
  ///
  /// Delegates to [ArticleRepository.getNextArticleId] which scopes the
  /// query to [timelineId] (feed_/folder_/tag_/content-type/all) so the
  /// next article comes from the same timeline the user is browsing,
  /// not the whole account.
  Future<int?> loadNextArticle() async {
    final tagId = timelineId.startsWith('tag_')
        ? int.tryParse(timelineId.substring(4))
        : null;
    final tag = tagId == null ? null : await _tagRepo.getTagById(tagId);
    if (!mounted) return null;
    final accountId = tag?.isBuiltIn == true
        ? null
        : await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted) return null;
    DateTime? recentAsOf;
    if (timelineId == 'recent') {
      final list = articleListControllerProvider(timelineId);
      recentAsOf = _ref.exists(list)
          ? _ref.read(list.notifier).recentAsOf
          : _ref.read(timelineClockProvider)();
    }
    return _articleRepo.getNextArticleId(
      articleId,
      recentAsOf: recentAsOf,
      readingLength: _ref.read(readingLengthProvider(timelineId)),
      oldestFirst: _ref.read(sortOrderProvider) == SortOrder.oldest,
      unreadOnly: _ref.read(hideReadArticlesProvider),
      since: _ref.read(timelineSinceProvider),
      timelineId: timelineId,
      accountId: accountId,
    );
  }

  /// Reloads the article data.
  Future<void> reload() => _loadArticle();
}

/// Tag flags for one article plus the IDs they were keyed by.
class _TagInfo {
  const _TagInfo({
    required this.states,
    required this.laterTagId,
    required this.bookmarksTagId,
  });

  final Map<int, bool> states;
  final int? laterTagId;
  final int? bookmarksTagId;
}

/// State for the article detail page.
class ArticleDetailState {
  final FeedItem article;
  final String? feedTitle;
  final String? feedIconUrl;
  final String? feedSiteUrl;
  final Map<int, bool> tagStates;

  /// Built-in tag IDs, passed explicitly so the action bar never has to infer
  /// them from [tagStates] key order (a missing tag used to shift every slot).
  final int? laterTagId;
  final int? bookmarksTagId;
  final bool isReaderView;
  final bool isReaderLoading;
  final String? readerContent;
  final OfflineStatus? offlineStatus;
  final double fontSize;
  final double lineHeight;
  final bool bionicReading;

  const ArticleDetailState({
    required this.article,
    this.feedTitle,
    this.feedIconUrl,
    this.feedSiteUrl,
    this.tagStates = const {},
    this.laterTagId,
    this.bookmarksTagId,
    this.isReaderView = false,
    this.isReaderLoading = false,
    this.readerContent,
    this.offlineStatus,
    this.fontSize = 16.0,
    this.lineHeight = 1.5,
    this.bionicReading = false,
  });

  /// The HTML body to render, falling back to [FeedItem.summary] when
  /// [FeedItem.content] is empty. GReader-family servers (Miniflux, FreshRSS,
  /// etc.) return the full article HTML in the `summary` field rather than
  /// `content`, so the fallback is required to show anything.
  String get displayContent {
    final c = article.content;
    if (c != null && c.trim().isNotEmpty) return c;
    return article.summary ?? '';
  }

  ArticleDetailState copyWith({
    FeedItem? article,
    String? feedTitle,
    String? feedIconUrl,
    String? feedSiteUrl,
    Map<int, bool>? tagStates,
    int? laterTagId,
    int? bookmarksTagId,
    bool? isReaderView,
    bool? isReaderLoading,
    String? readerContent,
    OfflineStatus? offlineStatus,
    double? fontSize,
    double? lineHeight,
    bool? bionicReading,
  }) {
    return ArticleDetailState(
      article: article ?? this.article,
      feedTitle: feedTitle ?? this.feedTitle,
      feedIconUrl: feedIconUrl ?? this.feedIconUrl,
      feedSiteUrl: feedSiteUrl ?? this.feedSiteUrl,
      tagStates: tagStates ?? this.tagStates,
      laterTagId: laterTagId ?? this.laterTagId,
      bookmarksTagId: bookmarksTagId ?? this.bookmarksTagId,
      isReaderView: isReaderView ?? this.isReaderView,
      isReaderLoading: isReaderLoading ?? this.isReaderLoading,
      readerContent: readerContent ?? this.readerContent,
      offlineStatus: offlineStatus ?? this.offlineStatus,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      bionicReading: bionicReading ?? this.bionicReading,
    );
  }
}
