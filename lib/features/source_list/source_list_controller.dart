import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../filter/filter_action_providers.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/opml_parser.dart';
import '../../data/datasources/remote/rss_remote_ds.dart';
import '../../data/models/feed.dart';
import '../../data/models/feed_item.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../podcast_player/auto_downloads.dart';
import '../../data/services/article_mutes.dart';
import '../../data/services/article_prefetch.dart';
import '../../data/services/feed_refresh_service.dart';
import '../../data/services/storage_cleanup.dart';
import '../../data/services/sync/sync_bridge.dart';
import '../../data/services/sync/sync_models.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';

/// Provider for the source list controller.
final sourceListControllerProvider =
    StateNotifierProvider<SourceListController, AsyncValue<SourceListState>>(
  (ref) {
    ref.watch(timelineSinceProvider);
    ref.watch(
        settingsProvider.select((s) => s.valueOrNull?.hideReadFeeds ?? false));
    return SourceListController(ref);
  },
);

// Only the rolling badge needs a timer. Do not reload the subscription tree.
final recentUnreadCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final sources = ref.watch(sourceListControllerProvider.select((state) {
    final data = state.asData?.value;
    return data == null ? null : (accountId: data.accountId, feeds: data.feeds);
  }));
  if (sources == null) return 0;
  final timer = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  ref.onCancel(timer.cancel);
  ref.onResume(ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  final repo = ref.watch(articleRepositoryProvider);
  final asOf = ref.read(timelineClockProvider)();
  final since = ref.watch(timelineSinceProvider);
  final mutes = await ArticleMuteStore.rules(sources.accountId);
  return repo.recentUnreadCount(
    asOf,
    accountId: sources.accountId,
    since: since,
    // This count uses integer constants, so the SQL bind limit does not apply.
    excludeFeedIds: mutes.feedIds.toList(growable: false),
  );
});

/// Provider for the feed repository.
final feedRepositoryProvider = Provider<FeedRepository>((ref) {
  return FeedRepository();
});

/// Provider for the article repository.
final articleRepositoryProvider = Provider<ArticleRepository>((ref) {
  return ArticleRepository();
});

/// Provider for the tag repository.
final tagRepositoryProvider = Provider<TagRepository>((ref) {
  return TagRepository();
});

/// Provider for the feed refresh service.
final feedRefreshServiceProvider = Provider<FeedRefreshService>((ref) {
  return FeedRefreshService();
});

final opmlFeedSourceProvider = Provider((_) => RssRemoteDataSource());

// Normal sync invalidates the source list, but only an account change or reset
// should invalidate a file picker, preview or in-flight import.
final localOpmlImportProvider = Provider((ref) {
  final service = LocalOpmlImport._(ref, ref.watch(accountSwitchProvider));
  service._active = !ref.watch(resettingDataProvider);
  ref.onDispose(() => service._active = false);
  return service;
});

class LocalOpmlPreview {
  LocalOpmlPreview._(this.owner, this.feeds, this.selectableUrls, this.skipped);

  final LocalOpmlImport owner;
  final List<FlatOpmlFeed> feeds;
  final Set<String> selectableUrls;
  final int skipped;
}

class LocalOpmlImport {
  LocalOpmlImport._(this._ref, this.accountId);

  final Ref _ref;
  final int? accountId;
  bool _active = false;
  AppDatabase get _db => AppDatabase.instance;

  String? _opmlUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return null;
    }
    return uri.removeFragment().toString();
  }

  Future<LocalOpmlPreview> previewOpml(String content) async {
    if (!_active) throw StateError('Account changed');
    final entries = OpmlParser.flatten(OpmlParser.parse(content));
    final feeds = <FlatOpmlFeed>[];
    final urls = <String>{};
    for (final entry in entries) {
      final url = _opmlUrl(entry.feedUrl);
      if (url == null || !urls.add(url)) continue;
      final folder = entry.folderName?.trim();
      feeds.add(FlatOpmlFeed(
        title: entry.title.trim().isEmpty ? url : entry.title.trim(),
        feedUrl: url,
        folderName: folder == '' ? null : folder,
      ));
    }
    if (feeds.isEmpty) throw const FormatException('No OPML feeds');
    await _excludeSubscriptions(urls);
    if (!_active) throw StateError('Account changed');
    return LocalOpmlPreview._(this, List.unmodifiable(feeds),
        Set.unmodifiable(urls), entries.length - feeds.length);
  }

  Future<void> _excludeSubscriptions(Set<String> urls) async {
    final table = _db.feeds;
    final rows = await (_db.selectOnly(table)
          ..addColumns([table.feedUrl])
          ..where(table.accountId.equalsNullable(accountId)))
        .get();
    for (final row in rows) {
      urls.remove(_opmlUrl(row.read(table.feedUrl)!));
    }
  }

  Future<int> importOpml(LocalOpmlPreview preview, Set<String> selected) async {
    if (preview.owner != this || !_active) return 0;
    final urls = preview.selectableUrls.intersection(selected);
    if (urls.isEmpty) return 0;
    await _excludeSubscriptions(urls);
    if (!_active || urls.isEmpty) return 0;
    final entries = preview.feeds.where((f) => urls.contains(f.feedUrl));
    final account = accountId;
    final imported = account == null
        ? await _importLocal(entries)
        : await _ref.read(syncBridgeProvider).importOpmlWithSync(
              entries,
              accountId: account,
              isCurrent: () => _active,
            );
    if (_active && imported > 0) _ref.invalidate(sourceListControllerProvider);
    return imported;
  }

  Future<int> _importLocal(Iterable<FlatOpmlFeed> entries) async {
    final source = _ref.read(opmlFeedSourceProvider);
    final repo = _ref.read(feedRepositoryProvider);
    final accounts = _ref.read(syncRepositoryProvider);
    var imported = 0;
    for (final entry in entries) {
      if (!_active) break;
      try {
        final parsed = await source.fetchFeed(entry.feedUrl);
        if (!_active) break;
        if (parsed.feed.feedUrl != entry.feedUrl) continue;
        // Fetch outside the transaction. A failed feed must not leave a folder.
        await _db.transaction(() async {
          if (await accounts.getActiveAccount() != null || !_active) {
            throw StateError('Account changed');
          }
          final feed = await repo.addFeed(entry.feedUrl, parsed: parsed);
          final name = entry.folderName;
          if (name != null) {
            final folder = await (_db.select(_db.folders)
                  ..where((f) => f.name.equals(name) & f.accountId.isNull())
                  ..limit(1))
                .getSingleOrNull();
            final now = DateTime.now();
            final id = folder?.id ??
                await _db.into(_db.folders).insert(FoldersCompanion.insert(
                    name: name, createdAt: now, updatedAt: now));
            await repo.moveFeedToFolder(feed.id, id);
          }
          if (!_active) throw StateError('Account changed');
        });
        imported++;
      } catch (_) {
        // Continue with the remaining selections and report the partial count.
      }
    }
    return imported;
  }
}

/// Controller for the source list page.
///
/// Manages the state of feeds, folders, tags, and their counts.
/// Handles feed refresh, subscription management, folder operations,
/// OPML import/export, and auto-grouping.
/// All operations go through [SyncBridge] for local+remote dual sync.
class SourceListController extends StateNotifier<AsyncValue<SourceListState>> {
  static const _log = AppLogger('SourceList');

  final Ref _ref;
  late final FeedRepository _feedRepo;
  late final ArticleRepository _articleRepo;
  late final TagRepository _tagRepo;
  late final FeedRefreshService _refreshService;
  late final SyncBridge _syncBridge;

  /// Pending coalesced reload started by [scheduleReload].
  Timer? _reloadDebounce;

  SourceListController(this._ref) : super(const AsyncValue.loading()) {
    _feedRepo = _ref.read(feedRepositoryProvider);
    _articleRepo = _ref.read(articleRepositoryProvider);
    _tagRepo = _ref.read(tagRepositoryProvider);
    _refreshService = _ref.read(feedRefreshServiceProvider);
    _syncBridge = _ref.read(syncBridgeProvider);
    _init();
  }

  AppDatabase get _db => AppDatabase.instance;

  /// Whether to hide fully-read feeds/folders from the list (persisted setting).
  bool get _hideRead =>
      _ref.read(settingsProvider).valueOrNull?.hideReadFeeds ?? false;

  /// Gets the current active account ID.
  /// Active account resolved from the database when this controller was built.
  ///
  /// `accountSwitchProvider` is async-initialized and therefore null for a
  /// moment during startup; reading it here made the source list load *every*
  /// account's feeds and folders (seen on device with two accounts: two folders
  /// with the same name). The switch path invalidates this provider, so the
  /// controller is rebuilt with the new account.
  int? _accountId;

  int? get _activeAccountId => _accountId ?? _ref.read(accountSwitchProvider);

  /// Toggles the persisted "unread only" filter and reloads.
  Future<void> toggleHideRead() async {
    await _ref.read(settingsProvider.notifier).toggleHideReadFeeds();
  }

  Future<void> _init() async {
    try {
      // Resolve the active account directly from the repository before any
      // account-scoped work. We deliberately avoid awaiting
      // `activeAccountIdProvider.future`: that FutureProvider watches
      // syncAccountsProvider, which flips loading→data during startup and
      // invalidates it. With no persistent listener, awaiting its `.future`
      // can hang forever, leaving the source list stuck on its loading state.
      final activeAccount =
          await _ref.read(syncRepositoryProvider).getActiveAccount();
      _accountId = activeAccount?.id;
      // Built-in tags (Later/Bookmarks/Favorites) are app-global, not per
      // account — initialize without an accountId scope.
      await _tagRepo.initializeBuiltInTags();
      if (!mounted) return;
      await _loadData();
    } catch (e, st) {
      if (!mounted) return;
      state = AsyncValue.error(e, st);
    }
  }

  /// Loads all data for the source list, filtered by the active account.
  Future<void> _loadData() async {
    try {
      final accountId = _activeAccountId;
      final since = _ref.read(timelineSinceProvider);
      final rawFeeds = await _scopedFeeds(accountId);
      // Built-in tags (Later/Bookmarks/Favorites) are app-global, not per
      // account — Reader sync uses server tags for folders, not these.
      // Fetch them unscoped so the entry stays visible under any account;
      // custom tags stay scoped to the active account.
      // ponytail: multi-account users may see built-in tag rows from other
      // accounts — merge is fine until per-account built-in tags are a real need.
      final builtInTags = await _tagRepo.getBuiltInTags();
      final customTags = (await _tagRepo.getCustomTags(accountId: accountId))
          .where((tag) => tag.accountId == accountId);
      // Recount tagged items live (joined against existing articles) instead of
      // trusting the incrementally maintained `itemCount` column, which drifts
      // as soon as articles are deleted. Built-in tags are global, so their
      // badges stay unscoped to match the rows above.
      final scopedTagCounts =
          await _tagRepo.getTagItemCounts(accountId: accountId, since: since);
      final globalTagCounts = accountId == null
          ? scopedTagCounts
          : await _tagRepo.getTagItemCounts(since: since);
      final tags = [
        for (final t in builtInTags)
          t.copyWith(itemCount: globalTagCounts[t.id] ?? 0),
        for (final t in customTags)
          t.copyWith(itemCount: scopedTagCounts[t.id] ?? 0),
      ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      // Recompute each feed's unread count live from articles so badges stay
      // accurate even between refresh/sync cycles. Single batch query instead
      // of a per-feed loop (missing feedIds are treated as 0).
      final counts =
          await _articleRepo.unreadSummary(accountId: accountId, since: since);
      // Muted sources stay listed but stop contributing to badges.
      final mutedFeeds = (await ArticleMuteStore.rules(accountId)).feedIds;
      final types = Map<ContentType, int>.from(counts.types);
      for (final feedId in mutedFeeds) {
        for (final entry in counts.feedTypes[feedId]?.entries ??
            const <MapEntry<ContentType, int>>[]) {
          final left = (types[entry.key] ?? 0) - entry.value;
          if (left > 0) {
            types[entry.key] = left;
          } else {
            types.remove(entry.key);
          }
        }
      }
      final feeds = rawFeeds.map((f) {
        final unread =
            mutedFeeds.contains(f.id) ? 0 : (counts.feeds[f.id] ?? 0);
        return unread == f.unreadCount ? f : f.copyWith(unreadCount: unread);
      }).toList();

      final filterQuery = _db.select(_db.filters)
        ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
      filterQuery.where((t) => accountId == null
          ? t.accountId.isNull()
          : t.accountId.equals(accountId));
      final filters = await filterQuery.get();

      // Read expansion last so a concurrent toggle cannot be overwritten by a stale reload.
      final folderQuery = _db.select(_db.folders)
        ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
      folderQuery.where((t) => accountId == null
          ? t.accountId.isNull()
          : t.accountId.equals(accountId));
      final rawFolders = await folderQuery.get();

      // Aggregate folder unread from live feed counts.
      final unreadByFolder = <int, int>{};
      for (final f in feeds) {
        if (f.folderId != null) {
          unreadByFolder[f.folderId!] =
              (unreadByFolder[f.folderId!] ?? 0) + f.unreadCount;
        }
      }
      final folders = rawFolders
          .map((fo) => fo.copyWith(unreadCount: unreadByFolder[fo.id] ?? 0))
          .toList();

      // Group feeds by folder
      final feedsByFolder = <int, List<Feed>>{};
      final rootFeeds = <Feed>[];

      for (final feed in feeds) {
        if (feed.folderId != null) {
          feedsByFolder.putIfAbsent(feed.folderId!, () => []).add(feed);
        } else {
          rootFeeds.add(feed);
        }
      }

      // Group feeds by type (for auto-grouping display)
      final feedsByType = <FeedType, List<Feed>>{};
      for (final feed in feeds) {
        feedsByType.putIfAbsent(feed.type, () => []).add(feed);
      }

      // Calculate total unread count
      final totalUnread = feeds.fold<int>(0, (sum, f) => sum + f.unreadCount);

      // A sync-completed refresh can invalidate this notifier mid-load; writing
      // state after dispose throws in debug builds.
      if (!mounted) return;
      state = AsyncValue.data(SourceListState(
        accountId: accountId,
        feeds: feeds,
        folders: folders,
        tags: tags,
        filters: filters,
        rootFeeds: rootFeeds,
        feedsByFolder: feedsByFolder,
        feedsByType: feedsByType,
        totalUnreadCount: totalUnread,
        unreadByContentType: types,
        hideRead: _hideRead,
      ));
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Reloads all data from the local database.
  ///
  /// Called when external changes (e.g. sync account login) modify the
  /// database and the UI needs to reflect the new state.
  Future<void> reloadData() => _loadData();

  // ─── Feed Operations ──────────────────────────────────────

  void _refreshOffline() {
    _ref.invalidate(articlePrefetchProvider);
    _ref.invalidate(autoDownloadsProvider);
  }

  /// Refreshes all feeds.
  Future<RefreshResult> refreshAll() async {
    _log.info('refreshAll: starting');
    final result = await _refreshService.refreshAll();
    await _runFilterActions(_activeAccountId);
    if (mounted && result.hasNewItems) _refreshOffline();
    await _loadData();
    return result;
  }

  Future<void> _runFilterActions(int? accountId) async {
    try {
      await _ref.read(filterActionServiceProvider).runPending(
            accountId: accountId,
            isStillActive: () => mounted && accountId == _activeAccountId,
          );
    } catch (_) {
      // Auto actions are best-effort and must never fail a manual refresh.
    }
  }

  Future<bool> markSourceRead({int? feedId, int? folderId}) async {
    if ((feedId == null) == (folderId == null)) {
      throw ArgumentError('Select exactly one feed or folder');
    }
    final account = state.requireValue.accountId;
    final ids = await _articleRepo.timelineUnreadIds(
      accountId: account,
      feedId: feedId,
      folderId: folderId,
    );
    if (!mounted || account != _activeAccountId) {
      throw StateError('Account changed');
    }
    final pending = await _syncBridge.markReadBatch(ids, accountId: account);
    if (mounted && account == _activeAccountId) await _loadData();
    return pending;
  }

  /// Refreshes a single feed.
  Future<void> refreshFeed(int feedId) async {
    _log.info('refreshFeed: feedId=$feedId');
    if (_activeAccountId != null) return triggerSync();
    final result = await _refreshService.refreshFeed(feedId);
    await _runFilterActions(_activeAccountId);
    if (mounted && result.hasNewItems) _refreshOffline();
    await _loadData();
    if (result.hasErrors) throw StateError('Feed failed to refresh');
  }

  /// Adds a new feed subscription (with remote sync).
  Future<Feed> addFeed(String feedUrl,
      {FeedParseResult? parsed, bool autoGroup = false}) async {
    _log.info('addFeed: feedUrl=$feedUrl');
    var feed = await _syncBridge.addFeedWithSync(feedUrl,
        accountId: _activeAccountId, parsed: parsed);
    if (autoGroup && feed.accountId == null && feed.folderId == null) {
      try {
        final folderId = await _groupLocalFeeds(feed.type, feedId: feed.id);
        feed = feed.copyWith(folderId: Value(folderId));
      } catch (e, st) {
        // The subscription is already saved. Retrying it would be a duplicate.
        _log.error('Could not group feed ${feed.id}', error: e, stackTrace: st);
      }
    }
    if (mounted && feed.accountId == null && feed.unreadCount > 0) {
      _refreshOffline();
    }
    if (mounted) await _loadData();
    return feed;
  }

  /// Deletes a feed subscription and all its articles (with remote sync).
  Future<void> deleteFeed(int feedId) async {
    _log.info('deleteFeed: feedId=$feedId');
    await _syncBridge.removeFeedWithSync(feedId, accountId: _activeAccountId);
    await _loadData();
  }

  /// Renames a feed (with remote sync).
  Future<void> renameFeed(int feedId, String newTitle) async {
    await _syncBridge.renameFeedWithSync(feedId, newTitle,
        accountId: _activeAccountId);
    await _loadData();
  }

  /// Moves a feed to a folder (or root if folderId is null) (with remote sync).
  Future<void> moveFeedToFolder(int feedId, int? folderId) async {
    await _syncBridge.moveFeedWithSync(feedId, folderId,
        accountId: _activeAccountId);
    await _loadData();
  }

  /// Updates the default viewer for a feed.
  Future<void> setFeedDefaultViewer(int feedId, ViewerType viewer) async {
    await _feedRepo.setDefaultViewer(feedId, viewer);
    await _loadData();
  }

  /// Toggles auto Reader View for a feed.
  Future<void> toggleFeedAutoReaderView(int feedId) async {
    await _feedRepo.toggleAutoReaderView(feedId);
    await _loadData();
  }

  /// Enables/disables per-feed new-article notifications.
  Future<void> setFeedNotificationsEnabled(int feedId, bool value) async {
    await _feedRepo.setNotificationsEnabled(feedId, value);
    await _loadData();
  }

  // ─── Folder Operations ────────────────────────────────────

  /// Creates a new folder (with remote sync).
  Future<Folder> createFolder(String name, {String? iconName}) async {
    final folder = await _syncBridge.createFolderWithSync(name,
        accountId: _activeAccountId);
    await _loadData();
    return folder;
  }

  /// Renames a folder (with remote sync).
  Future<void> renameFolder(int folderId, String newName) async {
    await _syncBridge.renameFolderWithSync(folderId, newName,
        accountId: _activeAccountId);
    await _loadData();
  }

  /// Deletes a folder and moves its feeds to root (with remote sync).
  Future<void> deleteFolder(int folderId) async {
    final owner = _activeAccountId;
    final reader = owner != null &&
        (await _ref.read(syncLocalDataSourceProvider).getAccountById(owner))
                ?.serviceType ==
            SyncServiceType.reader.index;
    if (!mounted) return;
    // Reader servers reassign subscriptions when disabling the label.
    if (owner != null && !reader) {
      final feeds =
          await _feedRepo.getFeedsByFolder(folderId, accountId: owner);
      for (final feed in feeds) {
        await _syncBridge.moveFeedWithSync(feed.id, null, accountId: owner);
      }
    }
    await _syncBridge.deleteFolderWithSync(folderId, accountId: owner);
    if (!mounted) return;
    if (reader) return triggerSync();
    await _loadData();
  }

  /// Toggles folder expanded/collapsed state.
  Future<void> toggleFolderExpanded(int folderId) async {
    final account = _activeAccountId;
    final db = _db;
    Expression<bool> matches($FoldersTable t) =>
        t.id.equals(folderId) & t.accountId.equalsNullable(account);
    // Toggle atomically even if a second tap arrives before the first write finishes.
    await (db.update(db.folders)..where(matches)).write(
        FoldersCompanion.custom(isExpanded: db.folders.isExpanded.not()));
    final folder =
        await (db.select(db.folders)..where(matches)).getSingleOrNull();
    if (!mounted || folder == null) return;
    final current = state.asData?.value;
    if (current == null || current.accountId != account) return;
    state = AsyncValue.data(
        current.withFolderExpanded(folderId, folder.isExpanded));
  }

  /// Reorders folders by updating their sortOrder.
  ///
  /// [folderIds] is the new ordered list of folder IDs.
  Future<void> reorderFolders(List<int> folderIds) async {
    await _db.batch((batch) {
      for (int i = 0; i < folderIds.length; i++) {
        batch.update(
          _db.folders,
          FoldersCompanion(
            sortOrder: Value(i),
            updatedAt: Value(DateTime.now()),
          ),
          where: ($FoldersTable t) => t.id.equals(folderIds[i]),
        );
      }
    });
    await _loadData();
  }

  /// Reorders feeds within a folder (or root) by updating their sortOrder.
  ///
  /// [feedIds] is the new ordered list of feed IDs.
  Future<void> reorderFeeds(List<int> feedIds) async {
    for (int i = 0; i < feedIds.length; i++) {
      await _feedRepo.updateFeedSortOrder(feedIds[i], i);
    }
    await _loadData();
  }

  // ─── Auto-Grouping ───────────────────────────────────────

  /// Explicit bulk grouping keeps the two-feed minimum for each local type.
  Future<void> autoGroupFeeds() async {
    final account = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (account != null) return;
    for (final type in FeedType.values) {
      if (!mounted || _activeAccountId != null) return;
      await _groupLocalFeeds(type, feedId: null);
    }
    if (mounted) await _loadData();
  }

  Future<int?> _groupLocalFeeds(FeedType type, {required int? feedId}) {
    final db = _db;
    Expression<bool> matches($FeedsTable t) {
      final ungrouped = t.accountId.isNull() &
          t.folderId.isNull() &
          t.type.equalsValue(type);
      return feedId == null ? ungrouped : ungrouped & t.id.equals(feedId);
    }

    // Keep folder creation and assignment local even if the account switches.
    return db.transaction(() async {
      final minimum = feedId == null ? 2 : 1;
      final candidates = await (db.select(db.feeds)
            ..where(matches)
            ..limit(minimum))
          .get();
      if (candidates.length < minimum) return null;

      final name = _feedTypeFolderName(type);
      final folder = await (db.select(db.folders)
            ..where((t) => t.accountId.isNull() & t.name.equals(name))
            ..orderBy([(t) => OrderingTerm.asc(t.id)])
            ..limit(1))
          .getSingleOrNull();
      final now = DateTime.now();
      final folderId = folder?.id ??
          await db.into(db.folders).insert(FoldersCompanion.insert(
              name: name, createdAt: now, updatedAt: now));
      await (db.update(db.feeds)..where(matches)).write(
          FeedsCompanion(folderId: Value(folderId), updatedAt: Value(now)));
      return folderId;
    });
  }

  String _feedTypeFolderName(FeedType type) {
    switch (type) {
      case FeedType.blog:
        return 'Blogs';
      case FeedType.podcast:
        return 'Podcasts';
      case FeedType.video:
        return 'Videos';
      case FeedType.mixed:
        return 'Mixed';
    }
  }

  // ─── OPML Import/Export ───────────────────────────────────

  // FeedRepository.getAllFeeds(null) is unscoped, while local feeds have a NULL owner.
  Future<List<Feed>> _scopedFeeds(int? account) => account == null
      ? (_db.select(_db.feeds)..where((f) => f.accountId.isNull())).get()
      : _feedRepo.getAllFeeds(accountId: account);

  /// Exports just the active account's feeds and folders.
  Future<String> exportOpml() async {
    final account =
        (await _ref.read(syncRepositoryProvider).getActiveAccount())?.id;
    if (!mounted) throw StateError('Account changed');
    final feeds = await _scopedFeeds(account);
    final folders = await (_db.select(_db.folders)
          ..where((t) => account == null
              ? t.accountId.isNull()
              : t.accountId.equals(account))
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .get();
    if (!mounted || _activeAccountId != account) {
      throw StateError('Account changed');
    }

    final outlines = <OpmlOutline>[];

    // Add folder outlines with their feeds
    for (final folder in folders) {
      final folderFeeds = feeds.where((f) => f.folderId == folder.id).toList();
      if (folderFeeds.isEmpty) continue;

      outlines.add(OpmlOutline(
        title: folder.name,
        isFolder: true,
        children: folderFeeds
            .map((f) => OpmlOutline(
                  title: f.title,
                  feedUrl: f.feedUrl,
                  siteUrl: f.siteUrl,
                  type: 'rss',
                ))
            .toList(),
      ));
    }

    // Orphaned feeds remain exportable without revealing another account's folder.
    final folderIds = folders.map((folder) => folder.id).toSet();
    final rootFeeds = feeds.where((f) => !folderIds.contains(f.folderId));
    for (final feed in rootFeeds) {
      outlines.add(OpmlOutline(
        title: feed.title,
        feedUrl: feed.feedUrl,
        siteUrl: feed.siteUrl,
        type: 'rss',
      ));
    }

    return OpmlParser.generate(outlines: outlines);
  }

  // ─── Tag Operations ────────────────────────────────────

  /// Creates a new custom tag.
  Future<void> createTag(String name, {String? iconName}) async {
    await _tagRepo.createTag(name: name, iconName: iconName);
    await _loadData();
  }

  /// Renames a custom tag.
  Future<void> renameTag(int tagId, String newName) async {
    final tag = await _tagRepo.getTagById(tagId);
    if (tag != null && !tag.isBuiltIn) {
      // Use Drift update with companion since Tag is immutable
      await (_db.update(_db.tags)..where((t) => t.id.equals(tagId))).write(
        TagsCompanion(name: Value(newName)),
      );
      await _loadData();
    }
  }

  /// Deletes a custom tag and all its associations.
  Future<void> deleteTag(int tagId) async {
    await _tagRepo.deleteTag(tagId);
    await _loadData();
  }

  /// Triggers a manual sync/refresh.
  ///
  /// With an available sync account, syncs with its server. Otherwise it
  /// fetches articles from the subscribed RSS feeds.
  Future<void> triggerSync() async {
    final accountId = _activeAccountId;
    try {
      if (accountId != null) {
        await _syncBridge.refreshAccount(accountId);
      } else {
        final result = await _refreshService.refreshAll();
        await _runFilterActions(accountId);
        if (result.hasErrors) throw StateError('Some feeds failed to refresh');
      }
    } finally {
      // Even a partial refresh can commit new feeds and articles.
      if (mounted && accountId == _activeAccountId) await _loadData();
    }
  }

  /// Reloads the source list data.
  Future<void> reload() => _loadData();

  /// Coalesced [reload] for read/unread hot paths.
  ///
  /// Marking articles read fires this repeatedly (opening an article, swiping
  /// to the next one, toggling rows). Each call would otherwise run ~6
  /// sequential queries and rebuild the whole source-list state while the
  /// reader page is also loading the article, parsing HTML and decoding images
  /// — and the source list is not even visible at that point. A trailing
  /// debounce collapses a burst into a single load.
  void scheduleReload({
    Duration delay = const Duration(milliseconds: 400),
  }) {
    _reloadDebounce?.cancel();
    _reloadDebounce = Timer(delay, () {
      _reloadDebounce = null;
      if (!mounted) return;
      unawaited(reload());
    });
  }

  @override
  void dispose() {
    _reloadDebounce?.cancel();
    _reloadDebounce = null;
    super.dispose();
  }
}

/// State for the source list page.
class SourceListState {
  final int? accountId;
  final List<Feed> feeds;
  final List<Folder> folders;
  final List<Tag> tags;
  final List<Filter> filters;
  final List<Feed> rootFeeds;
  final Map<int, List<Feed>> feedsByFolder;
  final Map<FeedType, List<Feed>> feedsByType;
  final int totalUnreadCount;
  final bool hideRead;

  /// Unread item counts per content type, used by the 文章 / 播客 / 视频 rows.
  final Map<ContentType, int> unreadByContentType;

  /// Unread articles (plain text content).
  int get articlesUnreadCount => unreadByContentType[ContentType.article] ?? 0;

  /// Unread podcast episodes.
  int get podcastsUnreadCount => unreadByContentType[ContentType.audio] ?? 0;

  /// Unread videos.
  int get videosUnreadCount => unreadByContentType[ContentType.video] ?? 0;

  // Resume rows and badge queries depend on the identity of the feed list.
  SourceListState withFolderExpanded(int id, bool expanded) => SourceListState(
        accountId: accountId,
        feeds: feeds,
        folders: [
          for (final folder in folders)
            folder.id == id ? folder.copyWith(isExpanded: expanded) : folder,
        ],
        tags: tags,
        filters: filters,
        rootFeeds: rootFeeds,
        feedsByFolder: feedsByFolder,
        feedsByType: feedsByType,
        totalUnreadCount: totalUnreadCount,
        unreadByContentType: unreadByContentType,
        hideRead: hideRead,
      );

  const SourceListState({
    this.accountId,
    required this.feeds,
    required this.folders,
    required this.tags,
    required this.filters,
    required this.rootFeeds,
    required this.feedsByFolder,
    required this.feedsByType,
    required this.totalUnreadCount,
    this.unreadByContentType = const {},
    this.hideRead = false,
  });
}
