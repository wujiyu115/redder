import 'package:drift/drift.dart';

// The owning feed item supplies the account and is unique across accounts.
class ReadingPositions extends Table {
  IntColumn get articleId => integer()();
  RealColumn get fraction => real()();
  TextColumn get anchor => text().nullable()();
  RealColumn get anchorOffset => real()();
  BoolColumn get readerView => boolean()();
  IntColumn get updatedMs => integer()();

  @override
  Set<Column> get primaryKey => {articleId};
}
