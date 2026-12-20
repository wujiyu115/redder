import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/date_formatter.dart';
import '../../core/database/app_database.dart';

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
  String get label => second == null
      ? quote
      : [DateFormatter.duration(second!), if (context.isNotEmpty) context]
          .join(' · ');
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

String excerptsMarkdown(List<Excerpt> entries) {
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
    if (e.note.isNotEmpty) buffer.writeln('${plain(e.note)}\n');
    if (e.tags.isNotEmpty) {
      buffer.writeln('${e.tags.map((tag) => '#${plain(tag)}').join(' ')}\n');
    }
  }
  return buffer.toString();
}

Future<void> deleteExcerpt(Excerpt entry) =>
    AppDatabase.instance.customStatement(
        'DELETE FROM excerpts WHERE scope=? AND id=?', [entry.scope, entry.id]);
