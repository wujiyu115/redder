import 'package:drift/drift.dart';

@DataClassName('EpisodeProgress')
class ListeningPositions extends Table {
  IntColumn get articleId => integer()();
  IntColumn get positionMs => integer()();
  IntColumn get durationMs => integer()();
  BoolColumn get completed => boolean()();
  IntColumn get updatedMs => integer()();

  @override
  Set<Column> get primaryKey => {articleId};
}
