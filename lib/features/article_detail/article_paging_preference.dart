import 'package:drift/drift.dart' show BooleanExpressionOperators, InsertMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_toast.dart';

const _name = 'pagedReading';

final articlePagingProvider =
    FutureProvider.autoDispose.family<bool, int>((ref, scope) async {
  final db = AppDatabase.instance;
  final row = await (db.select(db.homeEntries)
        ..where((e) => e.scope.equals(scope) & e.name.equals(_name)))
      .getSingleOrNull();
  return row != null;
});

Future<void> setArticlePaging(WidgetRef ref, int scope, bool enabled) async {
  final context = ref.context;
  final db = AppDatabase.instance;
  try {
    if (enabled) {
      await db.into(db.homeEntries).insert(
          HomeEntriesCompanion.insert(scope: scope, name: _name),
          mode: InsertMode.insertOrIgnore);
    } else {
      await (db.delete(db.homeEntries)
            ..where((e) => e.scope.equals(scope) & e.name.equals(_name)))
          .go();
    }
    if (context.mounted) ref.invalidate(articlePagingProvider(scope));
  } catch (_) {
    if (context.mounted) {
      ReederToast.show(context, AppLocalizations.of(context)!.error,
          isError: true);
    }
  }
}
