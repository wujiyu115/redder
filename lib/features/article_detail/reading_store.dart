import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/services/reading_position_auto_sync.dart';
import '../../data/services/reading_position_tombstone.dart';
import '../source_list/source_list_controller.dart';

class _ReadingLifecycle with WidgetsBindingObserver {
  _ReadingLifecycle(this.auto);
  final ReadingPositionAutoSync auto;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(auto.syncNow());
  }
}

final readingPositionLifecycleProvider = Provider.autoDispose<void>((ref) {
  final auto = ref.watch(readingPositionAutoSyncProvider);
  auto.onApplied = () => ref.invalidate(continueReadingProvider);
  final listener = _ReadingLifecycle(auto);
  WidgetsBinding.instance.addObserver(listener);
  ref.onDispose(() {
    WidgetsBinding.instance.removeObserver(listener);
    auto.onApplied = null;
  });
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (auto.onApplied != null) unawaited(auto.syncNow());
  });
});

final readingStoreProvider = Provider((ref) {
  var active = true;
  ref.onDispose(() => active = false);
  final autoSync = ref.read(readingPositionAutoSyncProvider);
  return ReadingStore(
    AppDatabase.instance,
    () {
      if (active) ref.invalidate(continueReadingProvider);
    },
    onPositionChanged: (accountId) {
      if (active) unawaited(autoSync.readingEnded(accountId));
    },
  );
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
  final void Function(int? accountId)? _onPositionChanged;
  ReadingStore(this.db, this._changed,
      {void Function(int? accountId)? onPositionChanged})
      : _onPositionChanged = onPositionChanged;

  Future<ReadingPosition?> get(int id) =>
      (db.select(db.readingPositions)..where((p) => p.articleId.equals(id)))
          .getSingleOrNull();

  Future<void> save(ReadingPosition position, int? accountId) async {
    await ReadingPositionTombstones.ensure(db);
    final saved = await db.transaction(() async {
      // A sync, sign-out or clear may have deleted the article while it was open.
      final a = db.feedItems;
      final row = await (db.selectOnly(a)
            ..addColumns([a.id])
            ..where(a.id.equals(position.articleId))
            ..where(accountId == null
                ? a.accountId.isNull()
                : a.accountId.equals(accountId)))
          .getSingleOrNull();
      if (row == null ||
          ((await get(position.articleId))?.updatedMs ?? 0) >
              position.updatedMs) {
        return false;
      }
      final tombstone = await db.customSelect(
          'SELECT deleted_ms FROM ${ReadingPositionTombstones.table} '
          'WHERE article_id = ?',
          variables: [Variable(position.articleId)]).getSingleOrNull();
      if (tombstone != null &&
          tombstone.read<int>('deleted_ms') >= position.updatedMs) {
        return false;
      }
      await db.into(db.readingPositions).insertOnConflictUpdate(position);
      if (tombstone != null) {
        await ReadingPositionTombstones.clear(db, position.articleId);
      }
      return true;
    });
    if (!saved) return;
    _changed();
    _onPositionChanged?.call(accountId);
  }

  Future<void> remove(int id) async {
    final a = db.feedItems;
    final article = await (db.selectOnly(a)
          ..addColumns([a.accountId])
          ..where(a.id.equals(id)))
        .getSingleOrNull();
    if (article == null) return;
    await ReadingPositionTombstones.ensure(db);
    final removed = await db.transaction(() async {
      final count = await (db.delete(db.readingPositions)
            ..where((p) => p.articleId.equals(id)))
          .go();
      await ReadingPositionTombstones.record(
          db, id, DateTime.now().millisecondsSinceEpoch);
      return count;
    });
    if (removed > 0) _changed();
    _onPositionChanged?.call(article.read(a.accountId));
  }
}
