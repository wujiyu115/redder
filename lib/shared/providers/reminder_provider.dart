import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../data/services/excerpt_review_service.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/reading_goal_service.dart';
import '../../data/services/storage_cleanup.dart';
import 'account_provider.dart';

/// Reconcile device-wide slots only for a confirmed account, including local
/// mode. A stale read must never restore the previous account's reminders.
final reminderBindingProvider =
    Provider.autoDispose.family<void, bool>((ref, zh) {
  final notifications = NotificationService.instance;
  final owner = ref.watch(activeAccountIdProvider);
  final account = ref.watch(accountSwitchProvider);
  if (ref.watch(resettingDataProvider) ||
      !AppDatabase.isInitialized ||
      owner.isLoading ||
      owner.hasError ||
      owner.valueOrNull != account) {
    unawaited(notifications.cancelReminders());
    return;
  }

  var revision = 0;
  int? minute;
  List<int>? batches;
  void failed(Object error) {
    revision++;
    const AppLogger('Reminders')
        .warning('Cannot read reminders: ${error.runtimeType}');
    batches = null;
    unawaited(notifications.cancelReminders());
  }

  Future<void> refresh() async {
    final current = ++revision;
    try {
      final goal = await ReadingGoalService().load(account);
      final times = await reviewReminderTimes(account);
      if (revision != current) return;
      final daily = goal.dailyReminderEnabled ? goal.dailyReminderMinute : null;
      if (batches == null || minute != daily) {
        unawaited(notifications.setDailyReadingReminder(daily, zh: zh));
      }
      if (!listEquals(batches, times)) {
        unawaited(notifications.setReviewReminders(times, zh: zh));
      }
      minute = daily;
      batches = times;
    } catch (error) {
      if (revision == current) failed(error);
    }
  }

  final db = AppDatabase.instance;
  final changes = db
      .tableUpdates(TableUpdateQuery.onTable(db.homeEntries))
      .listen((_) => unawaited(refresh()), onError: failed);
  ref.onDispose(() {
    revision++;
    unawaited(changes.cancel());
  });
  unawaited(refresh());
});
