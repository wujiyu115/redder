import 'package:drift/drift.dart';

/// A pinned timeline or a non-default home display preference.
class HomeEntries extends Table {
  // Insertion order is the display order of shortcuts.
  IntColumn get id => integer().autoIncrement()();
  // SQLite treats NULLs as distinct in unique keys. Zero denotes local mode.
  IntColumn get scope => integer()();
  TextColumn get name => text()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {name, scope},
      ];
}
