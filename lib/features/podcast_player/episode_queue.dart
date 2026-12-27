import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../shared/providers/account_provider.dart';

typedef QueueEntry = ({int id, String title});

final episodeQueueProvider = FutureProvider.autoDispose((ref) async {
  ref.watch(accountSwitchProvider);
  final account = await ref.read(accountSwitchProvider.notifier).resolve();
  return (account, await EpisodeQueue(account).entries());
});

/// Only pending episodes belong here. The player owns the current item.
class EpisodeQueue {
  final int? account;
  final AppDatabase db = AppDatabase.instance;
  EpisodeQueue(this.account);

  Future<List<QueueEntry>> entries() {
    final q = db.queuedEpisodes;
    final a = db.feedItems;
    final query = db
        .select(q)
        .join([innerJoin(a, a.id.equalsExp(q.articleId), useColumns: false)])
      ..addColumns([a.title])
      ..where(
          account == null ? a.accountId.isNull() : a.accountId.equals(account!))
      ..orderBy([OrderingTerm.asc(q.sortOrder)]);
    return query
        .map((row) => (id: row.read(q.articleId)!, title: row.read(a.title)!))
        .get();
  }

  Future<FeedItem?> next() async {
    final a = db.feedItems;
    final q = db.queuedEpisodes;
    final query = db
        .select(a)
        .join([innerJoin(q, a.id.equalsExp(q.articleId), useColumns: false)])
      ..where(
          account == null ? a.accountId.isNull() : a.accountId.equals(account!))
      ..orderBy([OrderingTerm.asc(q.sortOrder)])
      ..limit(1);
    return query.map((row) => row.readTable(a)).getSingleOrNull();
  }

  Future<void> add(int id, {required bool first}) => db.transaction(() async {
        final a = db.feedItems;
        final row = await (db.selectOnly(a)
              ..addColumns([a.id])
              ..where(a.id.equals(id) &
                  a.audioUrl.isNotNull() &
                  a.audioUrl.equals('').not())
              ..where(account == null
                  ? a.accountId.isNull()
                  : a.accountId.equals(account!)))
            .getSingleOrNull();
        if (row == null) throw StateError('No audio in this account');
        final q = db.queuedEpisodes;
        final edge = first ? q.sortOrder.min() : q.sortOrder.max();
        final order = await (db.selectOnly(q)..addColumns([edge]))
            .map((r) => r.read(edge) ?? 0)
            .getSingle();
        await db.into(q).insertOnConflictUpdate(
            QueuedEpisode(articleId: id, sortOrder: order + (first ? -1 : 1)));
      });

  /// Appends episodes after the current queue in one atomic write. Episodes
  /// already queued are left where the user put them.
  Future<void> appendAll(Iterable<int> ids) async {
    final wanted = <int>[];
    for (final id in ids) {
      if (!wanted.contains(id)) wanted.add(id);
    }
    if (wanted.isEmpty) return;
    await db.transaction(() async {
      final a = db.feedItems;
      final rows = await (db.selectOnly(a)
            ..addColumns([a.id])
            ..where(a.id.isIn(wanted))
            ..where(a.audioUrl.isNotNull() & a.audioUrl.equals('').not())
            ..where(account == null
                ? a.accountId.isNull()
                : a.accountId.equals(account!)))
          .get();
      final valid = {for (final row in rows) row.read(a.id)!};
      if (valid.length != wanted.length) {
        throw StateError('No audio in this account');
      }
      final q = db.queuedEpisodes;
      final queuedIds = {
        for (final row in await (db.selectOnly(q)..addColumns([q.articleId]))
            .get())
          row.read(q.articleId)!,
      };
      final fresh = [
        for (final id in wanted)
          if (!queuedIds.contains(id)) id,
      ];
      if (fresh.isEmpty) return;
      final edge = q.sortOrder.max();
      var order = await (db.selectOnly(q)..addColumns([edge]))
          .map((row) => row.read(edge) ?? 0)
          .getSingle();
      await db.batch((batch) {
        for (final id in fresh) {
          batch.insert(
              q, QueuedEpisode(articleId: id, sortOrder: ++order));
        }
      });
    });
  }

  Future<void> remove(int id) async {
    final a = db.feedItems;
    final ids = db.selectOnly(a)
      ..addColumns([a.id])
      ..where(a.id.equals(id))
      ..where(account == null
          ? a.accountId.isNull()
          : a.accountId.equals(account!));
    await (db.delete(db.queuedEpisodes)
          ..where((q) => q.articleId.isInQuery(ids)))
        .go();
  }

  Future<void> clear() async {
    final a = db.feedItems;
    final ids = db.selectOnly(a)
      ..addColumns([a.id])
      ..where(account == null
          ? a.accountId.isNull()
          : a.accountId.equals(account!));
    await (db.delete(db.queuedEpisodes)
          ..where((q) => q.articleId.isInQuery(ids)))
        .go();
  }

  Future<void> move(int id, int to) => db.transaction(() async {
        final items = await entries();
        final from = items.indexWhere((e) => e.id == id);
        if (from < 0) return;
        final item = items.removeAt(from);
        items.insert(to.clamp(0, items.length), item);
        await db.batch((batch) {
          for (final (index, entry) in items.indexed) {
            batch.update(db.queuedEpisodes,
                QueuedEpisodesCompanion(sortOrder: Value(index)),
                where: (q) => q.articleId.equals(entry.id));
          }
        });
      });
}
