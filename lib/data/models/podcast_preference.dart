import 'package:drift/drift.dart';

class PodcastPreferences extends Table {
  IntColumn get feedId => integer()();
  RealColumn get speed => real().nullable()();
  IntColumn get intro => integer().withDefault(const Constant(0))();
  IntColumn get outro => integer().withDefault(const Constant(0))();
  IntColumn get rewind => integer().withDefault(const Constant(0))();
  BoolColumn get autoQueue => boolean().withDefault(const Constant(false))();
  IntColumn get downloadLimit => integer().withDefault(const Constant(0))();
  BoolColumn get cleanPlayed => boolean().withDefault(const Constant(false))();
  BoolColumn get skipSilence => boolean().withDefault(const Constant(false))();
  BoolColumn get enhanceVoice => boolean().withDefault(const Constant(false))();
  BoolColumn get levelVolume => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {feedId};
}
