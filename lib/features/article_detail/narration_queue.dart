import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';

const _prefix = 'narration:';

class NarrationQueue {
  const NarrationQueue._();

  static Future<List<int>> list(int? accountId) async {
    final rows =
        await (AppDatabase.instance.select(AppDatabase.instance.homeEntries)
              ..where((row) =>
                  row.scope.equals(accountId ?? 0) & row.name.like('$_prefix%'))
              ..orderBy([(row) => OrderingTerm.asc(row.id)]))
            .get();
    return rows
        .map((row) => int.tryParse(row.name.substring(_prefix.length)))
        .whereType<int>()
        .toList();
  }

  static Future<bool> add(int? accountId, int articleId) async {
    await AppDatabase.instance.into(AppDatabase.instance.homeEntries).insert(
          HomeEntriesCompanion.insert(
            scope: accountId ?? 0,
            name: '$_prefix$articleId',
          ),
          mode: InsertMode.insertOrIgnore,
        );
    return true;
  }

  static Future<void> remove(int? accountId, int articleId) async {
    await (AppDatabase.instance.delete(AppDatabase.instance.homeEntries)
          ..where((row) =>
              row.scope.equals(accountId ?? 0) &
              row.name.equals('$_prefix$articleId')))
        .go();
  }

  static Future<void> reorder(int? accountId, List<int> articleIds) async {
    final db = AppDatabase.instance;
    await db.transaction(() async {
      await clear(accountId);
      for (final id in articleIds) {
        await add(accountId, id);
      }
    });
  }

  static Future<void> clear(int? accountId) async {
    await (AppDatabase.instance.delete(AppDatabase.instance.homeEntries)
          ..where((row) =>
              row.scope.equals(accountId ?? 0) &
              row.name.like('$_prefix%') &
              row.name.like('$_prefix{%').not()))
        .go();
  }
}
