import 'package:drift/drift.dart';

class QueuedEpisodes extends Table {
  IntColumn get articleId => integer()();
  IntColumn get sortOrder => integer()();

  @override
  Set<Column> get primaryKey => {articleId};
}
