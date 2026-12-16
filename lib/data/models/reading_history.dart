import 'package:drift/drift.dart';

@DataClassName('HistoryVisit')
class ReadingHistory extends Table {
  IntColumn get articleId => integer()();
  TextColumn get day => text()();
  IntColumn get openedMs => integer()();

  @override
  Set<Column> get primaryKey => {articleId, day};
}
