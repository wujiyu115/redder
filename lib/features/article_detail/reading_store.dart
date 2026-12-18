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

typedef ReadingResume = ({
  int id,
  int feedId,
  String title,
  double fraction,
  bool readerView,
  int updatedMs,
});

final continueReadingProvider = FutureProvider.autoDispose
    .family<List<ReadingResume>, int?>((ref, accountId) async {
  ref.watch(sourceListControllerProvider.select((s) => s.valueOrNull?.feeds));
  final db = AppDatabase.instance;
  final p = db.readingPositions;
  final a = db.feedItems;
  // Keep the small progress table first, even with an account index on articles.
  final query = db.selectOnly(p).join([crossJoin(a, useColumns: false)])
    ..where(a.id.equalsExp(p.articleId))
    ..addColumns(
        [p.articleId, p.fraction, p.readerView, p.updatedMs, a.title, a.feedId])
    ..where(accountId == null
        ? a.accountId.isNull()
        : a.accountId.equals(accountId))
    ..orderBy([OrderingTerm.desc(p.updatedMs), OrderingTerm.desc(p.articleId)]);
  return query
      .map((row) => (
            id: row.read(p.articleId)!,
            feedId: row.read(a.feedId)!,
            title: row.read(a.title)!,
            fraction: row.read(p.fraction)!,
            readerView: row.read(p.readerView)!,
            updatedMs: row.read(p.updatedMs)!,
          ))
      .get();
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
