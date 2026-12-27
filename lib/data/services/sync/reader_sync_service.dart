import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/html_parser.dart';
import '../reading_estimates.dart';
import '../../datasources/local/feed_local_ds.dart';
import '../../datasources/local/article_local_ds.dart';
import '../../datasources/local/sync_local_ds.dart';
import '../../datasources/remote/reader_remote_ds.dart';
import '../../models/feed_item.dart';
import '../../datasources/remote/google_reader_api.dart';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'sync_service.dart';

/// Sync service implementation for Reader.
///
/// Reader is a self-hosted RSS reader that provides a Google Reader API
/// compatible interface. This service handles authentication, feed management,
/// folder management, article retrieval, and sync operations.
class ReaderSyncService implements SyncService, AccountScopedSyncService {
  static const _log = AppLogger('ReaderSync');
  
  ReaderRemoteDataSource? _remoteDataSource;
  SyncCredentials? _credentials;

  /// The account ID associated with this sync service instance.
  /// Set during [authenticate] when the service is linked to a specific account.
  int? accountId;

  // Local data sources for writing sync data to the database
  final FeedLocalDataSource _feedLocalDs;
  final ArticleLocalDataSource _articleLocalDs;
  final SyncLocalDataSource _syncLocalDs;
  final void Function(int accountId, int processed, int total)? onProgress;

  ReaderSyncService({
    this.onProgress,
    FeedLocalDataSource? feedLocalDs,
    ArticleLocalDataSource? articleLocalDs,
    SyncLocalDataSource? syncLocalDs,
  })  : _feedLocalDs = feedLocalDs ?? FeedLocalDataSource(),
        _articleLocalDs = articleLocalDs ?? ArticleLocalDataSource(),
        _syncLocalDs = syncLocalDs ?? SyncLocalDataSource();

  @override
  SyncServiceType get serviceType => SyncServiceType.reader;

  @override
  String get serviceName => 'Reader';

  @override
  String get serviceIcon => 'reader';

  @override
  bool get isAuthenticated => _credentials != null && _remoteDataSource != null;

  @override
  void bindAccount(int accountId) {
    this.accountId = accountId;
  }

  ReaderRemoteDataSource createRemote(String serverUrl) =>
      ReaderRemoteDataSource(serverUrl: serverUrl);

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    _log.info('authenticate: serverUrl=${credentials.serverUrl}');
    
    if (credentials.serverUrl == null ||
        credentials.serverUrl!.isEmpty ||
        credentials.username == null ||
        credentials.username!.isEmpty ||
        credentials.password == null ||
        credentials.password!.isEmpty) {
      _log.warning('authenticate: invalid credentials');
      return false;
    }

    try {
      _remoteDataSource = createRemote(credentials.serverUrl!);

      final success = await _remoteDataSource!.login(
        credentials.username!,
        credentials.password!,
      );

      if (success) {
        _credentials = credentials;
        _log.info('authenticate: success');
      } else {
        _remoteDataSource = null;
        _credentials = null;
        _log.warning('authenticate: failed - login returned false');
      }

      return success;
    } catch (e) {
      _remoteDataSource = null;
      _credentials = null;
      _log.error('authenticate: failed', error: e);
      rethrow;
    }
  }

  @override
  Future<void> logout() async {
    _log.info('logout');
    _remoteDataSource?.logout();
    _remoteDataSource = null;
    _credentials = null;
    _log.info('logout: completed');
  }

  @override
  Future<bool> validateCredentials() async {
    if (!isAuthenticated) {
      return false;
    }

    try {
      await _remoteDataSource!.getSubscriptions();
      return true;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<List<SyncFeed>> getFeeds() async {
    _log.info('getFeeds: starting');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final subscriptions = await _remoteDataSource!.getSubscriptions();
    final feeds = subscriptions.map(_convertSubscriptionToSyncFeed).toList();
    _log.info('getFeeds: success - ${feeds.length} feeds');
    return feeds;
  }

  @override
  Future<SyncFeed> addFeed(
    String feedUrl, {
    String? title,
    String? folderId,
  }) async {
    _log.info('addFeed: feedUrl=$feedUrl');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final label = folderId != null ? _convertFolderIdToLabel(folderId) : null;
    await _remoteDataSource!.addSubscription(
      feedUrl,
      title: title,
      label: label,
    );

    final subscriptions = await _remoteDataSource!.getSubscriptions();
    final newSubscription = subscriptions.firstWhere(
      (sub) => sub.id == 'feed/$feedUrl' || sub.url == feedUrl,
      orElse: () => throw StateError('Failed to retrieve created subscription'),
    );

    final feed = _convertSubscriptionToSyncFeed(newSubscription);
    _log.info('addFeed: success - ${feed.title}');
    return feed;
  }

  @override
  Future<void> removeFeed(String feedRemoteId) async {
    _log.info('removeFeed: feedRemoteId=$feedRemoteId');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final remote = _remoteDataSource!;
    final url = feedRemoteId.startsWith('feed/')
        ? feedRemoteId.substring(5)
        : feedRemoteId;
    var streamId = _convertFeedIdToStreamId(feedRemoteId);
    if (url.startsWith('https://') || url.startsWith('http://')) {
      // Legacy or not-yet-mapped additions need Miniflux's numeric stream ID.
      final match = (await remote.getSubscriptions())
          .where((s) => s.url == url || s.id == streamId).firstOrNull;
      if (match == null) return;
      streamId = match.id;
    }
    await remote.removeSubscription(streamId);
    _log.info('removeFeed: success');
  }

  @override
  Future<void> renameFeed(String feedRemoteId, String newTitle) async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final streamId = _convertFeedIdToStreamId(feedRemoteId);
    await _remoteDataSource!.renameSubscription(streamId, newTitle);
  }

  @override
  Future<void> moveFeed(String feedRemoteId, String? folderId) async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final remote = _remoteDataSource!;
    final streamId = _convertFeedIdToStreamId(feedRemoteId);
    final label = folderId != null ? _convertFolderIdToLabel(folderId) : null;
    final feed = (await remote.getSubscriptions()).firstWhere((s) => s.id == streamId);
    final previous = feed.categories.firstOrNull?.id;
    if (previous != null && _convertLabelToFolderId(previous) == folderId) return;
    await remote.moveSubscription(streamId, addLabel: label, removeLabel: previous);
    if (label == null && serviceType != SyncServiceType.freshRss) {
      // Miniflux requires a category and may silently ignore removing the last one.
      final updated = (await remote.getSubscriptions()).firstWhere((s) => s.id == streamId);
      if (updated.categories.isNotEmpty) throw StateError('Server requires a folder');
    }
  }

  @override
  Future<List<SyncFolder>> getFolders() async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final tags = await _remoteDataSource!.getTags();
    return tags
        .where((tag) => tag.id.contains('/label/'))
        .map(_convertTagToSyncFolder)
        .toList();
  }

  @override
  Future<SyncFolder> createFolder(String name) async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    throw UnsupportedError('Reader creates labels with the first subscription');
  }

  @override
  Future<void> deleteFolder(String folderRemoteId) async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final tagId = _convertFolderIdToTagId(folderRemoteId);
    await _remoteDataSource!.deleteTag(tagId);
  }

  @override
  Future<void> renameFolder(String folderRemoteId, String newName) async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final tagId = _convertFolderIdToTagId(folderRemoteId);
    await _remoteDataSource!.renameTag(tagId, newName);
  }

  @override
  Future<List<SyncArticle>> getArticles({
    DateTime? since,
    int? limit,
  }) async {
    _log.info('getArticles: since=$since, limit=$limit');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    // Get articles from reading list
    const streamId = 'user/-/state/com.google/reading-list';
    // The Google Reader API takes unix *seconds* for `ot`; sending
    // milliseconds puts the bound decades in the future, which makes the
    // server return nothing and leaves the local timeline frozen.
    final sinceTimestamp =
        since == null ? null : since.millisecondsSinceEpoch ~/ 1000;

    final contents = await _remoteDataSource!.getStreamContents(
      streamId,
      count: limit,
      sinceTimestamp: sinceTimestamp,
    );

    final articles = contents.items.map(_convertItemToSyncArticle).toList();
    _log.info('getArticles: success - ${articles.length} articles');
    return articles;
  }

  Future<List<SyncArticle>> getArticlesByIds(List<String> ids) async {
    final remote = _remoteDataSource;
    if (remote == null) throw StateError('Not authenticated');
    final contents = await remote.getItemsByIds(ids);
    return contents.items.map(_convertItemToSyncArticle).toList();
  }

  @override
  Future<List<String>> getUnreadArticleIds() async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    return await _remoteDataSource!.getUnreadItemIds();
  }

  @override
  Future<List<String>> getStarredArticleIds() async {
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    return await _remoteDataSource!.getStarredItemIds();
  }

  @override
  Future<void> markAsRead(List<String> articleRemoteIds) async {
    _log.info('markAsRead: ${articleRemoteIds.length} articles');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    await _remoteDataSource!.markAsRead(articleRemoteIds);
    _log.info('markAsRead: success');
  }

  @override
  Future<void> markAsUnread(List<String> articleRemoteIds) async {
    _log.info('markAsUnread: ${articleRemoteIds.length} articles');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    await _remoteDataSource!.markAsUnread(articleRemoteIds);
    _log.info('markAsUnread: success');
  }

  @override
  Future<void> markAsStarred(List<String> articleRemoteIds) async {
    _log.info('markAsStarred: ${articleRemoteIds.length} articles');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    await _remoteDataSource!.starItems(articleRemoteIds);
    _log.info('markAsStarred: success');
  }

  @override
  Future<void> markAsUnstarred(List<String> articleRemoteIds) async {
    _log.info('markAsUnstarred: ${articleRemoteIds.length} articles');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    await _remoteDataSource!.unstarItems(articleRemoteIds);
    _log.info('markAsUnstarred: success');
  }

  @override
  Future<void> markFeedAsRead(String feedRemoteId) async {
    _log.info('markFeedAsRead: feedRemoteId=$feedRemoteId');
    
    if (_remoteDataSource == null) {
      throw StateError('Not authenticated');
    }

    final streamId = _convertFeedIdToStreamId(feedRemoteId);
    await _remoteDataSource!.markAllAsRead(streamId);
    _log.info('markFeedAsRead: success');
  }

  /// Both sync modes reconcile the current subscription and folder lists.
  Future<(int, int, int, bool)> _syncSubscriptions(
      int acctId, DateTime now, Set<String> unsubscribed,
      {(List<SyncFolder>, List<SyncFeed>)? snapshot,
      Set<int>? hiddenFeeds}) async {
    final (remoteFolders, subscriptions) = snapshot ?? await (getFolders(), getFeeds()).wait;
    final remoteFeeds = subscriptions.where((f) =>
        !unsubscribed.contains(f.remoteId) && !unsubscribed.contains(f.feedUrl));
    final db = AppDatabase.instance;
    return db.transaction(() async {
      final folders = await (db.select(db.folders)
            ..where((t) => t.accountId.equals(acctId)))
          .get();
      final foldersByName = <String, int>{};
      for (final folder in folders) {
        foldersByName.putIfAbsent(folder.name, () => folder.id);
      }
      final folderMappings = {
        for (final mapping in await _syncLocalDs.getMappings(acctId, 'folder'))
          mapping.localId: mapping.remoteId,
      };
      final mappings = <RemoteIdMappingsCompanion>[];
      final folderIds = <String, int>{};
      final remoteNames = {
        for (final folder in remoteFolders) folder.remoteId: folder.name,
      };
      // The two requests can straddle a category change on the server.
      for (final feed in remoteFeeds) {
        final id = feed.folderId;
        if (id != null && id.startsWith('folder/')) {
          remoteNames.putIfAbsent(id, () => id.substring(7));
        }
      }
      var foldersChanged = false;
      for (final entry in remoteNames.entries) {
        final name = entry.value;
        final localId = foldersByName[name] ??
            await db.into(db.folders).insert(FoldersCompanion.insert(
                  name: name,
                  accountId: Value(acctId),
                  createdAt: now,
                  updatedAt: now,
                ));
        folderIds[entry.key] = localId;
        if (folderMappings[localId] != entry.key) {
          foldersChanged = true;
          mappings.add(RemoteIdMappingsCompanion.insert(
            accountId: acctId,
            localType: 'folder',
            localId: localId,
            remoteId: entry.key,
          ));
        }
      }

      final localFeeds = await _feedLocalDs.getAll(accountId: acctId);
      final localByUrl = {for (final feed in localFeeds) feed.feedUrl: feed};
      final changedFeeds = <FeedsCompanion>[];
      var added = 0;
      var updated = 0;
      for (final feed in remoteFeeds) {
        final existing = localByUrl[feed.feedUrl];
        final folderId = folderIds[feed.folderId];
        if (existing != null &&
            existing.title == feed.title &&
            existing.siteUrl == feed.siteUrl &&
            existing.iconUrl == feed.iconUrl &&
            existing.description == feed.description &&
            existing.folderId == folderId) {
          continue;
        }
        changedFeeds.add(FeedsCompanion.insert(
          title: feed.title,
          feedUrl: feed.feedUrl,
          siteUrl: Value(feed.siteUrl),
          iconUrl: Value(feed.iconUrl),
          description: Value(feed.description),
          folderId: Value(folderId),
          createdAt: existing?.createdAt ?? now,
          updatedAt: now,
        ));
        if (existing == null) {
          added++;
        } else {
          updated++;
        }
      }
      await _feedLocalDs.upsertAll(changedFeeds, accountId: acctId);
      if (added > 0) {
        for (final feed in await _feedLocalDs.getAll(accountId: acctId)) {
          localByUrl[feed.feedUrl] = feed;
        }
      }
      final feedMappings = {
        for (final mapping in await _syncLocalDs.getMappings(acctId, 'feed'))
          mapping.localId: mapping.remoteId,
      };
      for (final feed in remoteFeeds) {
        final localId = localByUrl[feed.feedUrl]!.id;
        if (feedMappings[localId] != feed.remoteId) {
          mappings.add(RemoteIdMappingsCompanion.insert(
            accountId: acctId,
            localType: 'feed',
            localId: localId,
            remoteId: feed.remoteId,
          ));
        }
      }
      await _syncLocalDs.upsertMappings(mappings);

      // Preserve local additions that have not received a remote ID yet.
      final remoteUrls = remoteFeeds.map((feed) => feed.feedUrl).toSet();
      final missing = [
        for (final feed in localFeeds)
          if (feedMappings.containsKey(feed.id) && !remoteUrls.contains(feed.feedUrl))
            feed.id,
      ];
      // FreshRSS omits hidden subscriptions. Absence cannot authorize deletion.
      if (hiddenFeeds != null) {
        hiddenFeeds.addAll(missing);
        missing.clear();
      }
      if (snapshot != null && missing.isNotEmpty) {
        final protected = await db.customSelect('''SELECT 1 FROM feed_items a
          WHERE a.account_id=? AND a.feed_id IN (${missing.join(',')}) AND (
          a.id IN (SELECT article_id FROM reading_positions UNION SELECT article_id FROM listening_positions
          UNION SELECT article_id FROM excerpts UNION SELECT article_id FROM episode_downloads
          UNION SELECT article_id FROM queued_episodes UNION SELECT item_id FROM tagged_items)) LIMIT 1''',
          variables: [Variable(acctId)]).getSingleOrNull();
        if (protected != null) throw StateError('Removed feed contains personal data');
      }
      final removed = missing.isEmpty ? 0 : await _feedLocalDs.deleteAll(missing);
      final retained = folderIds.values.toSet();
      final stale = [
        for (final folder in folders)
          if (folderMappings.containsKey(folder.id) && !retained.contains(folder.id))
            folder.id,
      ];
      if (stale.isNotEmpty) {
        await (db.update(db.feeds)..where((t) =>
            t.accountId.equals(acctId) & t.folderId.isIn(stale)))
            .write(const FeedsCompanion(folderId: Value(null)));
        await (db.delete(db.folders)..where((f) => f.id.isIn(stale))).go();
        foldersChanged = true;
      }
      if (missing.isNotEmpty) {
        await (db.delete(db.feedItems)..where((t) =>
            t.accountId.equals(acctId) & t.feedId.isIn(missing))).go();
      }
      if (snapshot != null || missing.isNotEmpty || stale.isNotEmpty) {
        await _syncLocalDs.deleteOrphanMappings(acctId);
      }
      return (added, updated, removed, foldersChanged);
    });
  }

  /// Stage the network snapshot before changing any local data. Reuse local IDs
  /// so notes, playback and reading positions stay attached to their articles.
  Future<SyncResult> rebuild(int id) async {
    final start = DateTime.now();
    Future<void> checkAccount() async {
      if (accountId != id || (await _syncLocalDs.getActiveAccount())?.id != id ||
          (await _syncLocalDs.getAllQueueItems(id)).isNotEmpty) {
        throw StateError('Account changed or changes pending');
      }
    }
    await checkAccount();
    final (folders, feeds, recent, unread, starred) = await (
      getFolders(), getFeeds(), getArticles(limit: 1000),
      getUnreadArticleIds(), getStarredArticleIds(),
    ).wait;
    final restoreIds = {...unread, ...starred}.map(_normalizeItemId).toSet();
    final ids = {...restoreIds}
      ..removeAll(recent.map((a) => _normalizeItemId(a.remoteId)));
    final missing = ids.toList();
    final articles = [...recent];
    for (var i = 0; i < missing.length; i += 200) {
      final page = await getArticlesByIds(missing.sublist(i, (i + 200).clamp(0, missing.length)));
      articles.addAll(page);
      ids.removeAll(page.map((a) => _normalizeItemId(a.remoteId)));
    }
    final sources = feeds.map((f) => f.remoteId).toSet();
    if (ids.isNotEmpty || articles.any((a) => a.url.isEmpty || !sources.contains('feed/${a.feedRemoteId}'))) {
      throw StateError('Incomplete Reader snapshot');
    }
    final db = AppDatabase.instance;
    return db.transaction(() async {
      await checkAccount();
      final (added, changed, removed, foldersChanged) = await _syncSubscriptions(
        id, start, const {}, snapshot: (folders, feeds));
      var inserted = 0;
      var updated = 0;
      for (var i = 0; i < articles.length; i += 200) {
        final counts = await _syncArticles(id, start,
          articles.sublist(i, (i + 200).clamp(0, articles.length)),
          preserveStates: true, rebuild: true, restoreIds: restoreIds);
        inserted += counts.$1;
        updated += counts.$2;
      }
      final (changes, missingIds) = await _applyStates(db, id, (unread, starred));
      if (missingIds.isNotEmpty) throw StateError('Incomplete Reader mappings');
      await _updateUnreadCounts(id);
      await checkAccount();
      return SyncResult(newFeeds: added, updatedFeeds: changed, removedFeeds: removed,
        foldersChanged: foldersChanged, newArticles: inserted, updatedArticles: updated + changes,
        removedArticles: 0, errors: const {}, completedAt: DateTime.now(), duration: DateTime.now().difference(start));
    });
  }

  @override
  Future<SyncResult> fullSync() => _sync(incremental: false);

  @override
  Future<SyncResult> incrementalSync({DateTime? since}) =>
      _sync(incremental: true, since: since);

  Future<SyncResult> _sync({required bool incremental, DateTime? since}) async {
    final operation = incremental ? 'incrementalSync' : 'fullSync';
    final acctId = accountId;
    if (acctId == null) {
      throw StateError('accountId must be set before calling $operation');
    }

    final startTime = DateTime.now();
    final errors = <String, String>{};
    var newFeeds = 0, updatedFeeds = 0, removedFeeds = 0;
    var newArticles = 0, updatedArticles = 0;
    var foldersChanged = false;
    try {
      // Failed pushes are still queued. A stale pull must not resurrect an
      // unsubscribe or overwrite local read/star changes awaiting replay.
      // Revisit one recent page on upgrade to repair Miniflux media classifications.
      final account = await _syncLocalDs.getAccountById(acctId);
      final checkMedia = account != null && account.syncState == null;
      final pending = await _syncLocalDs.getAllQueueItems(acctId);
      final unsubscribed = <String>{
        for (final item in pending)
          if (item.action == SyncQueueAction.removeFeed.name)
            ...List<String>.from(jsonDecode(item.itemIds)),
      };
      if (pending.isNotEmpty) {
        errors['pending'] = 'Waiting for ${pending.length} local changes';
      }

      final pendingStates = pending.any((item) =>
          item.action != SyncQueueAction.addFeed.name &&
          item.action != SyncQueueAction.removeFeed.name);
      // Network reads are independent. Apply subscriptions before resolving item IDs.
      final hidden = serviceType == SyncServiceType.freshRss ? <int>{} : null;
      final (_, remoteArticles, states) = await (
        _syncSubscriptions(acctId, startTime, unsubscribed, hiddenFeeds: hidden).then((changes) {
          (newFeeds, updatedFeeds, removedFeeds, foldersChanged) = changes;
        }),
        getArticles(since: checkMedia ? null : since, limit: 1000),
        _fetchStates(errors, pending: pendingStates),
      ).wait;
      _log.info('$operation: syncing ${remoteArticles.length} articles');
      (newArticles, updatedArticles) = await _syncArticles(
          acctId, startTime, remoteArticles, preserveStates: states == null,
          hiddenFeeds: hidden);
      if (states != null) {
        final (added, updated) = await _syncArticleStates(
            acctId, states, errors, remoteArticles.length, hidden);
        newArticles += added;
        updatedArticles += updated;
      }
      await _updateUnreadCounts(acctId);
      if (checkMedia && errors.isEmpty) {
        final db = AppDatabase.instance;
        await (db.update(db.syncAccounts)
              ..where((t) => t.id.equals(acctId) & t.syncState.isNull()))
            .write(const SyncAccountsCompanion(syncState: Value('{"readerMedia":1}')));
      }
    } catch (e) {
      _log.error('$operation: failed', error: e);
      errors[incremental ? 'incremental_sync' : 'full_sync'] = e.toString();
    } finally {
      onProgress?.call(acctId, 0, 0);
    }
    _log.info('$operation: completed — newFeeds=$newFeeds, '
        'updatedFeeds=$updatedFeeds, removedFeeds=$removedFeeds, '
        'newArticles=$newArticles, updatedArticles=$updatedArticles');
    return SyncResult(
      foldersChanged: foldersChanged,
      newFeeds: newFeeds,
      updatedFeeds: updatedFeeds,
      removedFeeds: removedFeeds,
      newArticles: newArticles,
      updatedArticles: updatedArticles,
      errors: errors,
      completedAt: DateTime.now(),
      duration: DateTime.now().difference(startTime),
    );
  }

  Future<(int added, int updated)> _syncArticles(
    int accountId,
    DateTime now,
    List<SyncArticle> remoteArticles, {
    required bool preserveStates,
    Set<int>? hiddenFeeds,
    bool rebuild = false,
    Set<String>? restoreIds = const {},
  }) async {
    if (remoteArticles.isEmpty) return (0, 0);

    final db = AppDatabase.instance;
    return db.transaction(() async {
      final localFeedIds = {
        for (final feed in await _feedLocalDs.getAll(accountId: accountId))
          feed.id,
      };
      final feedIds = {
        for (final mapping in await _syncLocalDs.getMappings(accountId, 'feed'))
          if (localFeedIds.contains(mapping.localId))
            mapping.remoteId: mapping.localId,
      };
      final urls = {
        for (final article in remoteArticles)
          if (article.url.isNotEmpty) article.url,
      }.toList();
      final table = db.feedItems;
      final existing = <(int, String), (int, bool, bool, ContentType)>{};
      const chunkSize = 400;
      for (var start = 0; start < urls.length; start += chunkSize) {
        final chunk = urls.skip(start).take(chunkSize);
        final rows = await (db.selectOnly(table)
              ..addColumns([table.id, table.feedId, table.url, table.isRead, table.isStarred, table.contentType])
              ..where(table.accountId.equals(accountId) & table.url.isIn(chunk)))
            .get();
        for (final row in rows) {
          existing[(row.read(table.feedId)!, row.read(table.url)!)] = (
            row.read(table.id)!,
            row.read(table.isRead)!,
            row.read(table.isStarred)!,
            ContentType.values[row.read(table.contentType)!],
          );
        }
      }

      bool canRestore(SyncArticle article) => restoreIds == null ||
          (restoreIds.isNotEmpty && restoreIds.contains(_normalizeItemId(article.remoteId)));
      final pruned = await _articleLocalDs.prunedUrls([
        for (final a in remoteArticles)
          if (!canRestore(a) &&
              !existing.containsKey((feedIds['feed/${a.feedRemoteId}'], a.url))) a.url,
      ], accountId);
      final inserts = <(int,String), FeedItemsCompanion>{};
      final remoteIds = <(int, String), String>{};
      final updates = <int, FeedItemsCompanion>{};
      String? imageUrlsOf(SyncArticle article) => article.content == null
          ? null
          : jsonEncode(HtmlParser.extractImageUrls(article.content!));
      for (final article in remoteArticles) {
        final localFeedId = feedIds['feed/${article.feedRemoteId}'];
        if (localFeedId == null || article.url.isEmpty ||
            (hiddenFeeds?.contains(localFeedId) ?? false)) {
          continue;
        }
        final states = FeedItemsCompanion(
          isRead: Value(article.isRead),
          isStarred: Value(article.isStarred),
        );
        final key = (localFeedId, article.url);
        if (pruned.contains(key) && !canRestore(article)) continue;
        remoteIds[key] = article.remoteId;
        final previous = existing[key];
        final type = article.audioUrl != null ? ContentType.audio
            : article.videoUrl != null ? ContentType.video : ContentType.article;
        if (previous != null && rebuild) {
          updates[previous.$1] = FeedItemsCompanion(
            title: Value(article.title), summary: Value(article.summary), content: Value(article.content),
            imageUrl: Value(article.imageUrl), imageUrls: Value(imageUrlsOf(article)),
            audioUrl: Value(article.audioUrl), videoUrl: Value(article.videoUrl),
            contentType: Value(type), audioDuration: Value(article.audioDuration), author: Value(article.author),
            publishedAt: Value(article.publishedAt), fetchedAt: Value(now));
          continue;
        }
        if (previous != null) {
          final (id, isRead, isStarred, oldType) = previous;
          final repair = oldType == ContentType.article && type != oldType;
          if (repair || (!preserveStates &&
              (isRead != article.isRead || isStarred != article.isStarred))) {
            final update = preserveStates ? const FeedItemsCompanion() : states;
            updates[id] = repair ? update.copyWith(
              contentType: Value(type),
              audioUrl: Value(article.audioUrl),
              videoUrl: Value(article.videoUrl),
              wordCount: const Value(null),
              readingTimeMinutes: const Value(null),
            ) : update;
          } else {
            updates.remove(id);
          }
          continue;
        }
        final pending = inserts[key];
        if (pending != null) {
          inserts[key] = pending.copyWith(
            isRead: states.isRead,
            isStarred: states.isStarred,
          );
          continue;
        }
        inserts[key] = FeedItemsCompanion.insert(
          accountId: Value(accountId),
          feedId: localFeedId,
          title: article.title,
          summary: Value(article.summary),
          content: Value(article.content),
          url: article.url,
          imageUrl: Value(article.imageUrl),
          imageUrls: Value(imageUrlsOf(article)),
          audioUrl: Value(article.audioUrl),
          contentType: Value(type),
          videoUrl: Value(article.videoUrl),
          audioDuration: Value(article.audioDuration),
          author: Value(article.author),
          publishedAt: article.publishedAt,
          fetchedAt: now,
          isRead: states.isRead,
          isStarred: states.isStarred,
          createdAt: now,
        );
      }

      final estimates = await estimateReadingBatch([
        for (final row in inserts.values.followedBy(rebuild ? updates.values : const []))
          row.contentType.value == ContentType.article ? row.content.value ?? '' : '',
      ]);
      await db.batch((batch) {
        batch.insertAll(table, [
          for (final (i, row) in inserts.values.indexed)
            row.copyWith(
              wordCount: Value(estimates[i].$1),
              readingTimeMinutes: Value(estimates[i].$2),
            ),
        ]);
        for (final (i, entry) in updates.entries.indexed) {
          final update = rebuild ? entry.value.copyWith(
            wordCount: Value(estimates[inserts.length + i].$1),
            readingTimeMinutes: Value(estimates[inserts.length + i].$2),
          ) : entry.value;
          batch.update(table, update, where: (t) => t.id.equals(entry.key));
        }
      });
      final insertedIds =
          await _articleLocalDs.getIdsByUrl(inserts.keys.map((k) => k.$2).toSet().toList(), accountId);
      await _syncLocalDs.upsertMappings([
        for (final entry in remoteIds.entries)
          RemoteIdMappingsCompanion.insert(
            accountId: accountId,
            localType: 'article',
            localId: existing[entry.key]?.$1 ?? insertedIds[entry.key]!,
            remoteId: entry.value,
          ),
      ]);
      return (inserts.length, updates.length);
    });
  }

  Future<void> _updateUnreadCounts(int accountId) async {
    final db = AppDatabase.instance;
    await db.transaction(() async {
      final feeds = await _feedLocalDs.getAll(accountId: accountId);
      final counts = await _articleLocalDs.unreadCountsForFeeds(
        feeds.map((feed) => feed.id).toSet(),
        accountId: accountId,
      );
      await db.batch((batch) {
        for (final feed in feeds) {
          final count = counts[feed.id] ?? 0;
          if (count != feed.unreadCount) {
            batch.update(db.feeds, FeedsCompanion(unreadCount: Value(count)),
                where: (t) => t.id.equals(feed.id));
          }
        }
      });
    });
  }

  Future<(List<String>, List<String>)?> _fetchStates(Map<String, String> errors,
      {required bool pending}) async {
    if (pending) return null;
    try {
      return await (getUnreadArticleIds(), getStarredArticleIds()).wait;
    } catch (e) {
      errors['sync_state'] = e.toString();
      return null;
    }
  }

  Future<(int, int)> _syncArticleStates(int accountId,
      (List<String>, List<String>) states, Map<String, String> errors,
      int processed, Set<int>? hiddenFeeds) async {
    var added = 0;
    var updated = 0;
    try {
      final (changed, ids) = await _reconcileStates(accountId, states, hiddenFeeds);
      updated = changed;
      final total = processed + ids.length;
      if (ids.isNotEmpty) onProgress?.call(accountId, processed, total);
      Future<void> store(List<List<SyncArticle>> pages) async {
        for (final page in pages) {
          final counts = await _syncArticles(accountId, DateTime.now(), page,
              preserveStates: false, restoreIds: null, hiddenFeeds: hiddenFeeds);
          added += counts.$1;
          updated += counts.$2;
          processed += page.length;
          onProgress?.call(accountId, processed, total);
        }
      }

      // Fetch at most two pages ahead while committing the last pair in order.
      const size = 200;
      var ready = <List<SyncArticle>>[];
      for (var i = 0; i < ids.length; i += 2 * size) {
        final (pages, _) = await (
          Future.wait([
            for (var j = i; j < ids.length && j < i + 2 * size; j += size)
              getArticlesByIds(ids.sublist(j, (j + size).clamp(0, ids.length))),
          ]),
          store(ready),
        ).wait;
        ready = pages;
      }
      await store(ready);
    } catch (e) {
      errors['sync_state'] = e.toString();
    }
    return (added, updated);
  }

  static Future<(int, List<String>)> _reconcileStates(
      int accountId, (List<String>, List<String>) states, Set<int>? hiddenFeeds) async {
    final db = AppDatabase.instance;
    // Even an empty remote snapshot may mark a large local library as read.
    final large = states.$1.length + states.$2.length >= 1000 ||
        await (db.selectOnly(db.remoteIdMappings)
              ..addColumns([db.remoteIdMappings.localId])
              ..where(db.remoteIdMappings.accountId.equals(accountId) &
                  db.remoteIdMappings.localType.equals('article'))
              ..limit(1, offset: 999))
            .getSingleOrNull() != null;
    if (!large) return _applyStates(db, accountId, states, hiddenFeeds);
    // Drift 2.28 shares the existing connection so rows never cross the UI isolate.
    // ignore: experimental_member_use
    return db.computeWithDatabase(
      connect: AppDatabase.connect,
      computation: (worker) => _applyStates(worker, accountId, states, hiddenFeeds),
    );
  }

  static Future<(int, List<String>)> _applyStates(AppDatabase db,
      int accountId, (List<String>, List<String>) states, [Set<int>? hiddenFeeds]) async {
    final unread = states.$1.map(_normalizeItemId).toSet();
    final starred = states.$2.map(_normalizeItemId).toSet();
    // Miniflux filters by publication date. Recover old items outside the window.
    final missing = {...unread, ...starred};
    var updated = 0;
    await db.transaction(() async {
      final rows = await db.customSelect('''
        SELECT m.remote_id, a.id, a.feed_id, a.is_read, a.is_starred
        FROM remote_id_mappings m JOIN feed_items a ON a.id = m.local_id
        WHERE m.account_id = ? AND m.local_type = 'article' AND a.account_id = ?
      ''', variables: [Variable(accountId), Variable(accountId)]).get();
      final changes = <(bool, bool), List<int>>{};
      for (final row in rows) {
        final id = _normalizeItemId(row.read<String>('remote_id'));
        missing.remove(id);
        if (hiddenFeeds?.contains(row.read<int>('feed_id')) ?? false) continue;
        final state = (!unread.contains(id), starred.contains(id));
        if (row.read<bool>('is_read') == state.$1 &&
            row.read<bool>('is_starred') == state.$2) {
          continue;
        }
        (changes[state] ??= []).add(row.read<int>('id'));
      }
      for (final entry in changes.entries) {
        final (read, star) = entry.key;
        final ids = entry.value;
        for (var i = 0; i < ids.length; i += 400) {
          updated += await (db.update(db.feedItems)
                ..where((t) => t.accountId.equals(accountId) &
                    t.id.isIn(ids.skip(i).take(400))))
              .write(FeedItemsCompanion(isRead: Value(read), isStarred: Value(star)));
        }
      }
    });
    return (updated, missing.toList());
  }

  static String _normalizeItemId(String id) {
    const prefix = 'tag:google.com,2005:reader/item/';
    if (!id.startsWith(prefix)) return id;
    final hex = id.substring(prefix.length);
    return int.tryParse(hex, radix: 16)?.toString() ??
        BigInt.tryParse(hex, radix: 16)?.toString() ?? id;
  }

  SyncFeed _convertSubscriptionToSyncFeed(GReaderSubscription subscription) {
    String? folderId;
    if (subscription.categories.isNotEmpty) {
      // Extract folder ID from the first category
      // Category format: user/-/label/FolderName
      final category = subscription.categories.first;
      folderId = _convertLabelToFolderId(category.id);
    }

    // Prefer the explicit `url` field from the API response.
    // Fall back to extracting from subscription.id (format: 'feed/https://...')
    // only when the id actually contains a URL after the 'feed/' prefix.
    String feedUrl;
    if (subscription.url != null && subscription.url!.isNotEmpty) {
      feedUrl = subscription.url!;
    } else {
      feedUrl = subscription.id;
      if (feedUrl.startsWith('feed/')) {
        feedUrl = feedUrl.substring(5);
      }
    }

    // Validate that feedUrl looks like a real URL
    if (!feedUrl.startsWith('http://') && !feedUrl.startsWith('https://')) {
      _log.warning('_convertSubscriptionToSyncFeed: invalid feedUrl "$feedUrl" for "${subscription.title}" (id=${subscription.id}), skipping URL extraction');
    }

    return SyncFeed(
      remoteId: subscription.id,
      title: subscription.title,
      feedUrl: feedUrl,
      siteUrl: subscription.htmlUrl,
      iconUrl: subscription.iconUrl,
      folderId: folderId,
      description: null,
    );
  }

  SyncFolder _convertTagToSyncFolder(GReaderTag tag) {
    // Tag format: user/-/label/FolderName
    final id = _convertLabelToFolderId(tag.id);
    return SyncFolder(remoteId: id, name: id.substring('folder/'.length));
  }

  static final _imageSrc = RegExp(r'<img[^>]+src="([^"]+)"');

  SyncArticle _convertItemToSyncArticle(GReaderItem item) {
    // Extract feed ID from the stream ID
    // Stream format: feed/http://example.com/feed.xml
    final streamId = item.origin?.streamId;
    String feedRemoteId = streamId ?? '';
    if (feedRemoteId.startsWith('feed/')) {
      feedRemoteId = feedRemoteId.substring(5);
    }

    // Check if article is starred
    final isStarred = item.categories.any(
      (category) => category.endsWith('/state/com.google/starred'),
    );

    // State is expressed as tags: a read item carries
    // `…/state/com.google/read`, a starred one `…/starred`. Unread is the
    // default state and servers only sometimes echo it as an explicit
    // `unread` tag (FreshRSS-style ones don't), so keying off the absence of
    // `unread` marked every imported article as read — with the default
    // "hide read articles" setting the new content then never showed up.
    final isRead = item.categories.any(
      (category) => category.endsWith('/state/com.google/read'),
    );

    final imageUrl = _imageSrc.firstMatch(item.content?.content ?? '')?.group(1);

    String? audioUrl;
    String? videoUrl;
    for (final enclosure in item.enclosure ?? const <GReaderEnclosure>[]) {
      final href = enclosure.href;
      final uri = href == null ? null : Uri.tryParse(href);
      if (uri == null || !uri.hasAuthority || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
          (uri.scheme != 'https' && uri.scheme != 'http')) {
        continue;
      }
      final type = enclosure.type?.toLowerCase();
      if (type?.startsWith('audio/') == true) {
        audioUrl = href;
        break;
      }
      if (type?.startsWith('video/') == true) {
        videoUrl = href;
        break;
      }
    }

    return SyncArticle(
      remoteId: item.id,
      feedRemoteId: feedRemoteId,
      title: item.title ?? '',
      summary: item.summary?.content,
      content: item.content?.content,
      url: item.canonical ?? item.alternateUrl ?? '',
      author: item.author,
      publishedAt: DateTime.fromMillisecondsSinceEpoch((item.published ?? 0) * 1000),
      isRead: isRead,
      isStarred: isStarred,
      imageUrl: imageUrl,
      audioUrl: audioUrl,
      videoUrl: videoUrl,
    );
  }

  // ─── ID Conversion Helpers ───────────────────────────────────────────

  String _convertFeedIdToStreamId(String feedId) {
    return feedId.startsWith('feed/') ? feedId : 'feed/$feedId';
  }

  String _convertFolderIdToLabel(String folderId) {
    // Folder ID format: folder/FolderName
    // Label format: user/-/label/FolderName
    final normalized = _convertLabelToFolderId(folderId);
    final folderName = normalized.startsWith('folder/') ? normalized.substring(7) : normalized;
    return 'user/-/label/$folderName';
  }

  String _convertLabelToFolderId(String label) {
    // Miniflux returns user/<numeric id>/label/... and accepts user/-/label/...
    const marker = '/label/';
    final index = label.indexOf(marker);
    return index < 0 ? label : 'folder/${label.substring(index + marker.length)}';
  }

  String _convertFolderIdToTagId(String folderId) {
    // Folder ID format: folder/FolderName
    // Tag ID format: user/-/label/FolderName
    return _convertFolderIdToLabel(folderId);
  }
}
