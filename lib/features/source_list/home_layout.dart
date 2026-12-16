import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/models/feed_item.dart';

// Keep layout changes independent of the article and unread-count queries.
final homeLayoutProvider = FutureProvider.autoDispose.family<HomeLayout, int?>(
  (ref, accountId) async {
    final db = AppDatabase.instance;
    final scope = accountId ?? 0;
    final rows = await (db.select(db.homeEntries)
          ..where((row) => row.scope.equals(scope))
          ..orderBy([(row) => OrderingTerm.asc(row.id)]))
        .get();
    return HomeLayout._(scope, rows);
  },
);

enum HomeSection { reading, content, pinned, feeds, tags, filters }

class HomeLayout {
  final int _scope;
  final Set<String> pins = {};
  final Set<String> _options = {};

  HomeLayout._(this._scope, List<HomeEntry> rows) {
    for (final row in rows) {
      if (row.name.startsWith('pin:')) {
        pins.add(row.name.substring(4));
      } else {
        _options.add(row.name);
      }
    }
  }

  bool visible(SmartList list) => !_options.contains(list.timeline);
  Future<void> setVisible(SmartList list, bool visible) => _set(list.timeline, !visible);
  bool get showCounts => !_options.contains('hideCounts');
  bool expanded(HomeSection section) => !_options.contains(section.name);

  Future<void> setPinned(String timeline, bool pinned) =>
      _set('pin:$timeline', pinned);
  Future<void> toggleCounts() => _set('hideCounts', showCounts);
  Future<void> toggleSection(HomeSection section) =>
      _set(section.name, expanded(section));

  Future<void> _set(String name, bool enabled) async {
    final db = AppDatabase.instance;
    if (enabled) {
      await db.into(db.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: _scope, name: name),
            mode: InsertMode.insertOrIgnore,
          );
    } else {
      await (db.delete(db.homeEntries)
            ..where((row) => row.scope.equals(_scope) & row.name.equals(name)))
          .go();
    }
  }
}
