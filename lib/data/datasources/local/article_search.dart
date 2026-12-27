import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/extensions/string_ext.dart';
import '../../models/feed_item.dart';
import '../../models/search_options.dart';

/// Keep search text separate so list queries never fetch full articles.
class ArticleSearch {
  final AppDatabase db;
  ArticleSearch(this.db);

  static Future<void> create(AppDatabase db) async {
    // Older system SQLite builds may not include the trigram tokenizer.
    try {
      await db.customStatement(
          "CREATE VIRTUAL TABLE IF NOT EXISTS article_search USING fts5(title,summary,content,tokenize='trigram')");
    } on Exception catch (error) {
      if (!error.toString().contains('no such module') &&
          !error.toString().contains('no such tokenizer')) {
        rethrow;
      }
      await db.customStatement(
          'CREATE TABLE IF NOT EXISTS article_search(rowid INTEGER PRIMARY KEY,title TEXT,summary TEXT,content TEXT)');
    }
    await db.customStatement(
        'CREATE TABLE IF NOT EXISTS search_pending(id INTEGER PRIMARY KEY)');
    await db.customStatement(
        'INSERT OR IGNORE INTO search_pending SELECT id FROM feed_items');
    await db.customStatement(
        '''CREATE TRIGGER IF NOT EXISTS search_insert AFTER INSERT ON feed_items
      BEGIN INSERT OR IGNORE INTO search_pending VALUES(NEW.id); END''');
    await db.customStatement(
        '''CREATE TRIGGER IF NOT EXISTS search_update AFTER UPDATE OF title,summary,content ON feed_items
      WHEN OLD.title IS NOT NEW.title OR OLD.summary IS NOT NEW.summary OR OLD.content IS NOT NEW.content
      BEGIN DELETE FROM article_search WHERE rowid=OLD.id;
        INSERT OR IGNORE INTO search_pending VALUES(NEW.id); END''');
    await db.customStatement(
        '''CREATE TRIGGER IF NOT EXISTS search_delete AFTER DELETE ON feed_items
      BEGIN DELETE FROM article_search WHERE rowid=OLD.id;
        DELETE FROM search_pending WHERE id=OLD.id; END''');
  }

  Future<bool> indexBatch() => db.transaction(() async {
        final rows = await db
            .customSelect('''SELECT id,title,summary,content FROM feed_items
        WHERE id IN (SELECT id FROM search_pending ORDER BY id DESC LIMIT 32)''').get();
        if (rows.isEmpty) return false;
        await db.batch((batch) {
          for (final row in rows) {
            final id = row.read<int>('id');
            batch.customStatement(
                'INSERT OR REPLACE INTO article_search(rowid,title,summary,content) VALUES(?,?,?,?)',
                [
                  id,
                  row.read<String>('title'),
                  row.readNullable<String>('summary')?.plainText,
                  row.readNullable<String>('content')?.plainText
                ]);
            batch
                .customStatement('DELETE FROM search_pending WHERE id=?', [id]);
          }
        });
        return rows.length == 32;
      });

  Future<void> backfill() async {
    while (await indexBatch()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// How many articles are still waiting for their search row.
  Future<int> pendingCount({int? accountId}) async {
    final row = await db.customSelect(
        'SELECT COUNT(*) AS count FROM search_pending p JOIN feed_items a ON a.id=p.id WHERE a.account_id IS ?',
        variables: [Variable<int>(accountId)]).getSingle();
    return row.read<int>('count');
  }

  Future<List<FeedItem>> find(
      String text, int limit, int? accountId, SearchOptions options,
      {FeedItem? after,
      bool oldestFirst = false,
      int? insertedAfter,
      ReadingLength? readingLength,
      List<int>? excludeFeedIds}) async {
    if (text.isEmpty || limit < 1) return [];
    final where = await _buildWhere(
      text: text,
      accountId: accountId,
      options: options,
      after: after,
      oldestFirst: oldestFirst,
      insertedAfter: insertedAfter,
      readingLength: readingLength,
      excludeFeedIds: excludeFeedIds,
    );
    final columns = db.feedItems.$columns
        .where((c) =>
            c != db.feedItems.content &&
            c != db.feedItems.imageUrls &&
            c != db.feedItems.summary)
        .map((c) => 'a.${c.name}')
        .join(',');
    where.variables.add(Variable<int>(limit));
    final order = oldestFirst ? 'ASC' : 'DESC';
    final sql =
        'SELECT $columns,${where.summary} AS summary FROM feed_items a ${where.join} WHERE ${where.conditions.join(' AND ')} ORDER BY a.published_at $order,a.id $order LIMIT ?${where.variables.length}';
    return db
        .customSelect(sql, variables: where.variables)
        .map((r) => db.feedItems.map(r.data))
        .get();
  }

  /// Page matches in insertion order without materializing snippets or bodies.
  Future<List<int>> matchingIds(
    String text,
    int? accountId,
    SearchOptions options, {
    required int insertedAfter,
    required int throughId,
    required int limit,
  }) async {
    if (text.isEmpty || limit < 1) return [];
    final where = await _buildWhere(
      text: text,
      accountId: accountId,
      options: options,
      insertedAfter: insertedAfter,
      throughId: throughId,
    );
    where.variables.add(Variable<int>(limit));
    return db
        .customSelect(
          'SELECT a.id FROM feed_items a WHERE ${where.conditions.join(' AND ')} '
          'ORDER BY a.id LIMIT ?${where.variables.length}',
          variables: where.variables,
        )
        .map((row) => row.read<int>('id'))
        .get();
  }

  /// Exact match count for the same query [find] would page through.
  Future<int> count(
    String text,
    int? accountId,
    SearchOptions options, {
    int? insertedAfter,
    ReadingLength? readingLength,
    List<int>? excludeFeedIds,
  }) async {
    if (text.isEmpty) return 0;
    final where = await _buildWhere(
      text: text,
      accountId: accountId,
      options: options,
      insertedAfter: insertedAfter,
      readingLength: readingLength,
      excludeFeedIds: excludeFeedIds,
    );
    final sql =
        'SELECT COUNT(*) AS count FROM feed_items a ${where.join} WHERE ${where.conditions.join(' AND ')}';
    final row =
        await db.customSelect(sql, variables: where.variables).getSingle();
    return row.read<int>('count');
  }

  Future<_SearchWhere> _buildWhere({
    required String text,
    required int? accountId,
    required SearchOptions options,
    FeedItem? after,
    bool oldestFirst = false,
    int? insertedAfter,
    int? throughId,
    ReadingLength? readingLength,
    List<int>? excludeFeedIds,
  }) async {
    final titleOnly = options.field == SearchField.title;
    if (!titleOnly && throughId == null) await indexBatch();
    final fields = options.field == SearchField.all
        ? ['title', 'summary', 'content']
        : [options.field.name];
    final variables = <Variable>[];
    String bindInt(int value) {
      variables.add(Variable<int>(value));
      return '?${variables.length}';
    }

    final since = options.since(DateTime.now());
    final compare = oldestFirst ? '>' : '<';
    final lower = insertedAfter == null ? null : bindInt(insertedAfter);
    final upper = throughId == null ? null : bindInt(throughId);
    final conditions = [
      if (after != null)
        '(a.published_at,a.id) $compare (${bindInt(after.publishedAt.millisecondsSinceEpoch ~/ 1000)},${bindInt(after.id)})',
      if (lower != null) 'a.id > $lower',
      if (upper != null) 'a.id <= $upper',
      if (readingLength != null) ...[
        'a.content_type = 0 AND a.audio_url IS NULL AND a.video_url IS NULL',
        readingLength == ReadingLength.short
            ? 'a.reading_time_minutes BETWEEN 1 AND 5'
            : 'a.reading_time_minutes >= 15',
      ],
      accountId == null
          ? 'a.account_id IS NULL'
          : 'a.account_id = ${bindInt(accountId)}',
      if (options.feedId != null) 'a.feed_id = ${bindInt(options.feedId!)}',
      if (excludeFeedIds != null && excludeFeedIds.isNotEmpty)
        'a.feed_id NOT IN (${excludeFeedIds.map(bindInt).join(',')})',
      if (options.folderId != null)
        'a.feed_id IN (SELECT id FROM feeds WHERE folder_id = ${bindInt(options.folderId!)})',
      if (options.tagId != null)
        'a.id IN (SELECT item_id FROM tagged_items WHERE tag_id = ${bindInt(options.tagId!)})',
      if (options.starred) 'a.is_starred = 1',
      if (options.unread) 'a.is_read = 0',
      if (since != null)
        'a.published_at >= ${bindInt(since.millisecondsSinceEpoch ~/ 1000)}',
    ];
    variables.add(Variable<String>(text));
    final term = '?${variables.length}';
    String hit(String column) => 'instr(lower($column),lower($term))';
    String snippet(String column) =>
        'substr($column,max(1,${hit(column)}-24),140)';
    var join = '';
    var summary = 'a.summary';
    if (titleOnly) {
      conditions.add('${hit('a.title')}>0');
    } else {
      join = 'LEFT JOIN article_search s ON s.rowid=a.id';
      final indexed = text.runes.length >= 3 &&
          (await db
                  .customSelect(
                      "SELECT sql FROM sqlite_master WHERE name='article_search'")
                  .getSingle())
              .read<String>('sql')
              .contains('fts5');
      final String match;
      if (indexed) {
        final phrase = text.replaceAll('"', '""');
        variables.add(Variable<String>('{${fields.join(' ')}} : "$phrase"'));
        match = 'article_search MATCH ?${variables.length}';
      } else {
        match = fields.map((f) => '${hit(f)}>0').join(' OR ');
      }
      final pending = fields.map((f) => '${hit('p.$f')}>0').join(' OR ');
      // Bound both arms of the search to avoid rebuilding the entire result
      // set for every page. Pending articles remain searchable during backfill.
      String range(String id) => lower != null && upper != null
          ? 'AND $id > $lower AND $id <= $upper'
          : '';
      conditions.add('''a.id IN (
        SELECT rowid FROM article_search WHERE ($match) ${range('rowid')}
        UNION ALL SELECT p.id FROM feed_items p WHERE p.id IN (SELECT id FROM search_pending) ${range('p.id')} AND ($pending)
      )''');
      const body = 'coalesce(s.content,a.content)';
      const preview = 'coalesce(s.summary,a.summary)';
      summary =
          'CASE ${fields.contains('summary') ? 'WHEN ${hit(preview)}>0 THEN ${snippet(preview)}' : ''} '
          '${fields.contains('content') ? 'WHEN ${hit(body)}>0 THEN ${snippet(body)}' : ''} ELSE $preview END';
    }
    return _SearchWhere(
      conditions: conditions,
      variables: variables,
      join: join,
      summary: summary,
    );
  }
}

class _SearchWhere {
  _SearchWhere({
    required this.conditions,
    required this.variables,
    required this.join,
    required this.summary,
  });

  final List<String> conditions;
  final List<Variable> variables;
  final String join;
  final String summary;
}
