import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../datasources/local/article_local_ds.dart';
import '../../datasources/local/sync_local_ds.dart';
import '../../models/feed_item.dart';
import 'feedbin_sync_service.dart';
import 'feedly_sync_service.dart';
import 'sync_models.dart';
import 'sync_service.dart';

const repairPageSize = 100;

/// Stage the optional page before opening the transaction. The server is never
/// authoritative for existing records, local state or removal during repair.
Future<int> repairAccountData(SyncAccount account, SyncLocalDataSource local,
    SyncService? service) async {
  final db = AppDatabase.instance;
  final id = account.id;
  final snapshot = service == null
      ? null
      : await (
          service.getFolders(),
          service.getFeeds(),
          service is FeedlySyncService
              ? service.getRepairArticles(repairPageSize)
              : service.getArticles(limit: repairPageSize),
        ).wait;

  return db.transaction(() async {
    if (await local.getActiveAccount() != account ||
        (snapshot != null && (await local.getAllQueueItems(id)).isNotEmpty)) {
      throw StateError('Account changed or changes pending');
    }
    var added = 0;
    if (snapshot != null) {
      added = (await _fillGaps(db, account, snapshot.$1, snapshot.$2,
              snapshot.$3.take(repairPageSize).toList()))
          .newArticles;
    }
    await _recount(db, id);
    return added;
  });
}

Future<SyncResult> syncFeedbinAccount(
    SyncAccount account,
    SyncLocalDataSource local,
    FeedbinSyncService service,
    DateTime? since) async {
  final db = AppDatabase.instance;
  final id = account.id;
  final start = DateTime.now();
  if (account.serviceType != SyncServiceType.feedbin.index ||
      await local.getActiveAccount() != account ||
      (await local.getAllQueueItems(id)).isNotEmpty) {
    throw StateError('Account changed or changes pending');
  }
  // A read or star made during the download wins over an older server response.
  final rows = await db.customSelect('''
    SELECT id, is_read, is_starred FROM feed_items WHERE account_id = ?''',
      variables: [Variable(id)]).get();
  final previous = {
    for (final row in rows)
      row.read<int>('id'): (
        row.read<bool>('is_read'),
        row.read<bool>('is_starred')
      ),
  };
  final (folders, feeds, snapshot) = await (
    service.getFolders(),
    service.getFeeds(),
    service.getSyncArticles(since: since),
  ).wait;
  return db.transaction(() async {
    if (await local.getActiveAccount() != account ||
        (await local.getAllQueueItems(id)).isNotEmpty) {
      throw StateError('Account changed or changes pending');
    }
    await local.deleteOrphanMappings(id);
    final counts = await _fillGaps(
        db, account, folders, feeds, snapshot.articles,
        updateSubscriptions: true);
    final changes = <(bool?, bool?), List<int>>{};
    for (final mapping in await local.getMappings(id, 'article')) {
      final old = previous[mapping.localId];
      if (old == null) continue;
      final read = !snapshot.unread.contains(mapping.remoteId);
      final starred = snapshot.starred.contains(mapping.remoteId);
      if (old == (read, starred)) continue;
      final delta =
          (old.$1 == read ? null : read, old.$2 == starred ? null : starred);
      (changes[delta] ??= []).add(mapping.localId);
    }
    var updated = 0;
    for (final entry in changes.entries) {
      final (read, starred) = entry.key;
      final ids = entry.value;
      for (var i = 0; i < ids.length; i += 400) {
        updated += await (db.update(db.feedItems)
              ..where((t) =>
                  t.accountId.equals(id) & t.id.isIn(ids.skip(i).take(400))))
            .write(FeedItemsCompanion(
                isRead: Value.absentIfNull(read),
                isStarred: Value.absentIfNull(starred)));
      }
    }
    await _recount(db, id);
    final now = DateTime.now();
    return SyncResult(
        newFeeds: counts.newFeeds,
        updatedFeeds: counts.updatedFeeds,
        newArticles: counts.newArticles,
        updatedArticles: updated,
        foldersChanged: counts.foldersChanged,
        completedAt: now,
        duration: now.difference(start));
  });
}

Future<void> _recount(AppDatabase db, int id) async {
  await db.customUpdate('''
      UPDATE feeds SET (total_count, unread_count) = (
        SELECT count(*), count(*) FILTER (WHERE is_read = 0) FROM feed_items
        WHERE feed_id = feeds.id AND account_id = feeds.account_id
      ) WHERE account_id = ?''',
      variables: [Variable(id)], updates: {db.feeds});
  await db.customUpdate('''
      UPDATE folders SET unread_count = (
        SELECT coalesce(sum(unread_count), 0) FROM feeds
        WHERE folder_id = folders.id AND account_id = folders.account_id
      ) WHERE account_id = ?''',
      variables: [Variable(id)], updates: {db.folders});
}

Future<({int newFeeds, int updatedFeeds, int newArticles, bool foldersChanged})>
    _fillGaps(AppDatabase db, SyncAccount account, List<SyncFolder> folders,
        List<SyncFeed> feeds, List<SyncArticle> articles,
        {bool updateSubscriptions = false}) async {
  final id = account.id;
  final now = DateTime.now();
  final owner = Value(id);
  final mappings = <RemoteIdMappingsCompanion>[];

  // Never redirect a local action by overwriting an existing mapping.
  Future<void> addMappings(String type, Map<String, int> ids) async {
    if (ids.isEmpty) return;
    final existing = await (db.select(db.remoteIdMappings)
          ..where((t) => t.accountId.equals(id) & t.localType.equals(type))
          ..where((t) => type == 'article' && !updateSubscriptions
              ? t.localId.isIn(ids.values) | t.remoteId.isIn(ids.keys)
              : const Constant(true)))
        .get();
    final byLocal = {for (final m in existing) m.localId: m.remoteId};
    final byRemote = {for (final m in existing) m.remoteId: m.localId};
    for (final entry in ids.entries) {
      final remoteId = entry.key;
      final localId = entry.value;
      final mapped = byLocal.containsKey(localId);
      if (remoteId.trim().isEmpty ||
          byRemote.putIfAbsent(remoteId, () => localId) != localId ||
          byLocal.putIfAbsent(localId, () => remoteId) != remoteId) {
        throw StateError('Ambiguous $type mapping');
      }
      if (mapped) continue;
      mappings.add(RemoteIdMappingsCompanion.insert(
          accountId: id,
          localType: type,
          localId: localId,
          remoteId: remoteId));
    }
  }

  final names = <String, int>{};
  final ambiguousNames = <String>{};
  for (final folder in await (db.select(db.folders)
        ..where((t) => t.accountId.equals(id)))
      .get()) {
    if (names.containsKey(folder.name)) ambiguousNames.add(folder.name);
    names[folder.name] = folder.id;
  }
  final oldFolderCount = names.length;
  final folderIds = <String, int>{};
  for (final f in folders) {
    if (f.name.trim().isEmpty ||
        ambiguousNames.contains(f.name) ||
        folderIds.containsKey(f.remoteId)) {
      throw StateError('Invalid folder');
    }
    folderIds[f.remoteId] = names[f.name] ??= await db.into(db.folders).insert(
        FoldersCompanion.insert(
            name: f.name, accountId: owner, createdAt: now, updatedAt: now));
  }
  await addMappings('folder', folderIds);

  final existingFeeds = {
    for (final f in await (db.select(db.feeds)
          ..where((t) => t.accountId.equals(id)))
        .get())
      f.feedUrl: f,
  };
  var newFeeds = 0;
  var updatedFeeds = 0;
  final feedIds = <String, int>{};
  final urls = <String>{};
  for (final f in feeds) {
    if (f.feedUrl.trim().isEmpty ||
        !urls.add(f.feedUrl) ||
        feedIds.containsKey(f.remoteId) ||
        (f.folderId != null && !folderIds.containsKey(f.folderId))) {
      throw StateError('Invalid subscription');
    }
    final current = existingFeeds[f.feedUrl];
    final folderId = folderIds[f.folderId];
    if (current != null) {
      feedIds[f.remoteId] = current.id;
      if (updateSubscriptions &&
          (current.title != f.title || current.folderId != folderId)) {
        updatedFeeds += await (db.update(db.feeds)
              ..where((t) => t.id.equals(current.id) & t.accountId.equals(id)))
            .write(FeedsCompanion(
                title: Value(f.title),
                folderId: Value(folderId),
                updatedAt: Value(now)));
      }
      continue;
    }
    newFeeds++;
    feedIds[f.remoteId] = await db.into(db.feeds).insert(FeedsCompanion.insert(
          accountId: owner,
          title: f.title,
          feedUrl: f.feedUrl,
          folderId: Value(folderIds[f.folderId]),
          description: Value(f.description),
          iconUrl: Value(f.iconUrl),
          siteUrl: Value(f.siteUrl),
          createdAt: now,
          updatedAt: now,
        ));
  }
  await addMappings('feed', feedIds);

  final local = ArticleLocalDataSource();
  final links = articles.map((a) => a.url).toList();
  final existing = await local.getIdsByUrl(links, id);
  final pruned = await local.prunedUrls(links, id);
  final articleIds = <String, int>{};
  var added = 0;
  for (final a in articles) {
    final feedId = feedIds[a.feedRemoteId] ??
        (account.serviceType == SyncServiceType.freshRss.index
            ? feedIds['feed/${a.feedRemoteId}']
            : null);
    if (feedId == null ||
        a.url.trim().isEmpty ||
        articleIds.containsKey(a.remoteId)) {
      throw StateError('Invalid article or missing subscription');
    }
    final key = (feedId, a.url);
    if (pruned.contains(key)) continue;
    final previous = existing[key];
    if (previous != null) {
      articleIds[a.remoteId] = previous;
      continue;
    }
    final type = a.audioUrl != null
        ? ContentType.audio
        : a.videoUrl != null
            ? ContentType.video
            : ContentType.article;
    articleIds[a.remoteId] = existing[key] =
        await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              accountId: owner,
              feedId: feedId,
              title: a.title,
              url: a.url,
              summary: Value(a.summary),
              content: Value(a.content),
              author: Value(a.author),
              imageUrl: Value(a.imageUrl),
              audioUrl: Value(a.audioUrl),
              videoUrl: Value(a.videoUrl),
              audioDuration: Value(a.audioDuration),
              contentType: Value(type),
              isRead: Value(a.isRead),
              isStarred: Value(a.isStarred),
              publishedAt: a.publishedAt,
              fetchedAt: now,
              createdAt: now,
            ));
    added++;
  }
  await addMappings('article', articleIds);
  await db.batch((batch) => batch.insertAll(db.remoteIdMappings, mappings));
  return (
    newFeeds: newFeeds,
    updatedFeeds: updatedFeeds,
    newArticles: added,
    foldersChanged: names.length != oldFolderCount
  );
}
