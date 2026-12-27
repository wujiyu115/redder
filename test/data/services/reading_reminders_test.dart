import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/excerpt_review_service.dart';
import 'package:reeder/data/services/notification_service.dart';
import 'package:reeder/data/services/reading_goal_service.dart';
import 'package:reeder/data/services/storage_cleanup.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/reminder_provider.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
  });
  tearDown(AppDatabase.shutdown);

  Future<Excerpt> card(DateTime now) async {
    await db.customStatement(
        '''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
        VALUES(0,1,'Title','Source','https://private','private quote','','private note',0,1)''');
    final entry = Excerpt(await db
        .customSelect('SELECT * FROM excerpts ORDER BY id DESC LIMIT 1')
        .getSingle());
    await addReviewCard(entry, now: now);
    return entry;
  }

  test('daily reminder handles midnight and skips nonexistent local times', () {
    zones.initializeTimeZones();
    final zone = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(zone, 2026, 3, 7, 20);
    expect(nextReadingReminder(now, 0), tz.TZDateTime(zone, 2026, 3, 8));
    expect(
        nextReadingReminder(now, 150), tz.TZDateTime(zone, 2026, 3, 9, 2, 30));
    expect(nextReadingReminder(now, 1200), tz.TZDateTime(zone, 2026, 3, 8, 20));
  });

  test(
      'daily timing preserves legacy completion preference and isolates accounts',
      () async {
    final goals = ReadingGoalService();
    await db.customStatement(
        "INSERT INTO home_entries(scope,name) VALUES(1,'reading_goal:15:1')");
    final old = await goals.load(1);
    expect(old.dailyReminderEnabled, isFalse);
    expect(old.reminderEnabled, isTrue);
    await goals.save(
        1, old.copyWith(dailyReminderMinute: 0, dailyReminderEnabled: true));
    expect((await goals.load(1)).dailyReminderMinute, 0);
    expect((await goals.load(null)).dailyReminderEnabled, isFalse);
    final saved = await goals.load(1);
    expect(saved.reminderEnabled, isTrue);
    await goals.save(1, saved.copyWith(dailyReminderEnabled: false));
    expect((await goals.load(1)).dailyReminderEnabled, isFalse);
    expect((await goals.load(1)).dailyReminderMinute, 0);
    await expectLater(goals.save(1, saved.copyWith(dailyReminderMinute: 1440)),
        throwsRangeError);
  });

  test(
      'review reminder follows due dates, forget, removal and opt-out without repeating on resume',
      () async {
    var now = DateTime(2026, 1, 2);
    final entry = await card(now.subtract(const Duration(days: 1)));
    Future<int?> next() async =>
        (await reviewReminderTimes(null, now: now)).firstOrNull;
    expect(await next(), isNull);
    await setReviewReminder(null, true, now: now);
    expect(await next(),
        now.add(const Duration(minutes: 1)).millisecondsSinceEpoch);
    expect(await reviewReminderTimes(2), isEmpty);
    now = now.add(const Duration(minutes: 5));
    expect(await next(), isNull);
    await reviewCard((await dueReviewCards(null, now: now)).single,
        remembered: true, now: now);
    expect(
        await next(), now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    now = now.add(const Duration(days: 1));
    await reviewCard((await dueReviewCards(null, now: now)).single,
        remembered: false, now: now);
    expect(await next(),
        now.add(const Duration(minutes: 1)).millisecondsSinceEpoch);
    await setReviewReminder(null, false);
    expect(await next(), isNull);
    await setReviewReminder(null, true, now: now);
    await removeReviewCard(0, entry.id);
    expect(await next(), isNull);
  });

  test('review batches combine nearby cards and preserve distinct days',
      () async {
    final now = DateTime(2026, 4, 1, 12);
    await setReviewReminder(null, true, now: now);
    for (final day in [0, 0, 1, 4]) {
      final when = now.add(Duration(days: day));
      final entry = await card(when);
      final cards = await dueReviewCards(null, now: when);
      await reviewCard(cards.firstWhere((c) => c.excerpt.id == entry.id),
          remembered: true, now: when);
    }
    expect(await reviewReminderTimes(null, now: now), [
      for (final day in [1, 2, 5])
        now.add(Duration(days: day)).millisecondsSinceEpoch
    ]);
  });

  test(
      'device schedules are inexact, private and replaced on switch, deletion and reset',
      () async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    const timezone = MethodChannel('reeder/timezone');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final events = StreamController<MethodCall>.broadcast();
    final calls = <MethodCall>[];
    var failShow = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (failShow && call.method == 'show') {
        throw PlatformException(code: 'failed');
      }
      calls.add(call);
      events.add(call);
      return call.method == 'initialize' ? true : null;
    });
    messenger.setMockMethodCallHandler(timezone, (call) async {
      expect(call.method, 'getTimeZone');
      return 'Asia/Shanghai';
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(timezone, null);
      await events.close();
    });
    Future<MethodCall> waitFor(String method, [int? id]) => events.stream
        .firstWhere((call) =>
            call.method == method && (id == null || call.arguments['id'] == id))
        .timeout(const Duration(seconds: 3));
    final notifications = NotificationService.instance;
    await notifications.initialize();
    final active = StateProvider<int?>((ref) => null);
    final container = ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) async {
        final owner = ref.watch(active);
        if (owner == -1) throw StateError('unavailable account');
        return owner;
      }),
    ]);
    addTearDown(container.dispose);
    final goals = ReadingGoalService();
    const settings = ReadingGoalSettings(
        dailyReminderEnabled: true, dailyReminderMinute: 421);
    await goals.save(null, settings);
    final scheduled = waitFor('zonedSchedule');
    container.listen(reminderBindingProvider(false), (_, __) {});
    final daily = (await scheduled).arguments as Map;
    expect(daily['timeZoneName'], 'Asia/Shanghai');
    expect(daily['scheduledDateTime'], contains('T07:01'));
    expect(daily['matchDateTimeComponents'], isNotNull);
    expect(daily['platformSpecifics']['scheduleMode'], 'inexactAllowWhileIdle');
    final dailyId = daily['id'] as int;
    final reviewScheduled = waitFor('zonedSchedule');
    await setReviewReminder(null, true);
    final entry = await card(DateTime.now());
    final review = (await reviewScheduled).arguments as Map;
    expect(review['matchDateTimeComponents'], isNull);
    expect(
        review['platformSpecifics']['scheduleMode'], 'inexactAllowWhileIdle');
    expect(review['payload'], isEmpty);
    expect(review.toString(), isNot(contains('private')));
    final reviewId = review['id'] as int;
    final deleted = waitFor('cancel', reviewId);
    await deleteExcerpt(entry);
    await deleted;
    final switched = waitFor('cancel', dailyId);
    await container.read(accountSwitchProvider.notifier).switchAccount(2);
    container.read(active.notifier).state = 2;
    await switched;
    final enabled = waitFor('zonedSchedule', dailyId);
    await goals.save(2, settings);
    await enabled;
    final disabled = waitFor('cancel', dailyId);
    await goals.save(2, const ReadingGoalSettings());
    await disabled;
    final reenabled = waitFor('zonedSchedule', dailyId);
    await goals.save(2, settings);
    await reenabled;
    final invalidOwner = waitFor('cancel', dailyId);
    container.read(active.notifier).state = -1;
    await invalidOwner;
    await expectLater(
        container.read(activeAccountIdProvider.future), throwsStateError);
    final recovered = waitFor('zonedSchedule', dailyId);
    container.read(active.notifier).state = 2;
    await recovered;
    final reset = waitFor('cancel', dailyId);
    container.read(resettingDataProvider.notifier).state = true;
    await reset;
    final restored = waitFor('zonedSchedule', dailyId);
    container.read(resettingDataProvider.notifier).state = false;
    await restored;
    final cleared = waitFor('cancel', dailyId);
    await db.clearAll();
    await cleared;
    final ready = waitFor('zonedSchedule', dailyId);
    await goals.save(2, settings);
    await ready;
    final failed = waitFor('cancel', dailyId);
    await db.customStatement('ALTER TABLE excerpts RENAME TO unavailable');
    await goals.save(2, settings);
    await failed;
    final days = List.generate(
        12,
        (i) =>
            DateTime.now().add(Duration(days: i + 1)).millisecondsSinceEpoch);
    calls.clear();
    await notifications.setReviewReminders(days, zh: true);
    final scheduledIds = calls
        .where((c) => c.method == 'zonedSchedule')
        .map((c) => c.arguments['id'])
        .toSet();
    expect(scheduledIds, hasLength(NotificationService.reviewBatchLimit));
    expect(scheduledIds, isNot(contains(dailyId)));
    calls.clear();
    await notifications.cancelReminders();
    expect(
        calls.where((c) => c.method == 'cancel').map((c) => c.arguments['id']),
        containsAll(scheduledIds));
    await notifications.showRemoteOpmlNotification(trackingId: 1, count: 3);
    await notifications.showArticleNotification(title: 'Title', body: 'Body');
    await notifications.showNotification(title: 'General', body: 'Message');
    final shown =
        calls.where((c) => c.method == 'show').map((c) => c.arguments as Map);
    expect(shown.first['body'], contains('3'));
    expect(shown.first.toString(), isNot(contains('http')));
    expect({dailyId, reviewId, ...shown.map((e) => e['id'])}, hasLength(5));
    expect(calls.where((c) => c.method == 'cancelAll'), isEmpty);
    failShow = true;
    await expectLater(
        notifications.showRemoteOpmlNotification(trackingId: 1, count: 3),
        throwsA(isA<PlatformException>()));
  });
}
