import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/opml_parser.dart';
import '../../datasources/local/sync_local_ds.dart';
import '../../datasources/remote/rss_remote_ds.dart';
import '../../repositories/feed_repository.dart';
import '../../repositories/article_repository.dart';
import 'sync_engine.dart';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'sync_service.dart';
import 'sync_service_registry.dart';

/// Bridge layer that coordinates local database operations with remote sync.
///
/// State changes and unsubscribes use the account's retry queue. Subscription
/// creation waits for the remote mapping or a durable queued operation.
class SyncBridge {
  static const _log = AppLogger('SyncBridge');

  final FeedRepository _feedRepo;
  final ArticleRepository _articleRepo;
  final SyncLocalDataSource _syncLocalDs;
  final SyncEngine _syncEngine;
  final SyncServiceRegistry _registry;
  final SyncQueue _syncQueue;

  SyncBridge({
    required FeedRepository feedRepo,
    required ArticleRepository articleRepo,
    required SyncLocalDataSource syncLocalDs,
    required SyncEngine syncEngine,
    required SyncServiceRegistry registry,
    required SyncQueue syncQueue,
  })  : _feedRepo = feedRepo,
        _articleRepo = articleRepo,
        _syncLocalDs = syncLocalDs,
        _syncEngine = syncEngine,
        _registry = registry,
        _syncQueue = syncQueue;

  /// Gets the active sync service, or null if none is active.
  SyncService? get _activeService => _registry.activeService;

  /// Gets the active account ID, or null if none is active.
  Future<int?> _getActiveAccountId() async {
    final account = await _syncLocalDs.getActiveAccount();
    return account?.id;
  }

  /// Gets the remote ID for a local entity.
  Future<String?> _getRemoteId(int accountId, String localType, int localId) {
    return _syncLocalDs.getRemoteId(accountId, localType, localId);
  }

  // ─── Feed Operations ──────────────────────────────────────

  /// Adds a feed locally and syncs to remote service.
  ///
  /// Returns the locally saved [Feed].
  Future<Feed> addFeedWithSync(String feedUrl,
      {int? accountId, FeedParseResult? parsed}) async {
    final activeAccountId = accountId ?? await _getActiveAccountId();
    final feed = await _feedRepo.addFeed(feedUrl,
        accountId: activeAccountId, parsed: parsed);
    if (activeAccountId == null) return feed;
    try {
      final service = await _serviceFor(activeAccountId);
      if (service == null) throw StateError('Sync unavailable');
      final remote = await service.addFeed(feedUrl, title: feed.title);
      await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
        accountId: activeAccountId,
        localType: 'feed',
        localId: feed.id,
        remoteId: remote.remoteId,
      ));
    } catch (_) {
      await _syncQueue
          .enqueue(activeAccountId, SyncQueueAction.addFeed, [feedUrl]);
    }
    return feed;
  }

  /// A file import must not queue an ambiguous remote success for replay.
  Future<int> importOpmlWithSync(Iterable<FlatOpmlFeed> entries,
      {required int accountId, required bool Function() isCurrent}) async {
    final service = await _requireService(accountId);
    final account = await _syncLocalDs.getActiveAccount();
    bool active() => isCurrent() && identical(service, _activeService);
    if (!active() ||
        account == null ||
        account.id != accountId ||
        account.serviceType != service.serviceType.index ||
        service.serviceType == SyncServiceType.local ||
        !service.isAuthenticated) {
      return 0;
    }

    // A previous attempt may have subscribed remotely before its local commit
    // failed. Leave existing remote subscriptions to the normal sync.
    final subscribed = {
      for (final f in await service.getFeeds())
        Uri.tryParse(f.feedUrl.trim())?.removeFragment(),
    };
    if (!active()) return 0;
    final folders = <String, String>{
      if (entries.any((e) => e.folderName != null))
        for (final folder in await service.getFolders())
          folder.name: folder.remoteId,
    };
    var imported = 0;
    for (final entry in entries) {
      if (!active()) break;
      if (!subscribed.add(Uri.parse(entry.feedUrl))) continue;
      try {
        if (await _feedRepo.isSubscribed(entry.feedUrl, accountId: accountId)) {
          continue;
        }
        if (!active()) break;
        var name = entry.folderName;
        String? folderId;
        if (name != null) {
          folderId = folders[name] ??= switch (service.serviceType) {
            SyncServiceType.reader || SyncServiceType.freshRss => 'folder/$name',
            _ => (await service.createFolder(name)).remoteId,
          };
          if (folderId.isEmpty) continue;
        }
        if (await _getActiveAccountId() != accountId || !active()) break;
        final remote = await service.addFeed(entry.feedUrl,
            title: entry.title, folderId: folderId);
        if (!active()) break;
        // Reader servers may assign a mandatory default folder to root feeds.
        if (folderId == null &&
            (service.serviceType == SyncServiceType.freshRss ||
                service.serviceType == SyncServiceType.reader) &&
            remote.folderId?.startsWith('folder/') == true &&
            remote.folderId!.length > 7) {
          folderId = remote.folderId;
          name = folderId!.substring(7);
        }
        if (remote.remoteId.trim().isEmpty || remote.folderId != folderId) {
          continue;
        }
        // Feedbin can accept a subscription but fail to create its tagging.
        if (folderId != null && service.serviceType == SyncServiceType.feedbin) {
          final confirmed = await service.getFeeds();
          if (!confirmed.any((f) =>
              f.remoteId == remote.remoteId && f.folderId == folderId)) {
            continue;
          }
        }
        if (!active()) break;
        await _saveOpmlSubscription(accountId, remote, name, active);
        imported++;
      } catch (_) {
        // Report only committed mappings, and continue with the next feed.
      }
    }
    return imported;
  }

  Future<void> _saveOpmlSubscription(int owner, SyncFeed remote,
      String? folderName, bool Function() active) async {
    final db = AppDatabase.instance;
    await db.transaction(() async {
      if (await _getActiveAccountId() != owner || !active()) {
        throw StateError('Account changed');
      }
      if (await _feedRepo.isSubscribed(remote.feedUrl, accountId: owner) ||
          await _syncLocalDs.getLocalId(owner, 'feed', remote.remoteId) != null) {
        throw StateError('Subscription already synced');
      }
      final now = DateTime.now();
      int? folderId;
      if (folderName != null) {
        folderId = await _mappedFolder(owner, folderName, remote.folderId!);
      }
      final id = await db.into(db.feeds).insert(FeedsCompanion.insert(
          accountId: Value(owner),
          feedUrl: remote.feedUrl,
          title: remote.title,
          siteUrl: Value(remote.siteUrl),
          iconUrl: Value(remote.iconUrl),
          description: Value(remote.description),
          folderId: Value(folderId),
          createdAt: now,
          updatedAt: now));
      await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
          accountId: owner,
          localType: 'feed',
          localId: id,
          remoteId: remote.remoteId));
      if (!active()) throw StateError('Account changed');
    });
  }

  Future<SyncService?> _serviceFor(int accountId) async {
    if (_activeService == null && !await _syncEngine.ensureActiveService()) {
      return null;
    }
    if (await _getActiveAccountId() != accountId) return null;
    return _activeService;
  }

  /// Resolve the mapping before removing any local data. A cold start or
  /// offline session must keep the unsubscribe queued for the owning account.
  Future<void> removeFeedWithSync(int feedId, {int? accountId}) async {
    final owner = accountId ?? await _getActiveAccountId();
    if (owner != null) {
      var remoteId = await _getRemoteId(owner, 'feed', feedId);
      if (remoteId == null) {
        final account = await _syncLocalDs.getAccountById(owner);
        if (account?.serviceType == SyncServiceType.reader.index) {
          final feed = await _feedRepo.getFeedById(feedId, accountId: owner);
          remoteId = feed?.feedUrl;
        }
      }
      if (remoteId == null) throw StateError('Missing subscription mapping');
      await _syncEngine.pushStateChange(SyncQueueAction.removeFeed, [remoteId],
          accountId: owner);
    }
    await _articleRepo.deleteArticlesByFeed(feedId);
    await _feedRepo.deleteFeed(feedId);
  }

  Future<SyncService> _requireService(int owner) async {
    final service = await _serviceFor(owner);
    if (service == null) throw StateError('Sync unavailable');
    return service;
  }

  Future<void> renameFeedWithSync(int feedId, String newTitle,
      {int? accountId}) async {
    final owner = accountId ?? await _getActiveAccountId();
    if (owner != null) {
      final remoteId = await _getRemoteId(owner, 'feed', feedId);
      if (remoteId != null) {
        await (await _requireService(owner)).renameFeed(remoteId, newTitle);
      }
    }
    await _feedRepo.renameFeed(feedId, newTitle, accountId: owner);
  }

  Future<void> moveFeedWithSync(int feedId, int? folderId,
      {int? accountId}) async {
    final owner = accountId ?? await _getActiveAccountId();
    if (owner != null) {
      final feed = await _getRemoteId(owner, 'feed', feedId);
      if (feed == null) throw StateError('Subscription has not synced yet');
      final service = await _requireService(owner);
      final reader = service.serviceType == SyncServiceType.reader ||
          service.serviceType == SyncServiceType.freshRss;
      String? target;
      if (folderId != null) {
        target = await _getRemoteId(owner, 'folder', folderId);
        if (target == null && reader) {
          final db = AppDatabase.instance;
          final localFolderId = folderId;
          final folder = await (db.select(db.folders)
                ..where((f) =>
                    f.id.equals(localFolderId) & f.accountId.equals(owner)))
              .getSingle();
          target = 'folder/${folder.name}';
        }
        if (target == null) throw StateError('Folder has not synced yet');
      }
      await service.moveFeed(feed, target);
      if (folderId != null && reader) {
        await _mapFolder(owner, folderId, target!);
      } else if (folderId == null &&
          service.serviceType == SyncServiceType.freshRss) {
        // FreshRSS assigns its default category when the last label is removed.
        final assigned = (await service.getFeeds())
            .singleWhere((f) => f.remoteId == feed)
            .folderId;
        if (assigned != null) {
          if (!assigned.startsWith('folder/') || assigned.length <= 7) {
            throw StateError('Unknown default category');
          }
          folderId = await _mappedFolder(owner, assigned.substring(7), assigned);
        }
      }
    }
    await _feedRepo.moveFeedToFolder(feedId, folderId, accountId: owner);
  }

  Future<int> _mappedFolder(int owner, String name, String remoteId) async {
    final db = AppDatabase.instance;
    return db.transaction(() async {
      final folder = await (db.select(db.folders)
            ..where((f) => f.name.equals(name) & f.accountId.equals(owner)))
          .getSingleOrNull();
      final now = DateTime.now();
      final id = folder?.id ??
          await db.into(db.folders).insert(FoldersCompanion.insert(
              accountId: Value(owner),
              name: name,
              createdAt: now,
              updatedAt: now));
      await _mapFolder(owner, id, remoteId);
      return id;
    });
  }

  Future<void> _mapFolder(int owner, int id, String remoteId) async {
    await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
      accountId: owner,
      localType: 'folder',
      localId: id,
      remoteId: remoteId,
    ));
  }

  // ─── Folder Operations ────────────────────────────────────

  /// Creates a folder locally and syncs to remote service.
  ///
  /// Returns the locally created [Folder].
  Future<Folder> createFolderWithSync(String name, {int? accountId}) async {
    final db = AppDatabase.instance;
    final activeAccountId = accountId ?? await _getActiveAccountId();

    // 1. Create locally
    final folderId = await db.into(db.folders).insert(
          FoldersCompanion.insert(
            name: name,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ).copyWith(accountId: Value(activeAccountId)),
        );
    final folder = await (db.select(db.folders)
          ..where((t) => t.id.equals(folderId)))
        .getSingle();

    // Reader creates a label when the first subscription is moved into it.
    final service = _activeService;
    if (service != null &&
        activeAccountId != null &&
        service.serviceType != SyncServiceType.reader &&
        service.serviceType != SyncServiceType.freshRss) {
      _pushRemoteAsync(() async {
        try {
          final syncFolder = await service.createFolder(name);
          await _syncLocalDs.upsertMapping(RemoteIdMappingsCompanion.insert(
            accountId: activeAccountId,
            localType: 'folder',
            localId: folderId,
            remoteId: syncFolder.remoteId,
          ));
          _log.info(
              'createFolderWithSync: remote push succeeded for folder $folderId');
        } catch (e) {
          _log.error('createFolderWithSync: remote push failed', error: e);
        }
      });
    }

    return folder;
  }

  /// Deletes a folder locally and syncs to remote service.
  Future<void> deleteFolderWithSync(int folderId, {int? accountId}) async {
    final db = AppDatabase.instance;
    final owner = accountId ?? await _getActiveAccountId();
    if (owner != null) {
      final remoteId = await _getRemoteId(owner, 'folder', folderId);
      if (remoteId != null) {
        await (await _requireService(owner)).deleteFolder(remoteId);
      }
    }
    await db.transaction(() async {
      await (db.update(db.feeds)
            ..where((f) =>
                f.folderId.equals(folderId) &
                f.accountId.equalsNullable(owner)))
          .write(const FeedsCompanion(folderId: Value(null)));
      await (db.delete(db.folders)
            ..where((f) =>
                f.id.equals(folderId) & f.accountId.equalsNullable(owner)))
          .go();
    });
  }

  /// Renames a folder locally and syncs to remote service.
  Future<void> renameFolderWithSync(int folderId, String newName,
      {int? accountId}) async {
    final db = AppDatabase.instance;
    final owner = accountId ?? await _getActiveAccountId();
    var remap = false;
    if (owner != null) {
      final remoteId = await _getRemoteId(owner, 'folder', folderId);
      if (remoteId != null) {
        final service = await _requireService(owner);
        await service.renameFolder(remoteId, newName);
        remap = service.serviceType == SyncServiceType.reader ||
            service.serviceType == SyncServiceType.freshRss;
      }
    }
    await db.transaction(() async {
      final updated = await (db.update(db.folders)
            ..where((t) =>
                t.id.equals(folderId) & t.accountId.equalsNullable(owner)))
          .write(FoldersCompanion(
              name: Value(newName), updatedAt: Value(DateTime.now())));
      if (updated == 1 && remap) {
        await _mapFolder(owner!, folderId, 'folder/$newName');
      }
    });
  }

  // ─── Article State Operations ─────────────────────────────

  /// Marks articles as read locally and syncs to remote service.
  Future<void> markAsReadWithSync(List<int> articleIds,
      {int? accountId}) async {
    _log.info(
        'markAsReadWithSync: marking ${articleIds.length} articles as read');
    final activeAccountId = accountId ?? await _getActiveAccountId();

    // 1. Mark as read locally
    await _articleRepo.markMultipleAsRead(articleIds);

    // 2. Push to remote
    // 不再要求内存里有服务实例：冷启动 / 离线时由 SyncEngine 先入队，
    // 等下次同步（启动、回前台、定时、网络恢复）补推。
    if (activeAccountId != null) {
      final remoteIds =
          await _resolveRemoteIds(activeAccountId, 'article', articleIds);
      if (remoteIds.isNotEmpty) {
        await _syncEngine.pushStateChange(SyncQueueAction.markRead, remoteIds,
            accountId: activeAccountId);
      }
    }
  }

  /// Marks articles as unread locally and syncs to remote service.
  Future<void> markAsUnreadWithSync(List<int> articleIds,
      {int? accountId}) async {
    _log.info(
        'markAsUnreadWithSync: marking ${articleIds.length} articles as unread');
    final activeAccountId = accountId ?? await _getActiveAccountId();

    // 1. Mark as unread locally
    await _articleRepo.markMultipleAsUnread(articleIds);

    // 2. Push to remote
    if (activeAccountId != null) {
      final remoteIds =
          await _resolveRemoteIds(activeAccountId, 'article', articleIds);
      if (remoteIds.isNotEmpty) {
        await _syncEngine.pushStateChange(SyncQueueAction.markUnread, remoteIds,
            accountId: activeAccountId);
      }
    }
  }

  /// Marks articles as starred locally and syncs to remote service.
  Future<void> markAsStarredWithSync(List<int> articleIds,
      {int? accountId}) async {
    _log.info(
        'markAsStarredWithSync: marking ${articleIds.length} articles as starred');
    final activeAccountId = accountId ?? await _getActiveAccountId();

    // 1. Mark as starred locally
    for (final id in articleIds) {
      await _articleRepo.markAsStarred(id);
    }

    // 2. Push to remote
    if (activeAccountId != null) {
      final remoteIds =
          await _resolveRemoteIds(activeAccountId, 'article', articleIds);
      if (remoteIds.isNotEmpty) {
        await _syncEngine.pushStateChange(SyncQueueAction.star, remoteIds,
            accountId: activeAccountId);
      }
    }
  }

  /// Marks articles as unstarred locally and syncs to remote service.
  Future<void> markAsUnstarredWithSync(List<int> articleIds,
      {int? accountId}) async {
    _log.info(
        'markAsUnstarredWithSync: marking ${articleIds.length} articles as unstarred');
    final activeAccountId = accountId ?? await _getActiveAccountId();

    // 1. Mark as unstarred locally
    for (final id in articleIds) {
      await _articleRepo.markAsUnstarred(id);
    }

    // 2. Push to remote
    if (activeAccountId != null) {
      final remoteIds =
          await _resolveRemoteIds(activeAccountId, 'article', articleIds);
      if (remoteIds.isNotEmpty) {
        await _syncEngine.pushStateChange(SyncQueueAction.unstar, remoteIds,
            accountId: activeAccountId);
      }
    }
  }

  /// Keep queued operations tied to the IDs selected at confirmation time.
  Future<bool> markReadBatch(List<int> ids, {required int? accountId}) async {
    if (ids.isEmpty) return false;
    Future<void> markLocal() async {
      for (var i = 0; i < ids.length; i += 500) {
        await _articleRepo.markMultipleAsRead(
            ids.sublist(i, (i + 500).clamp(0, ids.length)));
      }
    }

    if (accountId == null) {
      await AppDatabase.instance.transaction(markLocal);
      return false;
    }
    return _syncEngine.runExclusive(() async {
      final account = await _syncLocalDs.getAccountById(accountId);
      final size =
          account?.serviceType == SyncServiceType.reader.index ? 500 : 200;
      if (ids.length <= size) {
        final before = await _syncQueue.getQueueSize(accountId);
        await markAsReadWithSync(ids, accountId: accountId);
        return await _syncQueue.getQueueSize(accountId) > before;
      }

      // Commit the exact retry IDs with the local changes before releasing the UI.
      final queued = await AppDatabase.instance.transaction(() async {
        final remoteIds = await _resolveRemoteIds(accountId, 'article', ids);
        await markLocal();
        for (var i = 0; i < remoteIds.length; i += size) {
          await _syncQueue.enqueue(accountId, SyncQueueAction.markRead,
              remoteIds.sublist(i, (i + size).clamp(0, remoteIds.length)));
        }
        return remoteIds.isNotEmpty;
      });
      if (queued) _syncEngine.flushPending(accountId);
      return queued;
    });
  }

  // ─── Sync Trigger Operations ──────────────────────────────

  Future<SyncResult> refreshAccount(int accountId, {SyncService? verifiedSession}) async {
    final result = await _syncEngine.sync(
      expectedAccountId: accountId,
      verifiedSession: verifiedSession,
    );
    if (result.hasErrors) throw StateError('Account sync incomplete');
    return result;
  }

  // ─── Helper Methods ───────────────────────────────────────

  /// Resolves local IDs to remote IDs for a given entity type.
  Future<List<String>> _resolveRemoteIds(
      int accountId, String localType, List<int> localIds) async {
    if (localIds.length == 1) {
      final id = await _getRemoteId(accountId, localType, localIds.single);
      return id == null ? [] : [id];
    }
    return _syncLocalDs.getRemoteIds(accountId, localType, localIds);
  }

  /// Executes a remote operation asynchronously without blocking the caller.
  ///
  /// Errors are logged but not propagated to the caller, since the local
  /// operation has already succeeded.
  void _pushRemoteAsync(Future<void> Function() operation) {
    Future.microtask(() async {
      try {
        await operation();
      } catch (e) {
        _log.error('_pushRemoteAsync: unhandled error', error: e);
      }
    });
  }
}
