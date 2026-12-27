part of 'reading_position_sync.dart';

// Local row ids and pixel offsets are not portable across devices.
typedef _TimelineAnchor = ({String feed, String article, int saved});

extension _TimelineSync on ReadingPositionSyncService {
  static String _digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static const _kind = 'timeline_positions';
  static final _view =
      RegExp(r'^(newest|oldest)/(true|false)/(any|short|long)/(true|false)$');

  Future<ReadingPositionSyncResult> _syncTimelines(
      int? account,
      WebDavConfig config,
      String scope,
      Future<void> Function() checkGrant) async {
    final uri = config.baseUri.resolve('reeder-timelines-$scope.json');
    for (var attempt = 0;; attempt++) {
      await checkGrant();
      final (:etag, :data) = await _readFile(config, uri, _kind);
      final remote = _decodeTimelines(data);
      final lists = await _timelineKeys(account);
      final local = await _localTimelines(account, lists);
      final merged = {...remote};
      var changed = false;
      for (final entry in local.entries) {
        if (entry.value.saved > (remote[entry.key]?.saved ?? 0)) {
          merged[entry.key] = entry.value;
          changed = true;
        }
      }
      if (changed) {
        await checkGrant();
        try {
          await _writeFile(
              config,
              uri,
              {
                'format': ReadingPositionSyncService._format,
                'kind': _kind,
                'positions': {
                  for (final e in merged.entries)
                    e.key: {
                      'feed': e.value.feed,
                      'article': e.value.article,
                      'saved': e.value.saved,
                    }
                },
              },
              etag);
        } on DioException catch (error) {
          if (attempt == 0 && error.response?.statusCode == 412) continue;
          rethrow;
        }
      }
      final incoming = <String, _TimelineAnchor>{
        for (final e in remote.entries)
          if (e.value.saved >= (local[e.key]?.saved ?? 0) &&
              e.value != local[e.key])
            e.key: e.value,
      };
      final applied = incoming.isEmpty
          ? 0
          : await _applyTimelines(account, incoming, local, checkGrant);
      return (applied: applied, total: merged.length);
    }
  }

  Map<String, _TimelineAnchor> _decodeTimelines(Map<String, dynamic>? data) {
    if (data == null) return {};
    const invalid = FormatException('Invalid timeline positions');
    final raw = data['positions'];
    if (raw is! Map) throw invalid;
    final result = <String, _TimelineAnchor>{};
    final latest = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300;
    bool hash(dynamic value) =>
        value is String &&
        ReadingPositionSyncService._keyPattern.hasMatch(value);
    for (final entry in raw.entries) {
      final key = entry.key as String;
      final item = entry.value;
      if (key.length < 66 ||
          key[64] != '/' ||
          !hash(key.substring(0, 64)) ||
          !_view.hasMatch(key.substring(65)) ||
          item is! Map ||
          !hash(item['article']) ||
          !hash(item['feed'])) {
        throw invalid;
      }
      final saved = item['saved'];
      if (saved is! int || saved <= 0 || saved > latest) throw invalid;
      result[key] = (
        feed: item['feed'] as String,
        article: item['article'] as String,
        saved: saved
      );
    }
    return result;
  }

  Future<Map<String, String>> _timelineKeys(int? account) async {
    final keys = <String, String>{};
    final seen = <String, String>{};
    void add(String name, Object identity) {
      final hash = _digest(jsonEncode(identity));
      // Skip ambiguous names rather than restore another folder's position.
      final other = seen[hash];
      if (other != null) {
        keys.remove(other);
        return;
      }
      keys[name] = hash;
      seen[hash] = name;
    }

    for (final name in [
      'all',
      'unread',
      'articles',
      'podcasts',
      'videos',
      'recent',
      'smart_short',
      'smart_deep',
      'smart_resume',
      'smart_commute',
      'smart_weekend',
      'smart_favorites',
      'smart_offline'
    ]) {
      add(name, name);
    }
    final rows = await _db.customSelect('''
      SELECT 'feed_' || id AS name, 'feed:' || trim(feed_url) AS identity FROM feeds WHERE account_id IS ?1
      UNION ALL SELECT 'folder_' || id, 'folder:' || name FROM folders WHERE account_id IS ?1
      UNION ALL SELECT 'tag_' || id, 'tag:' || is_built_in || ':' || name FROM tags WHERE account_id IS ?1
    ''', variables: [Variable<int>(account)]).get();
    for (final row in rows) {
      add(row.read<String>('name'), row.read<String>('identity'));
    }
    final filters = await (_db.select(_db.filters)
          ..where((f) => account == null
              ? f.accountId.isNull()
              : f.accountId.equals(account)))
        .get();
    for (final f in filters) {
      Map<String, dynamic>? search;
      final encoded = f.savedSearch;
      if (encoded != null) {
        try {
          search = jsonDecode(SavedSearch.decode(encoded).encode())
              as Map<String, dynamic>;
        } on FormatException {
          continue;
        }
        var missing = false;
        for (final field in ['feed', 'folder', 'tag']) {
          final id = search[field];
          if (id == null) continue;
          final identity = keys['${field}_$id'];
          if (identity == null) missing = true;
          search[field] = identity;
        }
        if (missing) continue;
      }
      add('filter_${f.id}', [
        'filter',
        f.name,
        search,
        f.includeKeywords,
        f.excludeKeywords,
        f.mediaTypes,
        f.feedTypes,
        f.matchWholeWord
      ]);
    }
    return keys;
  }

  Future<Map<String, _TimelineAnchor>> _localTimelines(
      int? account, Map<String, String> lists) async {
    final rows = await _db.customSelect('''
      SELECT p.timeline_id, p.saved_at, f.feed_url, a.url FROM scroll_positions p
      JOIN feed_items a ON p.last_item_id = a.id AND p.account_id IS a.account_id
      JOIN feeds f ON f.id = a.feed_id AND f.account_id IS a.account_id
      WHERE p.account_id IS ? AND trim(f.feed_url) <> '' AND trim(a.url) <> ''
    ''', variables: [Variable<int>(account)]).get();
    final result = <String, _TimelineAnchor>{};
    for (final row in rows) {
      final parts = row.read<String>('timeline_id').split('/');
      if (parts.length != 6 || parts.first != '${account ?? 0}') continue;
      final list = lists[parts[1]];
      final view = parts.skip(2).join('/');
      if (list == null || !_view.hasMatch(view)) continue;
      final url = row.read<String>('feed_url').trim();
      result['$list/$view'] = (
        feed: _digest(url),
        article:
            ReadingPositionSyncService.articleKey(url, row.read<String>('url')),
        saved: row.read<int>('saved_at')
      );
    }
    return result;
  }

  Future<int> _applyTimelines(
      int? account,
      Map<String, _TimelineAnchor> incoming,
      Map<String, _TimelineAnchor> snapshot,
      Future<void> Function() checkGrant) async {
    await checkGrant();
    final keys = await _timelineKeys(account);
    final lists = keys.map((k, v) => MapEntry(v, k));
    incoming.removeWhere((k, _) => !lists.containsKey(k.substring(0, 64)));
    if (incoming.isEmpty) return 0;
    final feeds = await _db.customSelect(
        'SELECT id, feed_url FROM feeds WHERE account_id IS ?',
        variables: [Variable<int>(account)]).get();
    final wanted = <String, Set<String>>{};
    for (final item in incoming.values) {
      (wanted[item.feed] ??= {}).add(item.article);
    }
    final articles = <String, ({int id, int date})>{};
    for (final feed in feeds) {
      final url = feed.read<String>('feed_url').trim();
      final targets = wanted[_digest(url)];
      if (targets == null) continue;
      var cursor = 0;
      while (targets.isNotEmpty) {
        final rows = await _db.customSelect(
            'SELECT id, url, published_at FROM feed_items WHERE account_id IS ? AND feed_id = ? AND id > ? ORDER BY id LIMIT 300',
            variables: [
              Variable<int>(account),
              Variable<int>(feed.read<int>('id')),
              Variable(cursor)
            ]).get();
        for (final row in rows) {
          cursor = row.read<int>('id');
          final key = ReadingPositionSyncService.articleKey(
              url, row.read<String>('url'));
          if (!targets.remove(key)) continue;
          articles[key] = (id: cursor, date: row.read<int>('published_at'));
          if (targets.isEmpty) break;
        }
        if (rows.length < 300) break;
      }
    }
    return _db.transaction(() async {
      await checkGrant();
      // Same-second saves prefer the accepted DAV snapshot unless we scrolled during I/O.
      final current = await _localTimelines(account, keys);
      var count = 0;
      for (final e in incoming.entries) {
        if (current[e.key] != snapshot[e.key]) continue;
        final list = lists[e.key.substring(0, 64)];
        final target = articles[e.value.article];
        if (list == null || target == null) continue;
        final timeline = '${account ?? 0}/$list/${e.key.substring(65)}';
        count += await _db.customUpdate('''
          INSERT INTO scroll_positions(timeline_id, account_id, last_item_id, item_date, saved_at, item_offset, scroll_offset)
          VALUES (?, ?, ?, ?, ?, 0, 0)
          ON CONFLICT(timeline_id) DO UPDATE SET last_item_id=excluded.last_item_id,
            item_date=excluded.item_date, saved_at=excluded.saved_at, item_offset=0, scroll_offset=0
          WHERE scroll_positions.saved_at <= excluded.saved_at AND scroll_positions.account_id IS excluded.account_id
        ''', variables: [
          Variable(timeline),
          Variable<int>(account),
          Variable(target.id),
          Variable(target.date),
          Variable(e.value.saved)
        ], updates: {
          _db.scrollPositions
        });
      }
      await checkGrant();
      return count;
    });
  }
}
