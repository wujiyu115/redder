import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show compute;

import '../../core/database/app_database.dart';
import '../../core/utils/html_parser.dart';

/// Newest first. Unfinished rows stay in the partial index after interruption.
Future<void> backfillReadingEstimates(AppDatabase db) async {
  while (true) {
    final rows = await db.customSelect('''
      SELECT id, content FROM feed_items
      WHERE word_count IS NULL AND content IS NOT NULL AND content_type = 0
        AND audio_url IS NULL AND video_url IS NULL
      ORDER BY id DESC LIMIT 64
    ''').get();
    if (rows.isEmpty) return;
    final bodies = rows.map((row) => row.read<String>('content')).toList();
    final estimates = await compute(_estimateBatch, bodies);
    await db.batch((batch) {
      for (final (i, row) in rows.indexed) {
        final (words, minutes) = estimates[i];
        batch.update(
            db.feedItems,
            FeedItemsCompanion(
              wordCount: Value(words),
              readingTimeMinutes: Value(minutes),
            ),
            where: (item) =>
                item.id.equals(row.read<int>('id')) &
                item.wordCount.isNull() &
                item.content.equals(bodies[i]));
      }
    });
  }
}

Future<List<(int, int?)>> estimateReadingBatch(List<String> bodies) async {
  // Avoid starting an isolate for a handful of short snippets.
  var length = 0;
  for (final body in bodies) {
    length += body.length;
    if (length >= 16384 || (bodies.length >= 64 && body.contains('<'))) {
      return compute(_estimateBatch, bodies, debugLabel: 'Reader estimates');
    }
  }
  return _estimateBatch(bodies);
}

List<(int, int?)> _estimateBatch(List<String> bodies) =>
    bodies.map(HtmlParser.readingEstimate).toList();
