import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../models/tag.dart';
import '../services/json_feed_auto_publish_service.dart';

/// Repository for Tag and TaggedItem operations.
///
/// Manages built-in tags (Later, Bookmarks, Favorites) and
/// user-created custom tags. Handles tag-item associations.
class TagRepository {
  final AppDatabase? _dbOverride;

  TagRepository({AppDatabase? db}) : _dbOverride = db;

  AppDatabase get _db => _dbOverride ?? AppDatabase.instance;

  // ─── Tag CRUD ─────────────────────────────────────────────

  /// Initializes built-in tags (Later, Bookmarks, Favorites) if missing.
  ///
  /// Built-in tags are app-GLOBAL: they are not scoped to any account
  /// (Reader sync uses server-side tags for folders, not these). The
  /// [accountId] parameter is accepted for API stability but ignored —
  /// built-in tags are always queried un-scoped and inserted with
  /// `accountId = null`. Call once at app startup.
  ///
  /// Also folds duplicate built-in rows into one. An older build seeded the
  /// built-in tags once *per account*, so a multi-account database can hold two
  /// "Later" rows: only the one [getTagByName] happens to resolve ever receives
  /// new associations, while the other sits in the sidebar with an empty
  /// timeline (same symptom as "标签有数字点进去却是空列表").
  Future<void> initializeBuiltInTags({int? accountId}) async {
    // Built-in tags are global; ignore accountId and query/insert un-scoped.
    final existing = await (_db.select(_db.tags)
          ..where((t) => t.isBuiltIn.equals(true)))
        .get();

    // Canonical row per built-in name: prefer the app-global row (accountId
    // null), then the lowest id — the one an existing database already tags.
    final rowsByName = <String, List<Tag>>{};
    for (final tag in existing) {
      rowsByName.putIfAbsent(tag.name, () => []).add(tag);
    }
    final canonicalByName = <String, Tag>{};
    final duplicates = <Tag>[];
    for (final entry in rowsByName.entries) {
      final rows = [...entry.value]..sort((a, b) {
          final aGlobal = a.accountId == null ? 0 : 1;
          final bGlobal = b.accountId == null ? 0 : 1;
          if (aGlobal != bGlobal) return aGlobal - bGlobal;
          return a.id.compareTo(b.id);
        });
      canonicalByName[entry.key] = rows.first;
      duplicates.addAll(rows.skip(1));
    }
    final existingNames = canonicalByName.keys.toSet();

    final builtInTags = [
      (TagNames.laterName, 'clock', 0),
      (TagNames.bookmarksName, 'bookmark', 1),
      (TagNames.favoritesName, 'heart', 2),
    ];

    final now = DateTime.now();
    await _db.transaction(() async {
      for (final duplicate in duplicates) {
        await _foldIntoCanonicalTag(
          duplicate: duplicate,
          canonical: canonicalByName[duplicate.name]!,
        );
      }

      // Built-ins are app-global: a canonical row left account-scoped by the
      // old per-account seeding is normalised so account-filtered lookups see
      // the same thing regardless of the active account.
      for (final canonical in canonicalByName.values) {
        if (canonical.accountId != null) {
          await (_db.update(_db.tags)..where((t) => t.id.equals(canonical.id)))
              .write(const TagsCompanion(
            accountId: Value(null),
            isBuiltIn: Value(true),
          ));
        }
      }

      await _db.batch((batch) {
        for (final (name, icon, order) in builtInTags) {
          if (!existingNames.contains(name)) {
            batch.insert(
              _db.tags,
              TagsCompanion.insert(
                name: name,
                iconName: Value(icon),
                isBuiltIn: const Value(true),
                sortOrder: Value(order),
                createdAt: now,
                // accountId intentionally null: built-in tags are global.
              ),
            );
          }
        }
      });
    });
  }

  /// Moves [duplicate]'s associations onto [canonical], then deletes it.
  ///
  /// Associations the canonical row already holds are dropped rather than
  /// duplicated — `tagged_items` has no unique `(tag_id, item_id)` index.
  Future<void> _foldIntoCanonicalTag({
    required Tag duplicate,
    required Tag canonical,
  }) async {
    final associations = await (_db.select(_db.taggedItems)
          ..where((ti) => ti.tagId.equals(duplicate.id)))
        .get();

    for (final association in associations) {
      final alreadyTagged = await (_db.select(_db.taggedItems)
            ..where((ti) =>
                ti.tagId.equals(canonical.id) &
                ti.itemId.equals(association.itemId))
            ..limit(1))
          .getSingleOrNull();

      if (alreadyTagged != null) {
        await (_db.delete(_db.taggedItems)
              ..where((ti) => ti.id.equals(association.id)))
            .go();
      } else {
        await (_db.update(_db.taggedItems)
              ..where((ti) => ti.id.equals(association.id)))
            .write(TaggedItemsCompanion(tagId: Value(canonical.id)));
      }
    }

    await (_db.delete(_db.tags)..where((t) => t.id.equals(duplicate.id))).go();
  }

  /// Gets all tags, optionally filtered by [accountId].
  Future<List<Tag>> getAllTags({int? accountId}) {
    final query = _db.select(_db.tags)
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.get();
  }

  /// Gets only built-in tags, optionally filtered by [accountId].
  Future<List<Tag>> getBuiltInTags({int? accountId}) {
    final query = _db.select(_db.tags)
      ..where((t) => t.isBuiltIn.equals(true))
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.get();
  }

  /// Gets only custom (user-created) tags, optionally filtered by [accountId].
  Future<List<Tag>> getCustomTags({int? accountId}) {
    final query = _db.select(_db.tags)
      ..where((t) => t.isBuiltIn.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.get();
  }

  /// Gets a tag by its ID.
  Future<Tag?> getTagById(int id, {int? accountId}) {
    final query = _db.select(_db.tags)..where((t) => t.id.equals(id));
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.getSingleOrNull();
  }

  /// Gets a tag by its name, optionally scoped to [accountId].
  ///
  /// Defensive against duplicate rows: returns the first match (if any)
  /// rather than throwing when multiple rows share the same name.
  Future<Tag?> getTagByName(String name, {int? accountId}) async {
    final query = _db.select(_db.tags)..where((t) => t.name.equals(name));
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    final result = await (query..limit(1)).get();
    return result.isEmpty ? null : result.first;
  }

  /// Creates a new custom tag, optionally associated with [accountId].
  Future<Tag> createTag({
    required String name,
    String? iconName,
    int? accountId,
  }) async {
    final allTags = await getAllTags(accountId: accountId);
    final sortOrder = allTags.isEmpty ? 0 : allTags.last.sortOrder + 1;

    final id = await _db.into(_db.tags).insert(
          TagsCompanion.insert(
            name: name,
            iconName: Value(iconName),
            isBuiltIn: const Value(false),
            sortOrder: Value(sortOrder),
            createdAt: DateTime.now(),
          ).copyWith(accountId: Value(accountId)),
        );

    return (_db.select(_db.tags)..where((t) => t.id.equals(id))).getSingle();
  }

  /// Updates a tag.
  Future<void> updateTag(Tag tag) {
    return (_db.update(_db.tags)..where((t) => t.id.equals(tag.id)))
        .write(TagsCompanion(
      name: Value(tag.name),
      iconName: Value(tag.iconName),
      isShared: Value(tag.isShared),
      sharedFeedUrl: Value(tag.sharedFeedUrl),
      itemCount: Value(tag.itemCount),
      sortOrder: Value(tag.sortOrder),
    ));
  }

  /// Deletes a custom tag and all its associations.
  ///
  /// Built-in tags cannot be deleted.
  Future<bool> deleteTag(int tagId) async {
    final tag = await getTagById(tagId);
    if (tag == null || tag.isBuiltIn) return false;

    await _db.transaction(() async {
      // Delete all tagged item associations
      await (_db.delete(_db.taggedItems)..where((t) => t.tagId.equals(tagId)))
          .go();

      // Delete the tag
      await (_db.delete(_db.tags)..where((t) => t.id.equals(tagId))).go();
    });

    // Forget any auto-publish target/credentials for the removed tag.
    try {
      await JsonFeedAutoPublishService.removeForTagId(tagId);
    } catch (_) {
      // Secure storage is unavailable in tests and some platforms; the next
      // auto-publish pass also drops configs whose tag no longer exists.
    }

    return true;
  }

  // ─── Tag-Item Associations ────────────────────────────────

  /// Tags an item with a specific tag, optionally associated with [accountId].
  ///
  /// When [accountId] is omitted the association inherits the account of the
  /// article itself. Leaving it null (which every `toggleTag` caller did) used
  /// to write associations that no account-scoped query could ever match.
  Future<void> tagItem(int tagId, int itemId, {int? accountId}) async {
    // Check if already tagged
    final existing = await (_db.select(_db.taggedItems)
          ..where((t) => t.tagId.equals(tagId) & t.itemId.equals(itemId)))
        .getSingleOrNull();

    if (existing != null) return; // Already tagged

    final resolvedAccountId = accountId ??
        (await (_db.selectOnly(_db.feedItems)
                  ..addColumns([_db.feedItems.accountId])
                  ..where(_db.feedItems.id.equals(itemId)))
                .getSingleOrNull())
            ?.read(_db.feedItems.accountId);

    await _db.transaction(() async {
      await _db.into(_db.taggedItems).insert(
            TaggedItemsCompanion.insert(
              tagId: tagId,
              itemId: itemId,
              taggedAt: DateTime.now(),
            ).copyWith(accountId: Value(resolvedAccountId)),
          );

      // Update tag item count
      final tag = await getTagById(tagId);
      if (tag != null) {
        await (_db.update(_db.tags)..where((t) => t.id.equals(tagId)))
            .write(TagsCompanion(itemCount: Value(tag.itemCount + 1)));
      }
    });
  }

  /// Adds only missing associations for articles in the specified account.
  Future<int> tagItems(
    int tagId,
    List<int> itemIds, {
    required int? accountId,
  }) async {
    if (itemIds.isEmpty) return 0;
    return _db.transaction(() async {
      final tag = await getTagById(tagId);
      if (tag == null || (!tag.isBuiltIn && tag.accountId != accountId)) {
        throw StateError('Tag $tagId unavailable for this account');
      }
      var inserted = 0;
      final now = DateTime.now();
      // Keep each statement below SQLite's legacy 999-variable limit.
      const chunkSize = 500;
      for (var start = 0; start < itemIds.length; start += chunkSize) {
        final chunk = itemIds.skip(start).take(chunkSize);
        inserted += await _db.customUpdate(
          '''INSERT INTO tagged_items (tag_id, item_id, account_id, tagged_at)
             SELECT ?, id, account_id, ? FROM feed_items
             WHERE account_id IS ? AND id IN (${List.filled(chunk.length, '?').join(',')})
               AND NOT EXISTS (SELECT 1 FROM tagged_items
                               WHERE tag_id = ? AND item_id = feed_items.id)''',
          variables: [
            Variable(tagId),
            Variable(now),
            Variable<int>(accountId),
            for (final id in chunk) Variable(id),
            Variable(tagId),
          ],
          updates: {_db.taggedItems},
          updateKind: UpdateKind.insert,
        );
      }
      if (inserted > 0) {
        await (_db.update(_db.tags)..where((t) => t.id.equals(tagId)))
            .write(TagsCompanion(itemCount: Value(tag.itemCount + inserted)));
      }
      return inserted;
    });
  }

  /// Removes a tag from an item.
  Future<void> untagItem(int tagId, int itemId) async {
    final existing = await (_db.select(_db.taggedItems)
          ..where((t) => t.tagId.equals(tagId) & t.itemId.equals(itemId)))
        .getSingleOrNull();

    if (existing == null) return;

    await _db.transaction(() async {
      await (_db.delete(_db.taggedItems)
            ..where((t) => t.id.equals(existing.id)))
          .go();

      // Update tag item count
      final tag = await getTagById(tagId);
      if (tag != null) {
        await (_db.update(_db.tags)..where((t) => t.id.equals(tagId)))
            .write(TagsCompanion(
          itemCount: Value((tag.itemCount - 1).clamp(0, tag.itemCount)),
        ));
      }
    });
  }

  /// Toggles a tag on an item (add if not tagged, remove if tagged).
  Future<bool> toggleTag(int tagId, int itemId) async {
    final isTagged = await isItemTagged(tagId, itemId);
    if (isTagged) {
      await untagItem(tagId, itemId);
      return false;
    } else {
      await tagItem(tagId, itemId);
      return true;
    }
  }

  /// Checks if an item has a specific tag.
  Future<bool> isItemTagged(int tagId, int itemId) async {
    final existing = await (_db.select(_db.taggedItems)
          ..where((t) => t.tagId.equals(tagId) & t.itemId.equals(itemId)))
        .getSingleOrNull();
    return existing != null;
  }

  /// Gets all item IDs with a specific tag, optionally filtered by [accountId].
  ///
  /// Scoping goes through the article's account, not the association's: rows
  /// written before the association carried an account (all of them, until
  /// [tagItem] learned to inherit it) stay reachable.
  Future<List<int>> getItemIdsByTag(int tagId, {int? accountId}) async {
    if (await isFavoritesTagId(tagId)) {
      final query = _db.selectOnly(_db.feedItems)
        ..addColumns([_db.feedItems.id])
        ..where(_db.feedItems.isStarred.equals(true));
      if (accountId != null) {
        query.where(_db.feedItems.accountId.equals(accountId));
      }
      final rows = await query.get();
      return rows.map((row) => row.read(_db.feedItems.id)!).toList();
    }

    final query = _db.select(_db.taggedItems).join([
      innerJoin(
        _db.feedItems,
        _db.feedItems.id.equalsExp(_db.taggedItems.itemId),
      ),
    ])
      ..where(_db.taggedItems.tagId.equals(tagId));
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final rows = await query.get();
    return rows.map((row) => row.readTable(_db.taggedItems).itemId).toList();
  }

  /// Gets all tag IDs for a specific item, optionally filtered by [accountId].
  Future<List<int>> getTagIdsForItem(int itemId, {int? accountId}) async {
    final query = _db.select(_db.taggedItems)
      ..where((t) => t.itemId.equals(itemId));
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    final items = await query.get();
    return items.map((ti) => ti.tagId).toList();
  }

  /// Gets the item count for a tag, optionally filtered by [accountId].
  /// Tagged-item counts for every tag, in one query.
  ///
  /// Counts are joined against `feedItems` so rows left behind by deleted
  /// articles (unsubscribe, content expiry) never inflate a badge — the
  /// incrementally maintained `Tag.itemCount` column cannot see those.
  Future<Map<int, int>> getTagItemCounts(
      {int? accountId, DateTime? since}) async {
    final countExp = _db.feedItems.id.count();
    final query = _db.selectOnly(_db.taggedItems).join([
      innerJoin(
        _db.feedItems,
        _db.feedItems.id.equalsExp(_db.taggedItems.itemId),
        useColumns: false,
      ),
    ])
      ..addColumns([_db.taggedItems.tagId, countExp])
      ..groupBy([_db.taggedItems.tagId]);
    if (since != null) {
      query.where(_db.feedItems.publishedAt.isBiggerOrEqualValue(since));
    }
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final rows = await query.get();
    final counts = {
      for (final row in rows)
        row.read(_db.taggedItems.tagId)!: row.read(countExp)!,
    };

    // Favorites is a view over `isStarred` (see [isFavoritesTagId]), so its
    // badge must count stars — not the (empty) tagged-items join above.
    final favoritesTag = await getFavoritesTag();
    if (favoritesTag != null) {
      final starredQuery = _db.selectOnly(_db.feedItems)
        ..addColumns([_db.feedItems.id.count()])
        ..where(_db.feedItems.isStarred.equals(true));
      if (accountId != null) {
        starredQuery.where(_db.feedItems.accountId.equals(accountId));
      }
      if (since != null) {
        starredQuery
            .where(_db.feedItems.publishedAt.isBiggerOrEqualValue(since));
      }
      final starred =
          (await starredQuery.getSingle()).read(_db.feedItems.id.count())!;
      counts[favoritesTag.id] = starred;
    }
    return counts;
  }

  Future<int> getTagItemCount(int tagId, {int? accountId}) async {
    if (await isFavoritesTagId(tagId)) {
      final starredQuery = _db.selectOnly(_db.feedItems)
        ..addColumns([_db.feedItems.id.count()])
        ..where(_db.feedItems.isStarred.equals(true));
      if (accountId != null) {
        starredQuery.where(_db.feedItems.accountId.equals(accountId));
      }
      return (await starredQuery.getSingle()).read(_db.feedItems.id.count())!;
    }

    final countExp = _db.taggedItems.id.count();
    final query = _db.select(_db.taggedItems).join([
      innerJoin(
        _db.feedItems,
        _db.feedItems.id.equalsExp(_db.taggedItems.itemId),
      ),
    ])
      ..addColumns([countExp])
      ..where(_db.taggedItems.tagId.equals(tagId));
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final result = await query.getSingle();
    return result.read(countExp)!;
  }

  /// Removes all tag associations for an item.
  Future<void> removeAllTagsForItem(int itemId) async {
    await _db.transaction(() async {
      final taggedItems = await (_db.select(_db.taggedItems)
            ..where((t) => t.itemId.equals(itemId)))
          .get();

      for (final ti in taggedItems) {
        // Update tag counts
        final tag = await getTagById(ti.tagId);
        if (tag != null) {
          await (_db.update(_db.tags)..where((t) => t.id.equals(ti.tagId)))
              .write(TagsCompanion(
            itemCount: Value((tag.itemCount - 1).clamp(0, tag.itemCount)),
          ));
        }
      }

      await (_db.delete(_db.taggedItems)..where((t) => t.itemId.equals(itemId)))
          .go();
    });
  }

  /// Watches all tags for changes, optionally filtered by [accountId].
  Stream<List<Tag>> watchAllTags({int? accountId}) {
    final query = _db.select(_db.tags)
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.watch();
  }

  // ─── Built-in Tag Helpers ─────────────────────────────────
  //
  // Built-in tags (Later/Bookmarks/Favorites) are app-global — they are not
  // scoped to a sync account (Reader sync uses server-side tags for folders,
  // not these). The [accountId] param is accepted for backward-compat with
  // callers that pass one, but is ignored; lookups are always unscoped so the
  // tag resolves under any active account.

  /// Whether [tagId] is the built-in "Favorites" tag.
  ///
  /// Favorites carries no `taggedItems` rows: the ♡ action writes
  /// `FeedItems.isStarred` (so starred state keeps syncing to remote
  /// services), and the sidebar entry is just a view over that flag. Every
  /// query that used to read `taggedItems` must branch on this, otherwise the
  /// tag shows a badge while its timeline stays empty.
  Future<bool> isFavoritesTagId(int tagId) async {
    final tag = await getTagById(tagId);
    return tag != null && tag.isBuiltIn && tag.name == TagNames.favoritesName;
  }

  /// Gets the "Later" built-in tag (app-global; [accountId] ignored).
  Future<Tag?> getLaterTag({int? accountId}) => (_db.select(_db.tags)
        ..where(
            (t) => t.isBuiltIn.equals(true) & t.name.equals(TagNames.laterName))
        ..orderBy([
          (t) => OrderingTerm.asc(t.accountId),
          (t) => OrderingTerm.asc(t.id)
        ])
        ..limit(1))
      .getSingleOrNull();

  /// Gets the "Bookmarks" built-in tag (app-global; [accountId] ignored).
  Future<Tag?> getBookmarksTag({int? accountId}) =>
      getTagByName(TagNames.bookmarksName);

  /// Gets the "Favorites" built-in tag (app-global; [accountId] ignored).
  Future<Tag?> getFavoritesTag({int? accountId}) =>
      getTagByName(TagNames.favoritesName);
}
