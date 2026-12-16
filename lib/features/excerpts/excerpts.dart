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
        second = row.readNullable<int>('second'),
        note = row.read<String>('note');
  final int id, scope, articleId;
  final String title, source, url, quote, context, note;
  final bool reader;
  final int? second;
  String get label => second == null
      ? quote
      : [DateFormatter.duration(second!), if (context.isNotEmpty) context]
          .join(' · ');
}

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

Future<void> updateNote(Excerpt entry, String note) =>
    AppDatabase.instance.customStatement(
        'UPDATE excerpts SET note=? WHERE scope=? AND id=?',
        [note.trim(), entry.scope, entry.id]);

Future<void> deleteExcerpt(Excerpt entry) =>
    AppDatabase.instance.customStatement(
        'DELETE FROM excerpts WHERE scope=? AND id=?', [entry.scope, entry.id]);
