import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';

/// Per-account daily reading goal and completion reminder preference.
class ReadingGoalSettings {
  const ReadingGoalSettings({
    this.dailyMinutes = ReadingGoalService.defaultDailyMinutes,
    this.reminderEnabled = false,
    this.dailyReminderEnabled = false,
    this.dailyReminderMinute = 20 * 60,
  });

  final int dailyMinutes;
  final bool reminderEnabled;

  final bool dailyReminderEnabled;
  final int dailyReminderMinute;

  ReadingGoalSettings copyWith(
          {int? dailyMinutes,
          bool? reminderEnabled,
          bool? dailyReminderEnabled,
          int? dailyReminderMinute}) =>
      ReadingGoalSettings(
        dailyMinutes: dailyMinutes ?? this.dailyMinutes,
        reminderEnabled: reminderEnabled ?? this.reminderEnabled,
        dailyReminderEnabled: dailyReminderEnabled ?? this.dailyReminderEnabled,
        dailyReminderMinute: dailyReminderMinute ?? this.dailyReminderMinute,
      );
}

/// Today's foreground reading time against the account's goal.
class ReadingGoalProgress {
  const ReadingGoalProgress({
    required this.readMs,
    required this.goalMinutes,
  });

  final int readMs;
  final int goalMinutes;

  int get readMinutes => readMs ~/ Duration.millisecondsPerMinute;

  double get fraction {
    if (goalMinutes <= 0) return 1;
    return (readMs / (goalMinutes * Duration.millisecondsPerMinute))
        .clamp(0.0, 1.0);
  }

  bool get completed => readMs >= goalMinutes * Duration.millisecondsPerMinute;

  int get remainingMinutes {
    final remaining = goalMinutes * Duration.millisecondsPerMinute - readMs;
    if (remaining <= 0) return 0;
    return (remaining / Duration.millisecondsPerMinute).ceil();
  }
}

/// Persists the goal in `home_entries` and reads progress from foreground
/// `usage_totals.read_ms`, so bulk mark-read and background time never count.
class ReadingGoalService {
  ReadingGoalService({AppDatabase? db, DateTime Function()? now})
      : _dbOverride = db,
        _now = now ?? DateTime.now;

  static const defaultDailyMinutes = 20;
  static const minuteOptions = [10, 15, 20, 30, 45, 60, 90];
  static const _prefix = 'reading_goal:';
  static const _notifiedPrefix = 'reading_goal_notified:';

  final AppDatabase? _dbOverride;
  final DateTime Function() _now;
  late final AppDatabase _db = _dbOverride ?? AppDatabase.instance;

  static int _scope(int? accountId) => accountId ?? 0;

  static String _day(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year.toString().padLeft(4, '0')}-${two(time.month)}-${two(time.day)}';
  }

  ReadingGoalSettings _parse(String? name) {
    if (name == null || !name.startsWith(_prefix)) {
      return const ReadingGoalSettings();
    }
    final parts = name.substring(_prefix.length).split(':');
    final minutes = int.tryParse(parts.first);
    if (minutes == null || minutes < 1 || minutes > Duration.minutesPerDay) {
      return const ReadingGoalSettings();
    }
    final minute = parts.length > 3 ? int.tryParse(parts[3]) : null;
    final valid =
        minute != null && minute >= 0 && minute < Duration.minutesPerDay;
    return ReadingGoalSettings(
      dailyReminderEnabled: valid && parts[2] == '1',
      dailyReminderMinute:
          valid ? minute : const ReadingGoalSettings().dailyReminderMinute,
      dailyMinutes: minutes,
      reminderEnabled: parts.length > 1 && parts[1] == '1',
    );
  }

  Future<ReadingGoalSettings> load(int? account) async {
    final entry = await (_db.select(_db.homeEntries)
          ..where(
              (t) => t.scope.equals(_scope(account)) & t.name.like('$_prefix%'))
          ..limit(1))
        .getSingleOrNull();
    return _parse(entry?.name);
  }

  Future<void> save(int? account, ReadingGoalSettings settings) async {
    RangeError.checkValueInInterval(settings.dailyReminderMinute, 0,
        Duration.minutesPerDay - 1, 'dailyReminderMinute');
    final minutes = settings.dailyMinutes;
    if (minutes < 1 || minutes > Duration.minutesPerDay) {
      throw ArgumentError.value(minutes, 'dailyMinutes');
    }
    final scope = _scope(account);
    final schedule = settings.dailyReminderEnabled ||
            settings.dailyReminderMinute !=
                const ReadingGoalSettings().dailyReminderMinute
        ? ':${settings.dailyReminderEnabled ? 1 : 0}:${settings.dailyReminderMinute}'
        : '';
    await _db.transaction(() async {
      await (_db.delete(_db.homeEntries)
            ..where((t) => t.scope.equals(scope) & t.name.like('$_prefix%')))
          .go();
      await _db.into(_db.homeEntries).insert(HomeEntriesCompanion.insert(
            scope: scope,
            name:
                '$_prefix$minutes:${settings.reminderEnabled ? 1 : 0}$schedule',
          ));
    });
  }

  Future<ReadingGoalProgress> todayProgress(int? account) async {
    final settings = await load(account);
    return _progress(account, settings, _day(_now()));
  }

  Future<ReadingGoalProgress> _progress(
      int? account, ReadingGoalSettings settings, String day) async {
    final row = await _db.customSelect(
      'SELECT COALESCE(SUM(read_ms),0) AS read_ms FROM usage_totals '
      'WHERE scope=? AND day=?',
      variables: [Variable(_scope(account)), Variable(day)],
    ).getSingle();
    return ReadingGoalProgress(
      readMs: row.read<int>('read_ms'),
      goalMinutes: settings.dailyMinutes,
    );
  }

  /// Returns today's completed goal once when reminders are enabled, marking
  /// the day as notified so later reading sessions stay quiet.
  Future<ReadingGoalProgress?> claimCompletionReminder(int? account) async {
    final settings = await load(account);
    if (!settings.reminderEnabled) return null;
    final day = _day(_now());
    final progress = await _progress(account, settings, day);
    if (!progress.completed) return null;
    final scope = _scope(account);
    final key = '$_notifiedPrefix$day';
    return _db.transaction<ReadingGoalProgress?>(() async {
      final inserted = await _db.customUpdate(
        'INSERT OR IGNORE INTO home_entries(scope,name) VALUES(?,?)',
        variables: [Variable(scope), Variable(key)],
      );
      if (inserted == 0) return null;
      await (_db.delete(_db.homeEntries)
            ..where((t) =>
                t.scope.equals(scope) &
                t.name.like('$_notifiedPrefix%') &
                t.name.isSmallerThanValue(key)))
          .go();
      return progress;
    });
  }
}
