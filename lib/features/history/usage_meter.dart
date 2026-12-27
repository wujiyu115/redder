import 'dart:ui' show PlatformDispatcher;

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/reading_goal_service.dart';
import 'reading_goal.dart';

enum UsageGroup { day, week, feed }

typedef FeedRank = ({int feedId, String title, int readMs});

typedef ReadingReport = ({
  int completed,
  int started,
  double completionRate,
  int words,
  int streakDays,
  List<FeedRank> feedRanking,
  List<int> hourly,
});

// A brief glance or a jump to the end alone is not a reading session.
const _minimumReadMs = 10000;
const _completionFraction = 0.9;

/// Counts consecutive foreground reading days ending today or yesterday.
int readingStreak(Set<DateTime> days, DateTime today) {
  var cursor = days.contains(today)
      ? today
      : DateTime.utc(today.year, today.month, today.day - 1);
  var streak = 0;
  while (days.contains(cursor)) {
    streak++;
    cursor = DateTime.utc(cursor.year, cursor.month, cursor.day - 1);
  }
  return streak;
}

final readingReportProvider = FutureProvider.autoDispose
    .family<ReadingReport, int?>((ref, account) async {
  final meter = ref.read(usageMeterProvider);
  final daily =
      await ref.watch(usageProvider((account, UsageGroup.day)).future);
  final now = meter.now();
  final days = {
    for (final row in daily)
      if (row.read > 0) DateTime.parse('${row.label}T00:00:00Z'),
  };
  final db = AppDatabase.instance;
  final scope = account ?? 0;
  final articles = await db.customSelect('''
      SELECT COUNT(*) AS started,
        COUNT(CASE WHEN r.fraction >= $_completionFraction THEN 1 END) AS completed,
        COALESCE(SUM(CAST(ROUND(a.word_count * r.fraction) AS INTEGER)),0) AS words
      FROM reading_usage r JOIN feed_items a ON a.id=r.article_id
      WHERE r.scope=? AND COALESCE(a.account_id, 0)=r.scope AND a.content_type=0
        AND r.read_ms >= $_minimumReadMs AND r.fraction > 0''',
      variables: [Variable(scope)]).getSingle();
  final started = articles.read<int>('started');
  final completed = articles.read<int>('completed');
  final feedRows = await db.customSelect('''
      SELECT f.id AS id, f.title AS title, SUM(u.read_ms) AS read_ms
      FROM usage_totals u JOIN feeds f ON f.id=u.feed_id
      WHERE u.scope=? AND COALESCE(f.account_id, 0)=u.scope AND u.read_ms > 0
      GROUP BY f.id ORDER BY SUM(u.read_ms) DESC, f.title, f.id LIMIT 5''',
      variables: [Variable(scope)]).get();
  final hourly = List<int>.filled(24, 0);
  final hours = await db.customSelect('''
      SELECT hour, read_ms FROM reading_hourly WHERE scope=? AND hour BETWEEN 0 AND 23''',
      variables: [Variable(scope)]).get();
  for (final row in hours) {
    hourly[row.read<int>('hour')] = row.read<int>('read_ms');
  }
  return (
    completed: completed,
    started: started,
    completionRate: started == 0 ? 0.0 : completed / started,
    words: articles.read<int>('words'),
    streakDays: readingStreak(days, DateTime.utc(now.year, now.month, now.day)),
    feedRanking: [
      for (final row in feedRows)
        (
          feedId: row.read<int>('id'),
          title: row.read<String>('title'),
          readMs: row.read<int>('read_ms'),
        )
    ],
    hourly: hourly,
  );
});

final usageMeterProvider = Provider((_) => UsageMeter(DateTime.now));
final readingGoalServiceProvider = Provider(
    (ref) => ReadingGoalService(now: ref.read(usageMeterProvider).now));
final readingGoalProvider = FutureProvider.autoDispose
    .family<ReadingGoalSettings, int?>(
        (ref, account) => ref.watch(readingGoalServiceProvider).load(account));
final readingGoalProgressProvider = FutureProvider.autoDispose
    .family<ReadingGoalProgress, int?>((ref, account) async {
  await ref.read(usageMeterProvider).flush();
  return ref.read(readingGoalServiceProvider).todayProgress(account);
});
final usageProvider = FutureProvider.autoDispose
    .family<List<({String label, int read, int listen})>, (int?, UsageGroup)>(
        (ref, key) async {
  await ref.read(usageMeterProvider).flush();
  final (account, group) = key;
  final label = switch (group) {
    UsageGroup.day => 'day',
    UsageGroup.week => "date(day,'weekday 0','-6 days')",
    UsageGroup.feed => "COALESCE(f.title,'#'||u.feed_id)"
  };
  final rows = await AppDatabase.instance.customSelect(
      '''SELECT $label AS label, SUM(read_ms) AS reading, SUM(listen_ms) AS listening
    FROM usage_totals u LEFT JOIN feeds f ON u.feed_id=f.id AND COALESCE(f.account_id,0)=u.scope WHERE scope=?
    GROUP BY ${group == UsageGroup.feed ? 'u.feed_id' : 'label'} ORDER BY ${group == UsageGroup.feed ? 'SUM(read_ms+listen_ms)' : 'label'} DESC''',
      variables: [Variable(account ?? 0)]).get();
  return [
    for (final r in rows)
      (
        label: r.read<String>('label'),
        read: r.read<int>('reading'),
        listen: r.read<int>('listening')
      )
  ];
});

typedef ArticleUsageProgress = ({int id, double Function() progress});

/// Measure time spent in a state, never the distance between media positions.
class UsageMeter {
  UsageMeter(this.now);
  final DateTime Function() now;
  final _sessions = <Object,
      ({
    DateTime start,
    int? account,
    int feed,
    bool listening,
    ArticleUsageProgress? article
  })>{};
  void start(Object owner, int? account, int feed,
      {bool listening = false, ArticleUsageProgress? article}) {
    _sessions.putIfAbsent(
        owner,
        () => (
              start: now(),
              account: account,
              feed: feed,
              listening: listening,
              article: article
            ));
  }

  Future<void> stop(Object owner, {bool resume = false}) async {
    final session = _sessions.remove(owner);
    if (session == null) return;
    final end = now();
    if (resume) {
      _sessions[owner] = (
        start: end,
        account: session.account,
        feed: session.feed,
        listening: session.listening,
        article: session.article,
      );
    }
    final column = session.listening ? 'listen_ms' : 'read_ms';
    var start = session.start;
    if (!start.isBefore(end)) return;
    try {
      final db = AppDatabase.instance;
      final scope = session.account ?? 0;
      final article = session.listening ? null : session.article;
      final fraction = article?.progress().clamp(0.0, 1.0);
      await db.transaction(() async {
        if (article != null) {
          await db.customStatement(
              '''
            INSERT INTO reading_usage(scope,article_id,read_ms,fraction)
            SELECT ?,id,?,? FROM feed_items WHERE id=? AND feed_id=? AND account_id IS ?
            ON CONFLICT(scope,article_id) DO UPDATE SET
              read_ms=read_ms+excluded.read_ms, fraction=MAX(fraction,excluded.fraction)''',
              [
                scope,
                end.difference(start).inMilliseconds,
                fraction,
                article.id,
                session.feed,
                session.account
              ]);
        }
        while (start.isBefore(end)) {
          final boundary = session.listening
              ? DateTime(start.year, start.month, start.day + 1)
              : DateTime(start.year, start.month, start.day, start.hour + 1);
          final until = boundary.isBefore(end) ? boundary : end;
          final ms = until.difference(start).inMilliseconds;
          if (ms > 0) {
            await db.customStatement(
                '''
                INSERT INTO usage_totals(scope,feed_id,day,$column)
                SELECT ?,id,?,? FROM feeds WHERE id=? AND account_id IS ?
                ON CONFLICT(scope,feed_id,day) DO UPDATE SET $column=$column+excluded.$column''',
                [
                  scope,
                  start.toIso8601String().substring(0, 10),
                  ms,
                  session.feed,
                  session.account
                ]);
            if (!session.listening) {
              await db.customStatement('''
                  INSERT INTO reading_hourly(scope,hour,read_ms)
                  SELECT ?,?,? FROM feeds WHERE id=? AND account_id IS ?
                  ON CONFLICT(scope,hour) DO UPDATE SET read_ms=read_ms+excluded.read_ms''',
                  [scope, start.hour, ms, session.feed, session.account]);
            }
          }
          start = until;
        }
      });
      if (!session.listening) await _notifyGoal(db, session.account);
    } catch (e) {
      const AppLogger('Usage').error('Could not save usage', error: e);
    }
  }

  Future<void> _notifyGoal(AppDatabase db, int? account) async {
    try {
      final progress = await ReadingGoalService(db: db, now: now)
          .claimCompletionReminder(account);
      if (progress == null) return;
      final text = ReadingGoalText(
          PlatformDispatcher.instance.locale.languageCode == 'zh');
      await NotificationService.instance.showArticleNotification(
        title: text.notificationTitle,
        body: text.notificationBody(progress.goalMinutes),
      );
    } catch (e) {
      const AppLogger('Usage')
          .error('Could not send reading goal reminder', error: e);
    }
  }

  Future<void> flush() async {
    await Future.wait(
        _sessions.keys.toList().map((owner) => stop(owner, resume: true)));
  }

  Future<void> clear(int? account) async {
    await flush();
    final db = AppDatabase.instance;
    await db.transaction(() async {
      for (final table in ['usage_totals', 'reading_usage', 'reading_hourly']) {
        await db.customStatement(
            'DELETE FROM $table WHERE scope=?', [account ?? 0]);
      }
    });
  }
}
