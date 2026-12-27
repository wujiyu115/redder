import 'dart:convert';

import '../../core/database/app_database.dart';
import '../models/tag.dart';
import '../repositories/tag_repository.dart';

// Built-ins belong to the installation, even when their items belong to a login.
Future<Map<String, int>> backupBuiltInTags(AppDatabase db) async => {
      for (final tag in await (db.select(db.tags)
            ..where((t) => t.isBuiltIn.equals(true)))
          .get())
        tag.name: tag.id,
    };

Future<Set<int>> restoreBuiltInTags(
  AppDatabase db,
  Map<String, dynamic> tables,
  Object? builtInTags, {
  required bool legacy,
}) async {
  const invalid = FormatException('Invalid built-in tag reference');
  final tags = tables['tags'];
  if (tags is! List) throw invalid;
  final source = <int, String>{};
  void register(Object? name, Object? id) {
    if (id is! int ||
        id <= 0 ||
        name is! String ||
        !const {
          TagNames.laterName,
          TagNames.bookmarksName,
          TagNames.favoritesName
        }.contains(name) ||
        source.containsKey(id) ||
        source.containsValue(name)) {
      throw invalid;
    }
    source[id] = name;
  }

  if (!legacy) {
    if (builtInTags is! Map) throw invalid;
    builtInTags.forEach(register);
  }
  tags.removeWhere((tag) {
    if (tag is! Map || tag['is_built_in'] is! int) throw invalid;
    if (tag['is_built_in'] == 0) return false;
    if (!legacy || tag['is_built_in'] != 1 || tag['account_id'] != null) {
      throw invalid;
    }
    register(tag['name'], tag['id']);
    return true;
  });
  if (source.isEmpty) return {};
  final custom = {for (final tag in tags) tag['id']};
  if (source.keys.any(custom.contains)) throw invalid;
  var local = await backupBuiltInTags(db);
  if (!local.keys.toSet().containsAll(source.values)) {
    await TagRepository(db: db).initializeBuiltInTags();
    local = await backupBuiltInTags(db);
  }
  final ids = {for (final e in source.entries) e.key: local[e.value]!};
  int remap(Object? id) {
    if (id is! int || (!ids.containsKey(id) && !custom.contains(id))) {
      throw invalid;
    }
    return ids[id] ?? id;
  }

  for (final table in [
    'tagged_items',
    'filters',
    'scroll_positions',
    'home_entries'
  ]) {
    final rows = tables[table];
    if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) {
      throw invalid;
    }
  }
  for (final row in tables['tagged_items'] as List) {
    row['tag_id'] = remap(row['tag_id']);
  }
  for (final row in tables['filters'] as List) {
    if (row['saved_search'] == null) continue;
    final search = jsonDecode(row['saved_search']);
    if (search['tag'] != null) {
      search['tag'] = remap(search['tag']);
      row['saved_search'] = jsonEncode(search);
    }
  }
  String rewrite(String value) => value.replaceFirstMapped(
      RegExp(r'^(pin:|\d+/)tag_(\d+)(?=/|$)'),
      (m) => '${m[1]}tag_${remap(int.tryParse(m[2]!))}');
  for (final row in tables['scroll_positions'] as List) {
    row['timeline_id'] = rewrite(row['timeline_id']);
  }
  for (final row in tables['home_entries'] as List) {
    final name = row['name'];
    if (name is! String) throw invalid;
    if (name.startsWith('filter_action:')) {
      // Built-in Later uses a separate flag. Explicit targets must be custom.
      final action =
          jsonDecode(utf8.decode(base64.decode(name.split(':').last)));
      if (!(action['tagIds'] as List).every(custom.contains)) throw invalid;
    } else if (name.startsWith('pin:')) {
      row['name'] = rewrite(name);
    }
  }
  return ids.values.toSet();
}
