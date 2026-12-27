import 'package:dio/dio.dart';

import '../../datasources/remote/feedbin_remote_ds.dart';
import 'sync_models.dart';
import 'sync_service.dart';

typedef FeedbinSyncArticles = ({
  List<SyncArticle> articles,
  Set<String> unread,
  Set<String> starred,
});

/// Feedbin sync service implementation.
///
/// Implements the [SyncService] interface for Feedbin's REST API v2.
/// Uses HTTP Basic Authentication (email + password) and converts
/// Feedbin data models to the generic Sync DTOs.
class FeedbinSyncService implements SyncService {
  /// Remote data source for Feedbin API calls.
  final FeedbinRemoteDataSource _remoteDataSource;

  /// Current credentials.
  SyncCredentials? _credentials;

  /// Cached subscriptions (feed ID -> subscription).
  final Map<String, FeedbinSubscription> _subscriptionsCache = {};

  /// Cached taggings (tagging ID -> tagging).
  final Map<String, FeedbinTagging> _taggingsCache = {};

  /// Creates a new FeedbinSyncService instance.
  FeedbinSyncService({
    FeedbinRemoteDataSource? remoteDataSource,
  }) : _remoteDataSource = remoteDataSource ?? FeedbinRemoteDataSource();

  // ─── Service Identity ────────────────────────────────────────────────────

  @override
  SyncServiceType get serviceType => SyncServiceType.feedbin;

  @override
  String get serviceName => 'Feedbin';

  @override
  String get serviceIcon => 'feedbin';

  // ─── Authentication ──────────────────────────────────────────────────────

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    if (!credentials.isBasicAuth) {
      return false;
    }

    _credentials = credentials;
    _remoteDataSource.setCredentials(
      credentials.username!,
      credentials.password!,
    );

    try {
      // Validate credentials by fetching subscriptions
      await _remoteDataSource.getSubscriptions();
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        _remoteDataSource.clearCredentials();
        _credentials = null;
        return false;
      }
      rethrow;
    }
  }

  @override
  Future<void> logout() async {
    _remoteDataSource.clearCredentials();
    _credentials = null;
    _subscriptionsCache.clear();
    _taggingsCache.clear();
  }

  @override
  bool get isAuthenticated => _credentials != null && _credentials!.isBasicAuth;

  bool matchesLogin(String? username) =>
      username != null && _credentials?.username == username;

  @override
  Future<bool> validateCredentials() async {
    if (!isAuthenticated) {
      return false;
    }

    try {
      await _remoteDataSource.getSubscriptions();
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await logout();
        return false;
      }
      rethrow;
    }
  }

  // ─── Subscription Management ─────────────────────────────────────────────

  @override
  Future<List<SyncFeed>> getFeeds() async {
    final subscriptions = await _remoteDataSource.getSubscriptions();
    
    // Update cache
    _subscriptionsCache.clear();
    for (final sub in subscriptions) {
      _subscriptionsCache[sub.feedId] = sub;
    }

    // Get taggings to determine folder assignments
    final taggings = await _remoteDataSource.getTaggings();
    _taggingsCache.clear();
    for (final tagging in taggings) {
      _taggingsCache[tagging.id] = tagging;
    }

    // Build feed ID to folder ID mapping
    final feedIdToFolderId = <String, String>{};
    for (final tagging in taggings) {
      feedIdToFolderId[tagging.feedId] = tagging.name;
    }

    // Convert to SyncFeed
    return subscriptions.map((sub) {
      return SyncFeed(
        remoteId: sub.feedId,
        title: sub.title,
        feedUrl: sub.feedUrl,
        siteUrl: sub.siteUrl,
        iconUrl: sub.iconUrl,
        folderId: feedIdToFolderId[sub.feedId],
        description: null,
      );
    }).toList();
  }

  @override
  Future<SyncFeed> addFeed(String feedUrl, {String? title, String? folderId}) async {
    final subscription = await _remoteDataSource.createSubscription(
      feedUrl: feedUrl,
      title: title,
    );

    // If folderId is provided, create a tagging
    if (folderId != null) {
      try {
        final feedId = int.tryParse(subscription.feedId);
        if (feedId != null) {
          await _remoteDataSource.createTagging(
            name: folderId,
            feedId: feedId,
          );
        }
      } catch (e) {
        // Ignore tagging errors, feed is still created
      }
    }

    return SyncFeed(
      remoteId: subscription.feedId,
      title: subscription.title,
      feedUrl: subscription.feedUrl,
      siteUrl: subscription.siteUrl,
      iconUrl: subscription.iconUrl,
      folderId: folderId,
    );
  }

  static int _numericId(String raw) {
    final id = int.tryParse(raw);
    if (id == null || id <= 0 || id.toString() != raw) {
      throw const FormatException('Invalid Feedbin ID');
    }
    return id;
  }

  // Feed and subscription IDs are different namespaces and can overlap.
  Future<Map<String, String>> _subscriptionIds() async {
    final byFeed = <String, String>{};
    final ids = <String>{};
    for (final sub in await _remoteDataSource.getSubscriptions()) {
      _numericId(sub.feedId);
      _numericId(sub.id);
      if (byFeed.containsKey(sub.feedId) || !ids.add(sub.id)) {
        throw StateError('Ambiguous Feedbin subscription');
      }
      byFeed[sub.feedId] = sub.id;
    }
    return byFeed;
  }

  Future<String> _subscriptionId(String feedId) async {
    _numericId(feedId);
    return (await _subscriptionIds())[feedId] ??
        (throw StateError('Missing Feedbin subscription'));
  }

  // A previous DELETE may have succeeded before its response was lost.
  Future<void> retryRemoveFeeds(List<String> feedIds) async {
    if (feedIds.isEmpty) throw const FormatException('Missing Feedbin ID');
    for (final feedId in feedIds) {
      _numericId(feedId);
    }
    final byFeed = await _subscriptionIds();
    for (final feedId in feedIds.toSet()) {
      final id = byFeed[feedId];
      if (id != null) await _remoteDataSource.deleteSubscription(id);
    }
  }

  @override
  Future<void> removeFeed(String feedRemoteId) async {
    final id = await _subscriptionId(feedRemoteId);
    await _remoteDataSource.deleteSubscription(id);
  }

  @override
  Future<void> renameFeed(String feedRemoteId, String newTitle) async {
    await _remoteDataSource.updateSubscription(
      subscriptionId: await _subscriptionId(feedRemoteId),
      title: newTitle,
    );
  }

  @override
  Future<void> moveFeed(String feedRemoteId, String? folderId) async {
    final feedId = _numericId(feedRemoteId);
    if (folderId != null && folderId.trim().isEmpty) {
      throw ArgumentError('Empty Feedbin folder name');
    }
    final taggings = await _remoteDataSource.getTaggings();
    final current = taggings.where((t) => t.feedId == feedRemoteId).toList();
    for (final tag in current) {
      _numericId(tag.id);
      if (taggings.where((t) => t.id == tag.id).length != 1) {
        throw StateError('Ambiguous Feedbin tagging');
      }
    }
    if (folderId != null && !current.any((t) => t.name == folderId)) {
      final added = await _remoteDataSource.createTagging(
        name: folderId,
        feedId: feedId,
      );
      _numericId(added.id);
      if (added.feedId != feedRemoteId || added.name != folderId ||
          taggings.any((t) => t.id == added.id)) {
        throw StateError('Unconfirmed Feedbin tagging');
      }
    }
    for (final tag in current) {
      if (tag.name != folderId) await _remoteDataSource.deleteTagging(tag.id);
    }
  }

  // ─── Folder/Category Management ────────────────────────────────────────

  @override
  Future<List<SyncFolder>> getFolders() async {
    final taggings = await _remoteDataSource.getTaggings();
    
    // Extract unique folder names
    final folderNames = taggings.map((t) => t.name).toSet();
    
    // Convert to SyncFolder
    return folderNames.map((name) {
      return SyncFolder(
        remoteId: name, // Feedbin uses folder names as IDs
        name: name,
      );
    }).toList();
  }

  @override
  Future<SyncFolder> createFolder(String name) async {
    // In Feedbin, folders are created implicitly by creating a tagging
    // We'll return a SyncFolder with the name as the ID
    return SyncFolder(
      remoteId: name,
      name: name,
    );
  }

  @override
  Future<void> deleteFolder(String folderRemoteId) async {
    // Delete all taggings with this folder name
    final taggings = await _remoteDataSource.getTaggings();
    for (final tagging in taggings) {
      if (tagging.name == folderRemoteId) {
        try {
          await _remoteDataSource.deleteTagging(tagging.id);
        } catch (e) {
          // Ignore tagging deletion errors
        }
      }
    }
  }

  @override
  Future<void> renameFolder(String folderRemoteId, String newName) async {
    // Update all taggings with the old folder name to the new name
    final taggings = await _remoteDataSource.getTaggings();
    for (final tagging in taggings) {
      if (tagging.name == folderRemoteId) {
        try {
          await _remoteDataSource.updateTagging(
            taggingId: tagging.id,
            name: newName,
          );
        } catch (e) {
          // Ignore tagging update errors
        }
      }
    }
  }

  // ─── Article Retrieval ─────────────────────────────────────────────────

  @override
  Future<List<SyncArticle>> getArticles({DateTime? since, int? limit}) async {
    final page = await _remoteDataSource.getEntries(since: since, perPage: limit);
    return (await _withState(page.entries)).articles;
  }

  Future<FeedbinSyncArticles> getSyncArticles({DateTime? since}) async {
    const pageSize = 100;
    final entries = <String, FeedbinEntry>{};
    var page = 1;
    while (true) {
      final response = await _remoteDataSource.getEntries(
        page: page,
        since: since,
        perPage: pageSize,
      );
      final previousCount = entries.length;
      for (final entry in response.entries) {
        entries[entry.id] = entry;
      }
      final next = response.nextPage;
      if (entries.length == previousCount &&
          (next != null || response.entries.isNotEmpty)) {
        throw StateError('Repeated Feedbin entries page');
      }
      if (next == null && response.entries.length < pageSize) break;
      page = next ?? page + 1;
    }
    return _withState(entries.values);
  }

  Future<FeedbinSyncArticles> _withState(Iterable<FeedbinEntry> entries) async {
    final unread = (await _remoteDataSource.getUnreadEntries()).toSet();
    final starred = (await _remoteDataSource.getStarredEntries()).toSet();
    final articles = entries.map((entry) {
      return SyncArticle(
        remoteId: entry.id,
        feedRemoteId: entry.feedId,
        title: entry.title,
        summary: entry.summary,
        content: entry.content,
        url: entry.url,
        author: entry.author,
        publishedAt: entry.publishedAt,
        isRead: !unread.contains(entry.id),
        isStarred: starred.contains(entry.id),
        imageUrl: entry.imageUrl,
        audioUrl: null,
        videoUrl: null,
        audioDuration: null,
      );
    }).toList();
    return (articles: articles, unread: unread, starred: starred);
  }

  @override
  Future<List<String>> getUnreadArticleIds() async {
    return await _remoteDataSource.getUnreadEntries();
  }

  @override
  Future<List<String>> getStarredArticleIds() async {
    return await _remoteDataSource.getStarredEntries();
  }

  // ─── Article State Management ───────────────────────────────────────────

  @override
  Future<void> markAsRead(List<String> articleRemoteIds) async {
    if (articleRemoteIds.isEmpty) return;
    await _remoteDataSource.markAsRead(articleRemoteIds);
  }

  @override
  Future<void> markAsUnread(List<String> articleRemoteIds) async {
    if (articleRemoteIds.isEmpty) return;
    await _remoteDataSource.markAsUnread(articleRemoteIds);
  }

  @override
  Future<void> markAsStarred(List<String> articleRemoteIds) async {
    if (articleRemoteIds.isEmpty) return;
    await _remoteDataSource.starEntries(articleRemoteIds);
  }

  @override
  Future<void> markAsUnstarred(List<String> articleRemoteIds) async {
    if (articleRemoteIds.isEmpty) return;
    await _remoteDataSource.unstarEntries(articleRemoteIds);
  }

  @override
  Future<void> markFeedAsRead(String feedRemoteId) async {
    // Get all entries for this feed
    final entriesResponse = await _remoteDataSource.getEntries();
    final feedEntryIds = entriesResponse.entries
        .where((e) => e.feedId == feedRemoteId)
        .map((e) => e.id)
        .toList();

    // Mark them as read
    if (feedEntryIds.isNotEmpty) {
      await _remoteDataSource.markAsRead(feedEntryIds);
    }
  }

  // ─── Sync Operations ────────────────────────────────────────────────────

  @override
  Future<SyncResult> fullSync() async {
    final startTime = DateTime.now();
    final errors = <String, String>{};

    int newFeeds = 0;
    int updatedFeeds = 0;
    int newArticles = 0;
    int updatedArticles = 0;

    try {
      // Get subscriptions
      final subscriptions = await _remoteDataSource.getSubscriptions();
      newFeeds = subscriptions.length;

      // Get entries
      final entriesResponse = await _remoteDataSource.getEntries();
      newArticles = entriesResponse.entries.length;

      // Get unread and starred state
      await _remoteDataSource.getUnreadEntries();
      await _remoteDataSource.getStarredEntries();

    } on DioException catch (e) {
      errors['full_sync'] = e.message ?? 'Unknown error';
    } catch (e) {
      errors['full_sync'] = e.toString();
    }

    final duration = DateTime.now().difference(startTime);

    return SyncResult(
      newFeeds: newFeeds,
      updatedFeeds: updatedFeeds,
      removedFeeds: 0,
      newArticles: newArticles,
      updatedArticles: updatedArticles,
      removedArticles: 0,
      errors: errors,
      completedAt: DateTime.now(),
      duration: duration,
    );
  }

  @override
  Future<SyncResult> incrementalSync({DateTime? since}) async {
    final startTime = DateTime.now();
    final errors = <String, String>{};

    int newArticles = 0;
    int updatedArticles = 0;

    try {
      // Get entries since the last sync
      final entriesResponse = await _remoteDataSource.getEntries(since: since);
      newArticles = entriesResponse.entries.length;

      // Get updated unread and starred state
      await _remoteDataSource.getUnreadEntries();
      await _remoteDataSource.getStarredEntries();

      // Note: Feedbin doesn't provide incremental subscription updates
      // We would need to compare with local state to determine changes

    } on DioException catch (e) {
      errors['incremental_sync'] = e.message ?? 'Unknown error';
    } catch (e) {
      errors['incremental_sync'] = e.toString();
    }

    final duration = DateTime.now().difference(startTime);

    return SyncResult(
      newFeeds: 0,
      updatedFeeds: 0,
      removedFeeds: 0,
      newArticles: newArticles,
      updatedArticles: updatedArticles,
      removedArticles: 0,
      errors: errors,
      completedAt: DateTime.now(),
      duration: duration,
    );
  }
}
