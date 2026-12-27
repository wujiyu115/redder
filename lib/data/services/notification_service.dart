import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import '../../core/utils/app_logger.dart';

/// Use calendar days rather than adding 24 hours across DST boundaries.
tz.TZDateTime nextReadingReminder(tz.TZDateTime now, int minute) {
  RangeError.checkValueInInterval(minute, 0, Duration.minutesPerDay - 1);
  final hour = minute ~/ 60;
  for (var day = now.day;; day++) {
    final next = tz.TZDateTime(
        now.location, now.year, now.month, day, hour, minute % 60);
    // Skip a nonexistent spring-forward time without shifting the daily repeat.
    if (next.isAfter(now) && next.hour == hour && next.minute == minute % 60) {
      return next;
    }
  }
}

/// Singleton wrapper around `flutter_local_notifications`.
///
/// Responsible only for showing OS-level local notifications. Callers
/// (e.g. [FeedRefreshService]) are responsible for checking the app-level
/// and per-feed `notificationsEnabled` flags before calling
/// [showArticleNotification] — this service does not gate on settings.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const _log = AppLogger('Notifications');

  static const String _channelId = 'reeder_new_articles';
  static const String _channelName = 'New Articles';
  static const String _channelDescription =
      'Notifications about new articles from your subscriptions.';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// Initializes the plugin without prompting and creates the
  /// Android notification channel. Safe to call multiple times (no-op after
  /// the first success). Failures are logged and swallowed so that a missing
  /// notification setup never blocks app functionality.
  Future<void> initialize() async {
    if (_initialized) return;

    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      // Do NOT request permissions during initialize(): on iOS that suspends
      // on the system permission dialog. Permissions are requested separately
      // via [requestPermissions] so app startup is never blocked.
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const settings = InitializationSettings(
        android: androidInit,
        iOS: iosInit,
        macOS: iosInit,
      );

      final ok = await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: _onNotificationResponse,
      );
      if (ok == null || !ok) {
        _log.warning('initialize: plugin reported not-initialized (ok=$ok)');
      }

      // Create the Android channel (API 26+). No-op on older versions / iOS.
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDescription,
            importance: Importance.defaultImportance,
          ));

      _initialized = true;
      _log.info('initialize: ready (platform=${Platform.operatingSystem})');
    } catch (e, st) {
      _log.error('initialize: failed', error: e, stackTrace: st);
      // Leave _initialized false so a later retry is possible, but never throw.
    }
  }

  /// Requests OS notification permissions (iOS/macOS).
  ///
  /// On iOS/macOS this suspends until the user answers the system permission
  /// dialog, so it MUST NOT be awaited on the app-startup path (doing so
  /// before `runApp` blocks the first frame behind the dialog). Call it
  /// fire-and-forget so the UI renders while the prompt is shown.
  ///
  /// Android 13+ (API 33) gates notifications behind the POST_NOTIFICATIONS
  /// runtime permission. The manifest declares it, but nothing requested it, so
  /// every notification was silently dropped on modern Android.
  Future<bool> requestPermissions() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      final ios = await _plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      final macos = await _plugin
          .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      return ios ?? macos ?? false;
    } catch (e, st) {
      _log.error('requestPermissions: failed', error: e, stackTrace: st);
      return false;
    }
  }

  // Reserve distinct positive Int32 ranges for immediate alerts, reminders
  // and per-list OPML updates. Repeating schedules must keep stable IDs.
  // Keep room for other pending iOS notifications (64 per app).
  static const reviewBatchLimit = 8;
  static const _readingId = 0x3fffffff - reviewBatchLimit;
  static int _idCounter = 0;

  Future<void> showArticleNotification({
    required String title,
    required String body,
    String? payload,
  }) =>
      _show((_idCounter++) % _readingId, title, body,
          payload: payload,
          android: const AndroidNotificationDetails(_channelId, _channelName,
              channelDescription: _channelDescription));

  Future<void> showNotification({
    required String title,
    required String body,
    String? payload,
  }) =>
      _show((_idCounter++) % _readingId, title, body, payload: payload);

  Future<void> showRemoteOpmlNotification(
      {required int trackingId, required int count}) async {
    if (count <= 0) return;
    final zh = PlatformDispatcher.instance.locale.languageCode == 'zh';
    await _show(
        0x40000000 | (trackingId & 0x3fffffff),
        zh ? '订阅列表有更新' : 'Subscription list updated',
        zh
            ? '有 $count 个新订阅源待确认。'
            : '$count new ${count == 1 ? 'feed' : 'feeds'} to review.',
        reportFailure: true);
  }

  Future<void> _show(int id, String title, String body,
      {String? payload,
      bool reportFailure = false,
      AndroidNotificationDetails android = const AndroidNotificationDetails(
          'reeder_updates', 'Updates')}) async {
    if (!_initialized) {
      if (reportFailure) throw StateError('Notifications not initialized');
      return;
    }
    try {
      await _plugin.show(
          id,
          title,
          body,
          NotificationDetails(
              android: android,
              iOS: const DarwinNotificationDetails(),
              macOS: const DarwinNotificationDetails()),
          payload: payload);
    } catch (e) {
      _log.warning('show failed: ${e.runtimeType}');
      if (reportFailure) rethrow;
    }
  }

  static const _timezoneChannel = MethodChannel('reeder/timezone');
  bool _zonesReady = false;
  Future<void> _pending = Future.value();

  Future<tz.Location> _localZone() async {
    if (!_zonesReady) {
      zones.initializeTimeZones();
      _zonesReady = true;
    }
    final name = await _timezoneChannel.invokeMethod<String>('getTimeZone');
    if (name == null || name.isEmpty) {
      throw StateError('Missing local time zone');
    }
    return tz.getLocation(name);
  }

  Future<void> setDailyReadingReminder(int? minute, {required bool zh}) =>
      _replaceReminder(
          _readingId,
          minute,
          zh ? '每日阅读提醒' : 'Daily reading reminder',
          zh ? '留一点时间，继续今天的阅读。' : 'Take a moment to read today.');

  Future<void> setReviewReminders(List<int> times, {required bool zh}) {
    for (var i = 0; i < reviewBatchLimit; i++) {
      _replaceReminder(
          _readingId + 1 + i,
          i < times.length ? times[i] : null,
          zh ? '摘录复习提醒' : 'Review reminder',
          zh ? '有复习卡到期了。' : 'Your review cards are due.');
    }
    return _pending;
  }

  Future<void> cancelReminders() {
    setDailyReadingReminder(null, zh: false);
    return setReviewReminders(const [], zh: false);
  }

  // Serialize replacements so a slow time-zone lookup cannot resurrect a
  // schedule after a later account switch, opt-out or reset.
  Future<void> _replaceReminder(int id, int? value, String title, String body) {
    return _pending = _pending.then((_) async {
      if (!_initialized) return;
      try {
        await _plugin.cancel(id);
        if (value == null) return;
        final zone = await _localZone();
        final daily = id == _readingId;
        final date = daily
            ? nextReadingReminder(tz.TZDateTime.now(zone), value)
            : tz.TZDateTime.fromMillisecondsSinceEpoch(zone, value);
        if (!date.isAfter(DateTime.now())) return;
        await _plugin.zonedSchedule(
            id,
            title,
            body,
            date,
            const NotificationDetails(
                android:
                    AndroidNotificationDetails('reeder_reminders', 'Reminders'),
                iOS: DarwinNotificationDetails(),
                macOS: DarwinNotificationDetails()),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
            matchDateTimeComponents: daily ? DateTimeComponents.time : null);
      } catch (e) {
        _log.warning('reminder $id failed: ${e.runtimeType}');
      }
    });
  }

  /// Clears all delivered notifications (e.g. on app foreground).
  Future<void> clearAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (e) {
      _log.error('clearAll: failed', error: e);
    }
  }

  // Tap handling is out of scope for the new-article flow (no deep link yet);
  // log only so the wiring is visible when it lands.
  static void _onNotificationResponse(NotificationResponse response) {
    _log.info('notification tapped: id=${response.id}');
  }
}
