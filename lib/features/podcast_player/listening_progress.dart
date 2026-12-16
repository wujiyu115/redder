import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../source_list/source_list_controller.dart';

final episodeProgressProvider =
    FutureProvider.autoDispose.family<EpisodeProgress?, int>((ref, id) {
  final db = AppDatabase.instance;
  return (db.select(db.listeningPositions)
        ..where((p) => p.articleId.equals(id)))
      .getSingleOrNull();
});

final continueListeningProvider = FutureProvider.autoDispose
    .family<({int id, String title, String url, int positionMs})?, int?>(
        (ref, account) async {
  ref.watch(sourceListControllerProvider.select((s) => s.valueOrNull?.feeds));
  final db = AppDatabase.instance;
  final p = db.listeningPositions;
  final a = db.feedItems;
  // Keep the small progress table first, even with an account index on articles.
  final query = db.select(p).join([crossJoin(a, useColumns: false)])
    ..where(a.id.equalsExp(p.articleId))
    ..addColumns([a.title, a.audioUrl])
    ..where(
        account == null ? a.accountId.isNull() : a.accountId.equals(account))
    ..where(p.completed.equals(false) &
        p.positionMs.isBiggerThanValue(0) &
        a.audioUrl.isNotNull())
    ..orderBy([OrderingTerm.desc(p.updatedMs)])
    ..limit(1);
  final row = await query.getSingleOrNull();
  return row == null
      ? null
      : (
          id: row.read(p.articleId)!,
          title: row.read(a.title)!,
          url: row.read(a.audioUrl)!,
          positionMs: row.read(p.positionMs)!
        );
});

Future<void> saveListeningProgress(
    EpisodeProgress progress, int? account) async {
  await AppDatabase.instance.customStatement('''
    INSERT OR REPLACE INTO listening_positions(article_id, position_ms, duration_ms, completed, updated_ms)
    SELECT id, ?, ?, ?, ? FROM feed_items WHERE id = ? AND account_id IS ?
  ''', [
    progress.positionMs,
    progress.durationMs,
    progress.completed ? 1 : 0,
    progress.updatedMs,
    progress.articleId,
    account
  ]);
}
