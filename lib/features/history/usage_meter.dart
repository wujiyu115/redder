import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';

enum UsageGroup { day, week, feed }

final readingReportProvider = FutureProvider.autoDispose.family<
    ({int completed, int words, int activeDays, String? topFeed}),
    int?>((ref, account) async {
  final db = AppDatabase.instance;
  final completed = await db.customSelect('''
      SELECT COUNT(DISTINCT h.article_id) AS value
      FROM reading_history h JOIN feed_items a ON a.id=h.article_id
      WHERE COALESCE(a.account_id, 0)=?''',
      variables: [Variable<int>(account ?? 0)]).getSingle();
  final words = await db.customSelect('''
      SELECT COALESCE(SUM(a.word_count),0) AS value
      FROM feed_items a WHERE COALESCE(a.account_id, 0)=? AND a.id IN
        (SELECT DISTINCT article_id FROM reading_history)''',
      variables: [Variable<int>(account ?? 0)]).getSingle();
  final days = await db.customSelect('''
      SELECT COUNT(DISTINCT h.day) AS value FROM reading_history h
      JOIN feed_items a ON a.id=h.article_id WHERE COALESCE(a.account_id, 0)=?''',
      variables: [Variable<int>(account ?? 0)]).getSingle();
  final feed = await db.customSelect('''
      SELECT f.title AS title, COUNT(DISTINCT h.article_id) AS count
      FROM reading_history h JOIN feed_items a ON a.id=h.article_id
      JOIN feeds f ON f.id=a.feed_id WHERE COALESCE(a.account_id, 0)=?
      GROUP BY f.id ORDER BY count DESC LIMIT 1''',
      variables: [Variable<int>(account ?? 0)]).getSingleOrNull();
  return (
    completed: completed.read<int>('value'),
    words: words.read<int>('value'),
    activeDays: days.read<int>('value'),
    topFeed: feed?.read<String>('title'),
  );
});

final usageMeterProvider = Provider((_) => UsageMeter(DateTime.now));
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
    FROM usage_totals u LEFT JOIN feeds f ON u.feed_id=f.id WHERE scope=?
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

/// Measure time spent in a state, never the distance between media positions.
class UsageMeter {
  UsageMeter(this.now);
  final DateTime Function() now;
  final _sessions =
      <Object, ({DateTime start, int? account, int feed, bool listening})>{};
  void start(Object owner, int? account, int feed, {bool listening = false}) {
    _sessions.putIfAbsent(
        owner,
        () =>
            (start: now(), account: account, feed: feed, listening: listening));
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
        listening: session.listening
      );
    }
    final column = session.listening ? 'listen_ms' : 'read_ms';
    var start = session.start;
    if (!start.isBefore(end)) return;
    try {
      final db = AppDatabase.instance;
      await db.transaction(() async {
        while (start.isBefore(end)) {
          final midnight = DateTime(start.year, start.month, start.day + 1);
          final until = midnight.isBefore(end) ? midnight : end;
          final ms = until.difference(start).inMilliseconds;
          final key = [
            session.account ?? 0,
            session.feed,
            start.toIso8601String().substring(0, 10)
          ];
          if (ms > 0) {
            await db.customStatement(
                'INSERT OR IGNORE INTO usage_totals(scope,feed_id,day) SELECT ?,?,? FROM feeds WHERE id=? AND account_id IS ?',
                [...key, session.feed, session.account]);
            await db.customStatement(
                'UPDATE usage_totals SET $column=$column+? WHERE scope=? AND feed_id=? AND day=?',
                [ms, ...key]);
          }
          start = until;
        }
      });
    } catch (e) {
      const AppLogger('Usage').error('Could not save usage', error: e);
    }
  }

  Future<void> flush() async {
    await Future.wait(
        _sessions.keys.toList().map((owner) => stop(owner, resume: true)));
  }

  Future<void> clear(int? account) async {
    await flush();
    await AppDatabase.instance.customStatement(
        'DELETE FROM usage_totals WHERE scope=?', [account ?? 0]);
  }
}
