import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/storage_cleanup.dart';
import '../../features/podcast_player/listen_plan_schedule.dart';
import '../../features/settings/remote_opml_page.dart';
import 'account_provider.dart';
import 'settings_provider.dart';

const _log = AppLogger('ScheduledTasks');

// The OS can suspend Dart timers. Recheck on launch and resume, even when
// ordinary feed refresh is set to manual. Both schedules have their own opt-in.
final scheduledTasksProvider = Provider.autoDispose<void>((ref) {
  final owner = ref.watch(activeAccountIdProvider).asData;
  final account = ref.watch(accountSwitchProvider);
  if (owner == null ||
      owner.value != account ||
      ref.watch(resettingDataProvider)) {
    return;
  }
  final settingsReady = ref.watch(settingsProvider.select((s) => s.hasValue));
  var active = true;
  Timer? plans;
  Timer? lists;
  var revision = 0;

  Future<void> generate() async {
    final current = ++revision;
    plans?.cancel();
    try {
      if (!await hasActiveListenPlans(account) ||
          !active ||
          current != revision) {
        return;
      }
      plans = Timer(const Duration(minutes: 1), generate);
      if (!settingsReady) return;
      await generateDueListenPlans(account,
          since: ref.read(timelineSinceProvider),
          globalSpeed: ref.read(playbackSpeedProvider));
    } catch (e) {
      _log.warning('Listen plan generation skipped: ${e.runtimeType}');
    }
  }

  Future<void> checkLists() async {
    if (!active) return;
    try {
      await ref.read(remoteOpmlServiceProvider).checkDue(
        notify: (trackingId, count, stillCurrent) async {
          if (!active || !await stillCurrent() || !active) {
            throw StateError('OPML task expired');
          }
          await NotificationService.instance
              .showRemoteOpmlNotification(trackingId: trackingId, count: count);
        },
      );
    } catch (e) {
      _log.warning('OPML check skipped: ${e.runtimeType}');
    }
  }

  listenPlanScheduleRevision.addListener(generate);
  ref.onDispose(() {
    active = false;
    listenPlanScheduleRevision.removeListener(generate);
    plans?.cancel();
    lists?.cancel();
  });
  unawaited(generate());
  if (account == null) {
    final service = ref.watch(remoteOpmlServiceProvider);
    if (!service.isLocal()) return;
    ref.watch(remoteOpmlScheduleRevisionProvider);
    Future<void> schedule() async {
      try {
        if (!await service.hasActiveChecks() || !active) return;
        unawaited(checkLists());
        lists =
            Timer.periodic(const Duration(minutes: 15), (_) => checkLists());
      } catch (e) {
        _log.warning('OPML schedules unavailable: ${e.runtimeType}');
      }
    }

    unawaited(schedule());
  }
});
