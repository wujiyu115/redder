import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../data/services/article_mutes.dart';

/// Per-account show priority for generated listening plans.
///
/// Stored in the existing `home_entries` key/value table so no schema change
/// is needed; zero is normal, positive values are picked first.
class ListenPriorityStore {
  const ListenPriorityStore._();

  static const prefix = 'podcast_priority:';
  static const high = 1;

  static Future<Map<int, int>> load(int? account, {AppDatabase? db}) async {
    final database = db ?? AppDatabase.instance;
    final rows = await (database.select(database.homeEntries)
          ..where(
              (e) => e.scope.equals(account ?? 0) & e.name.like('$prefix%')))
        .get();
    for (final row in rows) {
      try {
        final decoded = jsonDecode(row.name.substring(prefix.length));
        if (decoded is! Map) continue;
        final result = <int, int>{};
        for (final entry in decoded.entries) {
          final feedId = int.tryParse('${entry.key}');
          final priority = (entry.value as num?)?.toInt();
          if (feedId != null && priority != null && priority > 0) {
            result[feedId] = priority;
          }
        }
        return result;
      } catch (_) {
        // Ignore corrupt local preference rows and fall back to normal order.
      }
    }
    return <int, int>{};
  }

  static Future<void> save(int? account, Map<int, int> priorities,
      {AppDatabase? db}) async {
    final database = db ?? AppDatabase.instance;
    final cleaned = {
      for (final entry in priorities.entries)
        if (entry.value > 0) entry.key: entry.value,
    };
    final scope = account ?? 0;
    await database.transaction(() async {
      await (database.delete(database.homeEntries)
            ..where((e) => e.scope.equals(scope) & e.name.like('$prefix%')))
          .go();
      if (cleaned.isEmpty) return;
      final encoded = jsonEncode({
        for (final entry in cleaned.entries) '${entry.key}': entry.value,
      });
      await database.into(database.homeEntries).insert(
          HomeEntriesCompanion.insert(scope: scope, name: '$prefix$encoded'));
    });
  }
}

/// One candidate episode after remaining-time, speed and priority calculation.
class ListenPlanEpisode {
  const ListenPlanEpisode({
    required this.articleId,
    required this.feedId,
    required this.title,
    required this.feedTitle,
    required this.remainingSeconds,
    required this.speed,
    required this.listenSeconds,
    required this.priority,
  });

  final int articleId;
  final int feedId;
  final String title;
  final String feedTitle;
  final int remainingSeconds;
  final double speed;
  final int listenSeconds;
  final int priority;
}

/// A show that has commute-list episodes for the current account.
class ListenPlanShow {
  const ListenPlanShow({
    required this.feedId,
    required this.title,
    required this.priority,
  });

  final int feedId;
  final String title;
  final int priority;
}

/// Generated playlist preview; does not touch the manual play queue.
class ListenPlan {
  const ListenPlan({
    required this.availableMinutes,
    required this.episodes,
    required this.shows,
    required this.candidateCount,
  });

  final int availableMinutes;
  final List<ListenPlanEpisode> episodes;
  final List<ListenPlanShow> shows;
  final int candidateCount;
}

/// Builds an editable listening plan from the commute smart list scope.
///
/// Mirrors the commute smart list (audio with 15–40 minute duration, account
/// scope, content expiry and mutes), then excludes finished and already queued
/// episodes and fits episodes into the available wall-clock listening time.
class ListenPlanService {
  ListenPlanService(
    this.account, {
    AppDatabase? db,
    DateTime? since,
    double globalSpeed = 1.0,
  })  : _db = db,
        _since = since,
        _globalSpeed = globalSpeed;

  final int? account;
  final AppDatabase? _db;
  final DateTime? _since;
  final double _globalSpeed;

  AppDatabase get _database => _db ?? AppDatabase.instance;

  static double effectiveSpeed(double? showSpeed, double fallback) {
    final raw = showSpeed ?? fallback;
    if (!raw.isFinite || raw <= 0) return 1.0;
    return raw.clamp(0.5, 3.0).toDouble();
  }

  Future<ListenPlan> generate(int availableMinutes,
      {Map<int, int>? priorities, List<int>? savedArticleIds}) async {
    final db = _database;
    final a = db.feedItems;
    final f = db.feeds;
    final p = db.podcastPreferences;
    final progress = db.listeningPositions;
    final queued = db.queuedEpisodes;
    final query = db.selectOnly(a).join([
      innerJoin(f, f.id.equalsExp(a.feedId), useColumns: false),
      leftOuterJoin(p, p.feedId.equalsExp(a.feedId), useColumns: false),
      leftOuterJoin(progress, progress.articleId.equalsExp(a.id),
          useColumns: false),
      leftOuterJoin(queued, queued.articleId.equalsExp(a.id),
          useColumns: false),
    ])
      ..addColumns([
        a.id,
        a.feedId,
        a.title,
        a.summary,
        a.author,
        a.audioDuration,
        a.publishedAt,
        f.title,
        f.sortOrder,
        p.speed,
        progress.positionMs,
        progress.completed,
        queued.articleId,
      ])
      ..where(a.audioUrl.isNotNull() & a.audioUrl.equals('').not())
      ..where(a.audioDuration.isBetweenValues(900, 2400))
      ..where(
          account == null ? a.accountId.isNull() : a.accountId.equals(account!))
      ..where(queued.articleId.isNull());
    final since = _since;
    if (since != null) {
      query.where(a.publishedAt.isBiggerOrEqualValue(since));
    }

    final rules = await ArticleMuteStore.rules(account);
    final priority =
        priorities ?? await ListenPriorityStore.load(account, db: db);
    final durationLimit = availableMinutes.clamp(0, 24 * 60) * 60;

    final candidates = <_Candidate>[];
    for (final row in await query.get()) {
      final feedId = row.read(a.feedId)!;
      final title = row.read(a.title)!;
      final summary = row.read(a.summary) ?? '';
      final author = row.read(a.author) ?? '';
      if (rules.feedIds.contains(feedId)) continue;
      if (rules.keywords.isNotEmpty &&
          rules.keywords
              .any('$title\n$summary\n$author'.toLowerCase().contains)) {
        continue;
      }
      if (row.read(progress.completed) == true) continue;
      final durationSeconds = row.read(a.audioDuration)!;
      final positionMs = row.read(progress.positionMs) ?? 0;
      final remainingMs = (durationSeconds * 1000 - positionMs)
          .clamp(0, durationSeconds * 1000);
      if (remainingMs <= 0) continue;
      final speed = effectiveSpeed(row.read(p.speed), _globalSpeed);
      final remainingSeconds = (remainingMs / 1000).ceil();
      candidates.add(_Candidate(
        articleId: row.read(a.id)!,
        feedId: feedId,
        title: title,
        feedTitle: row.read(f.title)!,
        remainingSeconds: remainingSeconds,
        speed: speed,
        listenSeconds: (remainingSeconds / speed).ceil(),
        priority: priority[feedId] ?? 0,
        feedOrder: row.read(f.sortOrder) ?? 0,
        publishedAt: row.read(a.publishedAt)!,
      ));
    }

    final showsById = <int, ListenPlanShow>{};
    for (final candidate in candidates) {
      showsById.putIfAbsent(
          candidate.feedId,
          () => ListenPlanShow(
              feedId: candidate.feedId,
              title: candidate.feedTitle,
              priority: candidate.priority));
    }
    final shows = showsById.values.toList()
      ..sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        return byPriority != 0
            ? byPriority
            : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });

    Iterable<_Candidate> ordered = candidates;
    if (savedArticleIds != null) {
      // Recheck availability on open without replacing removed episodes.
      final byId = {for (final item in candidates) item.articleId: item};
      ordered =
          savedArticleIds.toSet().map((id) => byId[id]).whereType<_Candidate>();
    } else {
      candidates.sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        final byFeed = a.feedOrder.compareTo(b.feedOrder);
        if (byFeed != 0) return byFeed;
        final byDate = b.publishedAt.compareTo(a.publishedAt);
        return byDate != 0 ? byDate : b.articleId.compareTo(a.articleId);
      });
    }

    var used = 0;
    final selected = <ListenPlanEpisode>[];
    for (final candidate in ordered) {
      if (used + candidate.listenSeconds > durationLimit) continue;
      used += candidate.listenSeconds;
      selected.add(candidate.toEpisode());
    }

    return ListenPlan(
      availableMinutes: availableMinutes,
      episodes: selected,
      shows: shows,
      candidateCount: candidates.length,
    );
  }
}

class _Candidate {
  const _Candidate({
    required this.articleId,
    required this.feedId,
    required this.title,
    required this.feedTitle,
    required this.remainingSeconds,
    required this.speed,
    required this.listenSeconds,
    required this.priority,
    required this.feedOrder,
    required this.publishedAt,
  });

  final int articleId;
  final int feedId;
  final String title;
  final String feedTitle;
  final int remainingSeconds;
  final double speed;
  final int listenSeconds;
  final int priority;
  final int feedOrder;
  final DateTime publishedAt;

  ListenPlanEpisode toEpisode() => ListenPlanEpisode(
        articleId: articleId,
        feedId: feedId,
        title: title,
        feedTitle: feedTitle,
        remainingSeconds: remainingSeconds,
        speed: speed,
        listenSeconds: listenSeconds,
        priority: priority,
      );
}
