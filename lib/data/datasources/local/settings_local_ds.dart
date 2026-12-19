import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

/// Local data source for AppSettings using Drift.
///
/// Manages a singleton settings record (id = 0).
/// Provides read/write access to all application settings.
class SettingsLocalDataSource {
  final AppDatabase? _dbOverride;

  SettingsLocalDataSource({AppDatabase? db}) : _dbOverride = db;

  AppDatabase get _db => _dbOverride ?? AppDatabase.instance;

  /// Gets the current settings, creating defaults if none exist.
  Future<AppSettingsTableData> getSettings() async {
    final query = _db.select(_db.appSettingsTable)
      ..where((t) => t.id.equals(0));
    final settings = await query.getSingleOrNull();
    if (settings != null) return settings;

    // A racing first launch must never overwrite a saved layout.
    await _db.into(_db.appSettingsTable).insert(
          AppSettingsTableCompanion.insert(
            id: const Value(0),
            fontSizeLevel: const Value(4),
            lineHeightLevel: const Value(3),
            readingLayout: const Value('{}'),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    return (await query.getSingle());
  }

  /// Saves the settings (upsert with id = 0).
  Future<void> saveSettings(AppSettingsTableCompanion settings) {
    return _db.into(_db.appSettingsTable).insertOnConflictUpdate(
          settings,
        );
  }

  /// Updates a single setting value using a modifier function.
  ///
  /// The modifier receives the current settings data and returns
  /// a companion with the fields to update.
  Future<AppSettingsTableData> updateSettings(
    AppSettingsTableCompanion Function(AppSettingsTableData current) modifier,
  ) =>
      _db.transaction(() async {
        final current = await getSettings();
        final companion = modifier(current);
        await (_db.update(_db.appSettingsTable)..where((t) => t.id.equals(0)))
            .write(companion);
        return getSettings();
      });

  /// Resets all settings to defaults.
  Future<AppSettingsTableData> resetToDefaults() => _db.transaction(() async {
        await _db.delete(_db.podcastPreferences).go();
        await (_db.delete(_db.homeEntries)
              ..where((t) => t.name.like('pin:%').not()))
            .go();
        await (_db.delete(_db.appSettingsTable)..where((t) => t.id.equals(0)))
            .go();
        return getSettings();
      });

  /// Watches settings for changes.
  Stream<AppSettingsTableData> watchSettings() {
    final query = _db.select(_db.appSettingsTable)
      ..where((t) => t.id.equals(0));
    return query.watchSingle();
  }
}
