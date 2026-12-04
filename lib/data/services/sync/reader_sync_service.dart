import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/app_logger.dart';
import '../../datasources/local/feed_local_ds.dart';
import '../../datasources/local/article_local_ds.dart';
import '../../datasources/local/sync_local_ds.dart';
import '../../datasources/remote/reader_remote_ds.dart';
import '../../datasources/remote/google_reader_api.dart';
import 'sync_models.dart';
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

  ReaderSyncService({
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
      _remoteDataSource = ReaderRemoteDataSource(
        serverUrl: credentials.serverUrl!,
      );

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

    final streamId = _convertFeedIdToStreamId(feedRemoteId);
    await _remoteDataSource!.removeSubscription(streamId);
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

    final streamId = _convertFeedIdToStreamId(feedRemoteId);
    final label = folderId != null ? _convertFolderIdToLabel(folderId) : null;

    // Reader uses tags for folders, so we edit the subscription's tags
    // This is a simplified approach - in practice, you might need to handle
    // removing old labels and adding new ones
    await _remoteDataSource!.editTags(
      [streamId],
      addTag: label,
    );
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

    // Reader doesn't have a direct create folder API
    // Folders are created implicitly when you add a subscription with a label
    // For now, we'll create a tag that acts as a folder
    final label = "user/-/label/$name";
    await _remoteDataSource!.editTags([], addTag: label);

    // Refresh to get the created folder
    final tags = await _remoteDataSource!.getTags();
    final newFolder = tags.firstWhere(
      (tag) => tag.id == label,
      orElse: () => throw StateError('Failed to retrieve created folder'),
    );

    return _convertTagToSyncFolder(newFolder);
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
  Future<(int added, int updated, int removed)> _syncSubscriptions(
    int acctId,
    DateTime now, {
    required bool removeMissing,
  }) async {
    final remoteFolders = await getFolders();
    final remoteFeeds = await getFeeds();
    final db = AppDatabase.instance;
    final folders = await (db.select(db.folders)
          ..where((t) => t.accountId.equals(acctId)))
        .get();
    final foldersByName = <String, int>{};
    for (final folder in folders) {
      foldersByName.putIfAbsent(folder.name, () => folder.id);
    }
    final folderIds = <String, int>{};
    for (final folder in remoteFolders) {
      final localId = foldersByName[folder.name] ??
          await db.into(db.folders).insert(FoldersCompanion.insert(
                name: folder.name,
                accountId: Value(acctId),
                createdAt: now,
                updatedAt: now,
              ));
      foldersByName[folder.name] = localId;
      folderIds[folder.remoteId] = localId;
      await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
        accountId: acctId,
        localType: 'folder',
        localId: localId,
        remoteId: folder.remoteId,
      ));
    }

    final localFeeds = await _feedLocalDs.getAll(accountId: acctId);
    final localByUrl = {for (final feed in localFeeds) feed.feedUrl: feed};
    var added = 0;
    var updated = 0;
    for (final feed in remoteFeeds) {
      final existing = localByUrl[feed.feedUrl];
      final folderId = folderIds[feed.folderId];
      final changed = existing == null ||
          existing.title != feed.title ||
          existing.siteUrl != feed.siteUrl ||
          existing.iconUrl != feed.iconUrl ||
          existing.description != feed.description ||
          existing.folderId != folderId;
      var localId = existing?.id;
      if (changed) {
        localId = await _feedLocalDs.upsert(
          FeedsCompanion.insert(
            title: feed.title,
            feedUrl: feed.feedUrl,
            siteUrl: Value(feed.siteUrl),
            iconUrl: Value(feed.iconUrl),
            description: Value(feed.description),
            folderId: Value(folderId),
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
          ),
          accountId: acctId,
        );
        if (existing == null) {
          added++;
        } else {
          updated++;
        }
      }
      await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
        accountId: acctId,
        localType: 'feed',
        localId: localId!,
        remoteId: feed.remoteId,
      ));
    }

    var removed = 0;
    if (removeMissing) {
      final remoteUrls = remoteFeeds.map((feed) => feed.feedUrl).toSet();
      final missing = localFeeds
          .where((feed) => !remoteUrls.contains(feed.feedUrl))
          .map((feed) => feed.id)
          .toList();
      if (missing.isNotEmpty) removed = await _feedLocalDs.deleteAll(missing);
    }
    return (added, updated, removed);
  }

  @override
  Future<SyncResult> fullSync() async {
    if (accountId == null) {
      throw StateError('accountId must be set before calling fullSync');
    }

    final startTime = DateTime.now();
    int newArticles = 0;
    int updatedArticles = 0;
    final errors = <String, String>{};
    final acctId = accountId!;
    
    _log.info('fullSync: starting for account $acctId');

    try {
      final now = DateTime.now();
      final (newFeeds, updatedFeeds, removedFeeds) = await _syncSubscriptions(
        acctId,
        now,
        removeMissing: false,
      );

      // 3. Sync articles
      final remoteArticles = await getArticles(limit: 1000);
      _log.info('fullSync: syncing ${remoteArticles.length} articles');

      for (final article in remoteArticles) {
        // `url` is the dedupe/unique key; an item without one would collide
        // with every other URL-less item, so skip it instead of inserting junk.
        if (article.url.isEmpty) continue;

        // Resolve feed remote ID to local feed ID
        final localFeedId = await _syncLocalDs.getLocalId(acctId, 'feed', 'feed/${article.feedRemoteId}');
        if (localFeedId == null) continue; // Skip if feed not found locally

        final existingArticle = await _articleLocalDs.getByUrl(article.url, accountId: acctId);

        if (existingArticle != null) {
          // Update read/starred state
          if (existingArticle.isRead != article.isRead || existingArticle.isStarred != article.isStarred) {
            await _articleLocalDs.upsert(FeedItemsCompanion(
              id: Value(existingArticle.id),
              feedId: Value(existingArticle.feedId),
              title: Value(existingArticle.title),
              url: Value(existingArticle.url),
              isRead: Value(article.isRead),
              isStarred: Value(article.isStarred),
              publishedAt: Value(existingArticle.publishedAt),
              fetchedAt: Value(existingArticle.fetchedAt),
              createdAt: Value(existingArticle.createdAt),
            ), accountId: acctId);
            updatedArticles++;
          }
        } else {
          // Insert new article
          final articleId = await _articleLocalDs.upsert(FeedItemsCompanion.insert(
            feedId: localFeedId,
            title: article.title,
            summary: Value(article.summary),
            content: Value(article.content),
            url: article.url,
            imageUrl: Value(article.imageUrl),
            audioUrl: Value(article.audioUrl),
            videoUrl: Value(article.videoUrl),
            audioDuration: Value(article.audioDuration),
            author: Value(article.author),
            publishedAt: article.publishedAt,
            fetchedAt: now,
            isRead: Value(article.isRead),
            isStarred: Value(article.isStarred),
            createdAt: now,
          ), accountId: acctId);
          newArticles++;

          // Save remote ID mapping
          await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
            accountId: acctId,
            localType: 'article',
            localId: articleId,
            remoteId: article.remoteId,
          ));
        }
      }

      updatedArticles += await _syncArticleStates(acctId, errors);

      // 5. Update feed unread counts
      final allFeeds = await _feedLocalDs.getAll(accountId: acctId);
      for (final feed in allFeeds) {
        final unreadCount = await _articleLocalDs.unreadCountForFeed(feed.id, accountId: acctId);
        await _feedLocalDs.updateUnreadCount(feed.id, unreadCount);
      }

      _log.info('fullSync: completed — newFeeds=$newFeeds, updatedFeeds=$updatedFeeds, newArticles=$newArticles, updatedArticles=$updatedArticles');
      return SyncResult(
        newFeeds: newFeeds,
        updatedFeeds: updatedFeeds,
        removedFeeds: removedFeeds,
        newArticles: newArticles,
        updatedArticles: updatedArticles,
        errors: errors,
        completedAt: DateTime.now(),
        duration: DateTime.now().difference(startTime),
      );
    } catch (e) {
      _log.error('fullSync: failed', error: e);
      errors['full_sync'] = e.toString();
      return SyncResult(
        errors: errors,
        completedAt: DateTime.now(),
        duration: DateTime.now().difference(startTime),
      );
    }
  }

  @override
  Future<SyncResult> incrementalSync({DateTime? since}) async {
    if (accountId == null) {
      throw StateError('accountId must be set before calling incrementalSync');
    }

    final startTime = DateTime.now();
    int newArticles = 0;
    int updatedArticles = 0;
    final errors = <String, String>{};
    final acctId = accountId!;
    
    _log.info('incrementalSync: starting for account $acctId, since=$since');

    try {
      final now = DateTime.now();
      final (newFeeds, updatedFeeds, removedFeeds) = await _syncSubscriptions(
        acctId,
        now,
        removeMissing: true,
      );

      // 2. Fetch new articles since last sync
      final remoteArticles = await getArticles(since: since, limit: 1000);
      _log.info('incrementalSync: syncing ${remoteArticles.length} new articles');

      for (final article in remoteArticles) {
        if (article.url.isEmpty) continue;

        final localFeedId = await _syncLocalDs.getLocalId(acctId, 'feed', 'feed/${article.feedRemoteId}');
        if (localFeedId == null) continue;

        final existingArticle = await _articleLocalDs.getByUrl(article.url, accountId: acctId);

        if (existingArticle != null) {
          // Update state
          if (existingArticle.isRead != article.isRead || existingArticle.isStarred != article.isStarred) {
            await _articleLocalDs.upsert(FeedItemsCompanion(
              id: Value(existingArticle.id),
              feedId: Value(existingArticle.feedId),
              title: Value(existingArticle.title),
              url: Value(existingArticle.url),
              isRead: Value(article.isRead),
              isStarred: Value(article.isStarred),
              publishedAt: Value(existingArticle.publishedAt),
              fetchedAt: Value(existingArticle.fetchedAt),
              createdAt: Value(existingArticle.createdAt),
            ), accountId: acctId);
            updatedArticles++;
          }
        } else {
          final articleId = await _articleLocalDs.upsert(FeedItemsCompanion.insert(
            feedId: localFeedId,
            title: article.title,
            summary: Value(article.summary),
            content: Value(article.content),
            url: article.url,
            imageUrl: Value(article.imageUrl),
            audioUrl: Value(article.audioUrl),
            videoUrl: Value(article.videoUrl),
            audioDuration: Value(article.audioDuration),
            author: Value(article.author),
            publishedAt: article.publishedAt,
            fetchedAt: now,
            isRead: Value(article.isRead),
            isStarred: Value(article.isStarred),
            createdAt: now,
          ), accountId: acctId);
          newArticles++;

          await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
            accountId: acctId,
            localType: 'article',
            localId: articleId,
            remoteId: article.remoteId,
          ));
        }
      }

      updatedArticles += await _syncArticleStates(acctId, errors);

      // Update feed unread counts
      final allFeeds = await _feedLocalDs.getAll(accountId: acctId);
      for (final feed in allFeeds) {
        final unreadCount = await _articleLocalDs.unreadCountForFeed(feed.id, accountId: acctId);
        await _feedLocalDs.updateUnreadCount(feed.id, unreadCount);
      }

      _log.info('incrementalSync: completed — newFeeds=$newFeeds, removedFeeds=$removedFeeds, newArticles=$newArticles, updatedArticles=$updatedArticles');
      return SyncResult(
        newFeeds: newFeeds,
        updatedFeeds: updatedFeeds,
        removedFeeds: removedFeeds,
        newArticles: newArticles,
        updatedArticles: updatedArticles,
        errors: errors,
        completedAt: DateTime.now(),
        duration: DateTime.now().difference(startTime),
      );
    } catch (e) {
      _log.error('incrementalSync: failed', error: e);
      errors['incremental_sync'] = e.toString();
      return SyncResult(
        errors: errors,
        completedAt: DateTime.now(),
        duration: DateTime.now().difference(startTime),
      );
    }
  }

  // ─── Conversion Helpers ─────────────────────────────────────────────

  Future<int> _syncArticleStates(int accountId, Map<String, String> errors) async {
    var updated = 0;
    try {
      final unread = (await getUnreadArticleIds()).map(_normalizeItemId).toSet();
      final starred = (await getStarredArticleIds()).map(_normalizeItemId).toSet();
      final db = AppDatabase.instance;
      final articles = db.feedItems;
      final mappings = db.remoteIdMappings;
      final query = db.selectOnly(articles).join([
        innerJoin(mappings, mappings.localId.equalsExp(articles.id)),
      ])
        ..addColumns([
          articles.id,
          articles.isRead,
          articles.isStarred,
          mappings.remoteId,
        ])
        ..where(articles.accountId.equals(accountId) &
            mappings.accountId.equals(accountId) &
            mappings.localType.equals('article'));
      for (final row in await query.get()) {
        final id = _normalizeItemId(row.read(mappings.remoteId)!);
        final isRead = !unread.contains(id);
        final isStarred = starred.contains(id);
        if (row.read(articles.isRead) == isRead &&
            row.read(articles.isStarred) == isStarred) {
          continue;
        }
        final localId = row.read(articles.id)!;
        await (db.update(articles)..where((t) => t.id.equals(localId))).write(
          FeedItemsCompanion(isRead: Value(isRead), isStarred: Value(isStarred)),
        );
        updated++;
      }
    } catch (e) {
      errors['sync_state'] = e.toString();
    }
    return updated;
  }

  String _normalizeItemId(String id) {
    const prefix = 'tag:google.com,2005:reader/item/';
    if (!id.startsWith(prefix)) return id;
    return BigInt.tryParse(id.substring(prefix.length), radix: 16)?.toString() ??
        id;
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
    final name = tag.id.split('/').last;
    return SyncFolder(
      remoteId: _convertLabelToFolderId(tag.id),
      name: name,
    );
  }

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

    // Extract image URL from content
    String? imageUrl;
    if (item.content?.content != null) {
      // Simple regex to find first image URL
      final imgRegex = RegExp(r'<img[^>]+src="([^"]+)"');
      final imageMatch = imgRegex.firstMatch(item.content!.content ?? '');
      if (imageMatch != null) {
        imageUrl = imageMatch.group(1);
      }
    }

    // Extract audio enclosure
    String? audioUrl;
    int? audioDuration;
    if (item.enclosure != null && item.enclosure!.isNotEmpty) {
      final enclosure = item.enclosure!.first;
      if (enclosure.type?.contains('audio') == true) {
        audioUrl = enclosure.href;
        audioDuration = null; // GReaderEnclosure doesn't have length field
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
      audioDuration: audioDuration,
    );
  }

  // ─── ID Conversion Helpers ───────────────────────────────────────────

  String _convertFeedIdToStreamId(String feedId) {
    return feedId.startsWith('feed/') ? feedId : 'feed/$feedId';
  }

  String _convertFolderIdToLabel(String folderId) {
    // Folder ID format: folder/FolderName
    // Label format: user/-/label/FolderName
    final folderName = folderId.startsWith('folder/') ? folderId.substring(7) : folderId;
    return 'user/-/label/$folderName';
  }

  String _convertLabelToFolderId(String label) {
    // Label format: user/-/label/FolderName
    // Folder ID format: folder/FolderName
    if (label.startsWith('user/-/label/')) {
      final folderName = label.substring(14);
      return 'folder/$folderName';
    }
    return label;
  }

  String _convertFolderIdToTagId(String folderId) {
    // Folder ID format: folder/FolderName
    // Tag ID format: user/-/label/FolderName
    return _convertFolderIdToLabel(folderId);
  }
}
