import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../features/excerpts/excerpts.dart';

/// Days until the next review after each consecutive successful answer.
const reviewIntervalDays = [1, 3, 7, 14, 30];

/// Cards live in `home_entries` as `review:<excerptId>:<stage>:<dueMs>` so no
/// schema change is needed and removing a card never touches the excerpt row.
const _reviewPrefix = 'review:';
const _reminderPrefix = 'review-reminder:';
const _cardsWithExcerpts = '''
    FROM home_entries h
    JOIN excerpts e ON e.scope = h.scope
      AND e.id = CAST(substr(h.name, 8, instr(substr(h.name, 8), ':') - 1) AS INTEGER)
''';

final reviewReminderEnabledProvider =
    FutureProvider.autoDispose.family<bool, int?>((ref, account) async {
  final db = AppDatabase.instance;
  final row = await (db.select(db.homeEntries)
        ..where((row) =>
            row.scope.equals(account ?? 0) & row.name.like('$_reminderPrefix%'))
        ..limit(1))
      .getSingleOrNull();
  return row != null;
});

Future<void> setReviewReminder(int? account, bool enabled, {DateTime? now}) {
  final db = AppDatabase.instance;
  final scope = account ?? 0;
  return db.transaction(() async {
    await (db.delete(db.homeEntries)
          ..where((row) =>
              row.scope.equals(scope) & row.name.like('$_reminderPrefix%')))
        .go();
    if (enabled) {
      final start = (now ?? DateTime.now()).millisecondsSinceEpoch;
      await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
          scope: scope, name: '$_reminderPrefix$start'));
    }
  });
}

/// Only read card metadata. Anchor the short grace period to adding a card
/// or enabling reminders so resuming the app never re-alerts the same batch.
Future<List<int>> reviewReminderTimes(int? account, {DateTime? now}) async {
  final rows = await AppDatabase.instance.customSelect('''
    SELECT r.name AS reminder, h.name AS card
    $_cardsWithExcerpts
    JOIN home_entries r ON r.scope = h.scope AND r.name LIKE '$_reminderPrefix%'
    WHERE h.scope = ? AND h.name LIKE '$_reviewPrefix%'
  ''', variables: [Variable(account ?? 0)]).get();
  if (rows.isEmpty) return const [];
  final start = int.tryParse(
      rows.first.read<String>('reminder').substring(_reminderPrefix.length));
  if (start == null) return const [];
  final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final times = <int>[];
  for (final row in rows) {
    final parts = row.read<String>('card').split(':');
    if (parts.length != 4) continue;
    final due = int.tryParse(parts.last);
    if (due == null) continue;
    final fire = due <= start || parts[2] == '0'
        ? math.max(due, start) + Duration.millisecondsPerMinute
        : due;
    if (fire > at) times.add(fire);
  }
  times.sort();
  final batches = <int>[];
  for (final time in times) {
    if (batches.isEmpty ||
        time - batches.last >= Duration.millisecondsPerMinute) {
      batches.add(time);
    }
  }
  return batches;
}

final dueReviewCardsProvider = FutureProvider.autoDispose
    .family<List<ExcerptReviewCard>, int?>(
        (ref, account) => dueReviewCards(account));

/// Splits excerpt text into a fill-in-the-blank front and its missing term.
({String prompt, String answer}) clozeFromText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return (prompt: '', answer: '');
  final tokens = RegExp(r"[A-Za-z0-9][A-Za-z0-9'_-]*|[\u4e00-\u9fff]{1,4}")
      .allMatches(text)
      .where((match) => match[0]!.runes.length >= 2)
      .toList();
  if (tokens.isEmpty) return (prompt: '____', answer: trimmed);
  var choice = tokens.first;
  for (final match in tokens.skip(1)) {
    if (match[0]!.runes.length > choice[0]!.runes.length) choice = match;
  }
  return (
    prompt: text.replaceRange(choice.start, choice.end, '____'),
    answer: choice[0]!,
  );
}

class ExcerptReviewCard {
  const ExcerptReviewCard({
    required this.excerpt,
    required this.prompt,
    required this.answer,
    required this.stage,
    required this.dueMs,
  });

  factory ExcerptReviewCard._fromRow(QueryRow row) {
    final parts = row.read<String>('card_name').split(':');
    final stage = parts.length > 2 ? int.tryParse(parts[2]) ?? 0 : 0;
    final dueMs = parts.length > 3 ? int.tryParse(parts[3]) ?? 0 : 0;
    final excerpt = Excerpt(row);
    // The card front only ever uses the excerpt text; private notes stay out.
    final text = excerpt.quote.trim().isEmpty ? excerpt.label : excerpt.quote;
    final cloze = clozeFromText(text);
    return ExcerptReviewCard(
      excerpt: excerpt,
      prompt: cloze.prompt,
      answer: cloze.answer,
      stage: stage,
      dueMs: dueMs,
    );
  }

  final Excerpt excerpt;
  final String prompt;
  final String answer;
  final int stage;
  final int dueMs;
}

/// Adds [entry] to the current scope's review deck. Returns false when the
/// excerpt already has a card.
Future<bool> addReviewCard(Excerpt entry, {DateTime? now}) async {
  final db = AppDatabase.instance;
  final prefix = '$_reviewPrefix${entry.id}:';
  return db.transaction(() async {
    final existing = await (db.select(db.homeEntries)
          ..where((t) => t.scope.equals(entry.scope) & t.name.like('$prefix%')))
        .get();
    if (existing.isNotEmpty) return false;
    await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
          scope: entry.scope,
          name: '${prefix}0:${(now ?? DateTime.now()).millisecondsSinceEpoch}',
        ));
    return true;
  });
}

/// Cards due at [now] for [account], ordered by due time.
Future<List<ExcerptReviewCard>> dueReviewCards(int? account,
    {DateTime? now}) async {
  final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final rows = await AppDatabase.instance.customSelect('''
    SELECT e.*, h.name AS card_name
    $_cardsWithExcerpts
    WHERE h.scope = ? AND h.name LIKE '$_reviewPrefix%'
  ''', variables: [Variable(account ?? 0)]).get();
  return rows
      .map(ExcerptReviewCard._fromRow)
      .where((card) => card.dueMs <= at)
      .toList()
    ..sort((a, b) => a.dueMs.compareTo(b.dueMs));
}

/// Marks [card] as reviewed. Remembered cards move to the next interval;
/// forgotten cards reset to stage zero and stay due for another pass.
Future<void> reviewCard(ExcerptReviewCard card,
    {required bool remembered, DateTime? now}) async {
  final at = now ?? DateTime.now();
  final stage =
      remembered ? math.min(card.stage + 1, reviewIntervalDays.length) : 0;
  final due =
      remembered ? at.add(Duration(days: reviewIntervalDays[stage - 1])) : at;
  final db = AppDatabase.instance;
  await db.transaction(() async {
    await _deleteCardRows(db, card.excerpt.scope, card.excerpt.id);
    await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
          scope: card.excerpt.scope,
          name:
              '$_reviewPrefix${card.excerpt.id}:$stage:${due.millisecondsSinceEpoch}',
        ));
  });
}

/// Removes the card while leaving the original excerpt untouched.
Future<bool> removeReviewCard(int scope, int excerptId) async {
  final removed = await _deleteCardRows(AppDatabase.instance, scope, excerptId);
  return removed > 0;
}

Future<int> _deleteCardRows(AppDatabase db, int scope, int excerptId) => (db
        .delete(db.homeEntries)
      ..where((t) =>
          t.scope.equals(scope) & t.name.like('$_reviewPrefix$excerptId:%')))
    .go();
