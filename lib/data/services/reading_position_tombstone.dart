import '../../core/database/app_database.dart';

/// Local progress deletions keyed by article id. Kept in a small auxiliary
/// table so a completed article cannot be restored by an older remote record.
class ReadingPositionTombstones {
  static const table = 'reading_position_tombstones';

  static Future<void> ensure(AppDatabase db) =>
      db.customStatement('CREATE TABLE IF NOT EXISTS $table '
          '(article_id INTEGER PRIMARY KEY, deleted_ms INTEGER NOT NULL)');

  static Future<void> record(
      AppDatabase db, int articleId, int deletedMs) async {
    await ensure(db);
    await db.customStatement(
        'INSERT INTO $table(article_id, deleted_ms) VALUES (?, ?) '
        'ON CONFLICT(article_id) DO UPDATE SET deleted_ms = '
        'CASE WHEN excluded.deleted_ms > deleted_ms '
        'THEN excluded.deleted_ms ELSE deleted_ms END',
        [articleId, deletedMs]);
  }

  static Future<void> clear(AppDatabase db, int articleId) async {
    await ensure(db);
    await db.customStatement(
        'DELETE FROM $table WHERE article_id = ?', [articleId]);
  }
}
