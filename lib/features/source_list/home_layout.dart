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

// Home dismissals are independent of playback order and saved positions.
enum ResumeShortcut {
  reading,
  listening;

  String _key(int? itemId) => 'dismissed:$name:${itemId ?? 'all'}';

  Future<void> dismiss(int? accountId, {int? itemId, int? updatedMs}) async {
    final db = AppDatabase.instance;
    final scope = accountId ?? 0;
    final key = _key(itemId);
    final pattern = itemId == null ? 'dismissed:$name:%' : '$key:%';
    final through = updatedMs ?? DateTime.now().millisecondsSinceEpoch;
    await db.transaction(() async {
      await (db.delete(db.homeEntries)
            ..where((row) => row.scope.equals(scope) & row.name.like(pattern)))
          .go();
      await db.into(db.homeEntries).insert(
          HomeEntriesCompanion.insert(scope: scope, name: '$key:$through'));
    });
  }
}

class HomeLayout {
  final int _scope;
  final Set<String> pins = {};
  final Set<String> _options = {};
  final Map<String, int> _dismissed = {};

  HomeLayout._(this._scope, List<HomeEntry> rows) {
    for (final row in rows) {
      if (row.name.startsWith('pin:')) {
        pins.add(row.name.substring(4));
      } else if (row.name.startsWith('dismissed:')) {
        final split = row.name.lastIndexOf(':');
        final time = int.tryParse(row.name.substring(split + 1));
        if (time != null) _dismissed[row.name.substring(0, split)] = time;
      } else {
        _options.add(row.name);
      }
    }
  }

  bool showResume(ResumeShortcut shortcut, int itemId, int updatedMs) =>
      updatedMs > (_dismissed[shortcut._key(null)] ?? -1) &&
      updatedMs > (_dismissed[shortcut._key(itemId)] ?? -1);

  bool visible(SmartList list) => !_options.contains(list.timeline);
  Future<void> setVisible(SmartList list, bool visible) =>
      _set(list.timeline, !visible);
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
