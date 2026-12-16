import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';

import '../source_list/source_list_controller.dart';

final readingStoreProvider = Provider((ref) {
  var active = true;
  ref.onDispose(() => active = false);
  return ReadingStore(AppDatabase.instance, () {
    if (active) ref.invalidate(continueReadingProvider);
  });
});

final continueReadingProvider = FutureProvider.autoDispose
    .family<(ReadingPosition, String, int)?, int?>((ref, accountId) async {
  ref.watch(sourceListControllerProvider.select((s) => s.valueOrNull?.feeds));
  final db = AppDatabase.instance;
  final p = db.readingPositions;
  final a = db.feedItems;
  // Keep the small progress table first, even with an account index on articles.
  final query = db.select(p).join([crossJoin(a, useColumns: false)])
    ..where(a.id.equalsExp(p.articleId))
    ..addColumns([a.title, a.feedId])
    ..where(accountId == null
        ? a.accountId.isNull()
        : a.accountId.equals(accountId))
    ..orderBy([OrderingTerm.desc(p.updatedMs)])
    ..limit(1);
  final row = await query.getSingleOrNull();
  return row == null
      ? null
      : (row.readTable(p), row.read(a.title)!, row.read(a.feedId)!);
});

class ReadingStore {
  final AppDatabase db;
  final void Function() _changed;
  ReadingStore(this.db, this._changed);

  Future<ReadingPosition?> get(int id) =>
      (db.select(db.readingPositions)..where((p) => p.articleId.equals(id)))
          .getSingleOrNull();

  Future<void> save(ReadingPosition position, int? accountId) async {
    await db.transaction(() async {
      // A sync, sign-out or clear may have deleted the article while it was open.
      final a = db.feedItems;
      final row = await (db.selectOnly(a)
            ..addColumns([a.id])
            ..where(a.id.equals(position.articleId))
            ..where(accountId == null
                ? a.accountId.isNull()
                : a.accountId.equals(accountId)))
          .getSingleOrNull();
      if (row != null) {
        await db.into(db.readingPositions).insertOnConflictUpdate(position);
      }
    });
    _changed();
  }

  Future<void> remove(int id) async {
    await (db.delete(db.readingPositions)..where((p) => p.articleId.equals(id)))
        .go();
    _changed();
  }
}
