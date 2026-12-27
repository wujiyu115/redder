import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/date_formatter.dart';
import '../../core/database/app_database.dart';

const String rangeEndMarker = 'reeder-range-end=';

int? rangeEndSecond(String context) {
  final match =
      RegExp('(?:^|\\n)${RegExp.escape(rangeEndMarker)}(\\d+)\\s*\$')
          .firstMatch(context);
  return match == null ? null : int.tryParse(match[1]!);
}

String encodeRangeContext(String chapter, int endSecond) {
  final trimmed = chapter.trim();
  return '${trimmed.isEmpty ? '' : '$trimmed\n'}$rangeEndMarker$endSecond';
}

String stripRangeContext(String context) => context
    .replaceFirst(
        RegExp('(?:^|\\n)\\s*${RegExp.escape(rangeEndMarker)}\\d+\\s*\$'), '')
    .trim();

class Excerpt {
  Excerpt(QueryRow row)
      : id = row.read<int>('id'),
        scope = row.read<int>('scope'),
        articleId = row.read<int>('article_id'),
        title = row.read<String>('title'),
        source = row.read<String>('source'),
        url = row.read<String>('url'),
        quote = row.read<String>('quote'),
        context = row.read<String>('context'),
        reader = row.read<int>('reader') == 1,
        tags = row
            .read<String>('labels')
            .split(',')
            .where((tag) => tag.isNotEmpty)
            .toList(),
        second = row.readNullable<int>('second'),
        savedMs = row.read<int>('saved_ms'),
        note = row.read<String>('note');
  final int id, scope, articleId;
  final List<String> tags;
  final String title, source, url, quote, context, note;
  final bool reader;
  final int? second;
  final int savedMs;
  int? get secondEnd => rangeEndSecond(context);

  String get label {
    if (second == null) return quote;
    final end = secondEnd;
    final chapter = stripRangeContext(context);
    if (end != null) {
      final span =
          '${DateFormatter.duration(second!)}–${DateFormatter.duration(end)}';
      final text = quote.trim().replaceAll(RegExp(r'\s*\n\s*'), ' ');
      return [
        span,
        if (text.isNotEmpty) text,
        if (chapter.isNotEmpty) chapter
      ].join(' · ');
    }
    return [DateFormatter.duration(second!), if (chapter.isNotEmpty) chapter]
        .join(' · ');
  }
}

final dailyReviewProvider = FutureProvider.autoDispose
    .family<List<Excerpt>, int?>((ref, account) async {
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
  final rows = await AppDatabase.instance.customSelect(
      'SELECT * FROM excerpts WHERE scope=? AND saved_ms>=? ORDER BY saved_ms DESC,id DESC',
      variables: [Variable(account ?? 0), Variable(start)]).get();
  return rows.map(Excerpt.new).toList();
});
final excerptsProvider = FutureProvider.autoDispose
    .family<List<Excerpt>, (int?, int?)>((ref, key) async {
  final (account, article) = key;
  final rows = await AppDatabase.instance
      .customSelect('''SELECT * FROM excerpts WHERE scope=?
    ${article == null ? '' : 'AND article_id=?'} ORDER BY saved_ms DESC,id DESC''',
          variables: [
        Variable(account ?? 0),
        if (article != null) Variable(article)
      ]).get();
  return rows.map(Excerpt.new).toList();
});

Future<void> saveHighlight(FeedItem item, String quote, String context,
    String note, bool reader) async {
  if (quote.trim().isEmpty) return;
  final db = AppDatabase.instance;
  final saved = await db
      .customUpdate('''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
    SELECT ?,a.id,a.title,COALESCE(f.title,''),a.url,?,?,?,?,? FROM feed_items a LEFT JOIN feeds f ON f.id=a.feed_id
    WHERE a.id=? AND a.account_id IS ? AND a.url=?''', variables: [
    Variable(item.accountId ?? 0),
    Variable(quote.trim()),
    Variable(context),
    Variable(note.trim()),
    Variable(reader ? 1 : 0),
    Variable(DateTime.now().millisecondsSinceEpoch),
    Variable(item.id),
    Variable<int>(item.accountId),
    Variable(item.url)
  ]);
  if (saved == 0) throw StateError('Article unavailable');
}

Future<Excerpt> saveTimestamp(
    int id, int? account, String url, int second, String chapter) async {
  final db = AppDatabase.instance;
  final scope = account ?? 0;
  return db.transaction(() async {
    await db.customStatement(
        '''INSERT OR IGNORE INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms,second)
      SELECT ?,a.id,a.title,COALESCE(f.title,''),a.url,'',?,'',0,?,? FROM feed_items a LEFT JOIN feeds f ON f.id=a.feed_id
      WHERE a.id=? AND a.account_id IS ? AND a.audio_url=?''',
        [
          scope,
          chapter,
          DateTime.now().millisecondsSinceEpoch,
          second,
          id,
          account,
          url
        ]);
    final row = await db.customSelect(
        'SELECT * FROM excerpts WHERE scope=? AND article_id=? AND second=?',
        variables: [
          Variable(scope),
          Variable(id),
          Variable(second)
        ]).getSingle();
    return Excerpt(row);
  });
}

Future<Excerpt> saveRangeExcerpt(FeedItem item, String quote, int startSecond,
    int endSecond, String chapter) async {
  if (quote.trim().isEmpty) throw ArgumentError('Empty range quote');
  if (startSecond < 0 || endSecond <= startSecond) {
    throw ArgumentError('Invalid range');
  }
  final db = AppDatabase.instance;
  final scope = item.accountId ?? 0;
  final context = encodeRangeContext(chapter, endSecond);
  return db.transaction(() async {
    await db.customUpdate(
        '''INSERT OR IGNORE INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms,second)
      SELECT ?,a.id,a.title,COALESCE(f.title,''),a.url,?,?,'',0,?,? FROM feed_items a LEFT JOIN feeds f ON f.id=a.feed_id
      WHERE a.id=? AND a.account_id IS ? AND a.audio_url=?''',
        variables: [
          Variable(scope),
          Variable(quote.trim()),
          Variable(context),
          Variable(DateTime.now().millisecondsSinceEpoch),
          Variable(startSecond),
          Variable(item.id),
          Variable<int>(item.accountId),
          Variable(item.audioUrl)
        ]);
    await db.customStatement(
        'UPDATE excerpts SET quote=?,context=?,saved_ms=? WHERE scope=? AND article_id=? AND second=?',
        [
          quote.trim(),
          context,
          DateTime.now().millisecondsSinceEpoch,
          scope,
          item.id,
          startSecond
        ]);
    final row = await db.customSelect(
        'SELECT * FROM excerpts WHERE scope=? AND article_id=? AND second=?',
        variables: [
          Variable(scope),
          Variable(item.id),
          Variable(startSecond)
        ]).getSingleOrNull();
    if (row == null) throw StateError('Episode unavailable');
    return Excerpt(row);
  });
}

Future<void> updateNote(Excerpt entry, String note, {String? tags}) =>
    AppDatabase.instance.customStatement(
        'UPDATE excerpts SET note=?,labels=COALESCE(?,labels) WHERE scope=? AND id=?',
        [
          note.trim(),
          tags
              ?.split(RegExp('[,，]'))
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .join(','),
          entry.scope,
          entry.id
        ]);

String excerptsMarkdown(List<Excerpt> entries, {bool includeNotes = true}) {
  final buffer = StringBuffer();
  String plain(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAllMapped(RegExp(r'[\\`*_\[\]#]'), (m) => '\\${m[0]}');
  for (final e in entries) {
    buffer.writeln('## ${plain(e.title)}');
    buffer.writeln();
    buffer.writeln(plain(e.source));
    buffer.writeln();
    final uri = Uri.tryParse(e.url);
    if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
      buffer.writeln('<$uri>\n');
    }
    buffer.writeln('> ${plain(e.label).replaceAll('\n', '\n> ')}\n');
    if (includeNotes && e.note.isNotEmpty) {
      buffer.writeln('${plain(e.note)}\n');
    }
    if (e.tags.isNotEmpty) {
      buffer.writeln('${e.tags.map((tag) => '#${plain(tag)}').join(' ')}\n');
    }
  }
  return buffer.toString();
}

Future<void> deleteExcerpt(Excerpt entry) async {
  final db = AppDatabase.instance;
  await db.transaction(() async {
    await db.customStatement(
        'DELETE FROM excerpts WHERE scope=? AND id=?', [entry.scope, entry.id]);
    // Review cards are keyed by excerpt id, so drop the orphan card row too.
    await db.customUpdate('DELETE FROM home_entries WHERE scope=? AND name LIKE ?',
        variables: [Variable(entry.scope), Variable('review:${entry.id}:%')],
        updates: {db.homeEntries});
  });
}
