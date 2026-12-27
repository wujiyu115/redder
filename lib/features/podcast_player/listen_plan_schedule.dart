import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../core/database/app_database.dart';
import 'listen_plan.dart';

/// The foreground timer only needs to run while this account has schedules.
final listenPlanScheduleRevision = ValueNotifier<int>(0);

const _prefix = 'listen-plan:';

String _date(DateTime date) => date.toIso8601String().split('T').first;

class StaleListenPlan implements Exception {
  const StaleListenPlan();
}

class SavedListenPlan {
  SavedListenPlan._(this._row, this._data);

  final HomeEntry _row;
  final Map<String, dynamic> _data;

  int get id => _row.id;
  String get name => _data['name'] as String;
  int get minutes => _data['minutes'] as int;
  int? get minuteOfDay => _data['time'] as int?;
  List<int> get articleIds => List<int>.from(_data['ids'] as List);
  List<int>? get draftIds =>
      _data['draft'] == null ? null : List<int>.from(_data['draft'] as List);
  bool get edited => _data['edited'] == true;
  String? get lastRun => _data['lastRun'] as String?;
  bool get active => minuteOfDay != null && !edited;

  static SavedListenPlan? _parse(HomeEntry row) {
    if (!row.name.startsWith(_prefix)) return null;
    try {
      final data = jsonDecode(row.name.substring(_prefix.length))
          as Map<String, dynamic>;
      final plan = SavedListenPlan._(row, data);
      final time = plan.minuteOfDay;
      if (plan.name.trim().isEmpty ||
          plan.minutes < 1 ||
          plan.minutes > 1440 ||
          time != null && (time < 0 || time >= 1440) ||
          data['start'] is! String ||
          data['ids'] is! List ||
          (data['ids'] as List).any((id) => id is! int) ||
          (data['draft'] as List?)?.any((id) => id is! int) == true ||
          (data['lastRun'] != null && data['lastRun'] is! String)) {
        return null;
      }
      return plan;
    } catch (_) {
      // A damaged local row must not block other schedules.
      return null;
    }
  }

  String? _dueDay(DateTime now) {
    if (!active) return null;
    final today = now.hour * 60 + now.minute >= minuteOfDay!;
    final day = _date(today ? now : DateTime(now.year, now.month, now.day - 1));
    if (day.compareTo(_data['start'] as String) < 0 ||
        day.compareTo(lastRun ?? '') <= 0) {
      return null;
    }
    return day;
  }
}

/// Each named mix and its latest automatic draft share a stable row id.
class ListenPlanStore {
  ListenPlanStore(this.account, {AppDatabase? db})
      : _db = db ?? AppDatabase.instance;

  final int? account;
  final AppDatabase _db;

  SimpleSelectStatement<$HomeEntriesTable, HomeEntry> _query() =>
      _db.select(_db.homeEntries)
        ..where((e) => e.scope.equals(account ?? 0) & e.name.like('$_prefix%'))
        ..orderBy([(e) => OrderingTerm.desc(e.id)]);

  List<SavedListenPlan> _decode(List<HomeEntry> rows) =>
      rows.map(SavedListenPlan._parse).whereType<SavedListenPlan>().toList();

  Future<List<SavedListenPlan>> list() async => _decode(await _query().get());

  Future<SavedListenPlan> save(String name, int minutes, List<int> articleIds,
      {int? minuteOfDay, DateTime? now}) async {
    if (name.trim().isEmpty) throw ArgumentError.value(name);
    RangeError.checkValueInInterval(minutes, 1, 1440);
    if (minuteOfDay != null) {
      RangeError.checkValueInInterval(minuteOfDay, 0, 1439);
    }
    final data = {
      'name': name.trim(),
      'minutes': minutes,
      'time': minuteOfDay,
      'start': _date(now ?? DateTime.now()),
      'ids': articleIds.toSet().toList(),
    };
    final encoded = '$_prefix${jsonEncode(data)}';
    final id = await _db.into(_db.homeEntries).insert(
        HomeEntriesCompanion.insert(scope: account ?? 0, name: encoded));
    if (minuteOfDay != null) listenPlanScheduleRevision.value++;
    return SavedListenPlan._(
        HomeEntry(id: id, scope: account ?? 0, name: encoded), data);
  }

  // The exact serialized row is the version shown in the editor or dialog.
  Expression<bool> _matches($HomeEntriesTable e, SavedListenPlan plan) =>
      e.scope.equals(account ?? 0) &
      e.id.equals(plan.id) &
      e.name.equals(plan._row.name);

  Future<SavedListenPlan?> _update(
      SavedListenPlan plan, Map<String, Object?> changes) async {
    final data = {...plan._data, ...changes};
    final name = '$_prefix${jsonEncode(data)}';
    final count = await (_db.update(_db.homeEntries)
          ..where((e) => _matches(e, plan)))
        .write(HomeEntriesCompanion(name: Value(name)));
    return count == 0
        ? null
        : SavedListenPlan._(plan._row.copyWith(name: name), data);
  }

  Future<SavedListenPlan> edit(SavedListenPlan plan, List<int> articleIds,
      {required bool draft}) async {
    if (draft && plan.draftIds == null) throw const StaleListenPlan();
    final ids = articleIds.toSet().toList();
    final updated = await _update(
        plan, draft ? {'draft': ids, 'edited': true} : {'ids': ids});
    if (updated == null) throw const StaleListenPlan();
    if (draft) listenPlanScheduleRevision.value++;
    return updated;
  }

  Future<SavedListenPlan?> delete(SavedListenPlan plan,
      {required bool draft}) async {
    SavedListenPlan? remaining;
    if (draft) {
      if (plan.draftIds == null) throw const StaleListenPlan();
      remaining = await _update(plan, {'draft': null, 'edited': false});
      if (remaining == null) throw const StaleListenPlan();
    } else {
      final count = await (_db.delete(_db.homeEntries)
            ..where((e) => _matches(e, plan)))
          .go();
      if (count == 0) throw const StaleListenPlan();
    }
    listenPlanScheduleRevision.value++;
    return remaining;
  }
}

Future<bool> hasActiveListenPlans(int? account, {AppDatabase? db}) async =>
    (await ListenPlanStore(account, db: db).list()).any((plan) => plan.active);

/// Catch up only the latest local daily occurrence. [since] is the inclusive
/// publication cutoff used by the timeline. Never appends or starts playback.
Future<int> generateDueListenPlans(int? account,
    {DateTime? now,
    DateTime? since,
    double globalSpeed = 1.0,
    AppDatabase? db}) async {
  final store = ListenPlanStore(account, db: db);
  final at = now ?? DateTime.now();
  final service = ListenPlanService(account,
      db: db, since: since, globalSpeed: globalSpeed);
  var count = 0;
  for (final plan in await store.list()) {
    final day = plan._dueDay(at);
    if (day == null) continue;
    final generated = await service.generate(plan.minutes);
    final updated = await store._update(plan, {
      'lastRun': day,
      'draft': [for (final episode in generated.episodes) episode.articleId],
    });
    if (updated != null) count++;
  }
  return count;
}
