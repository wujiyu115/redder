import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:xml/xml_events.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/opml_parser.dart';
import '../../features/article_detail/widgets/article_link_preview_fetch.dart';
import '../datasources/remote/rss_remote_ds.dart';
import '../repositories/feed_repository.dart';
import 'podcast_chapter_service.dart';

class RemoteOpmlPreview {
  RemoteOpmlPreview._(
      this._owner, this.list, this.trackingId, List<FlatOpmlFeed> additions)
      : additions = List.unmodifiable(additions);

  final RemoteOpmlService _owner;
  final String list;
  final int trackingId;
  final List<FlatOpmlFeed> additions;
}

class RemoteOpmlList {
  const RemoteOpmlList._(this.id, this.url, this._watch);

  final int id;
  final String url;
  final _Watch _watch;
  bool get enabled => _watch.nextMs != null;
  int get pendingCount => _watch.pending.length;
}

// Keep the daily download deadline separate from the next delivery attempt.
typedef _Unsent = ({int nextCheckMs, Set<String> feeds});

// A new row id invalidates in-flight checks, including off/on round trips.
class _Watch {
  const _Watch(
      {this.revision,
      this.nextMs,
      this.seen = const {},
      this.pending = const {},
      this.unsent});

  final int? revision;
  final int? nextMs;
  final Set<String> seen;
  final Set<String> pending;
  final _Unsent? unsent;

  static const prefix = 'opml-watch:';
  static String key(int id) => '$prefix$id:';

  static _Watch parse(HomeEntry row) {
    try {
      final data =
          jsonDecode(row.name.substring(row.name.lastIndexOf(':') + 1));
      if (data case [int? next, List seen, List pending, ...var extra]) {
        _Unsent? unsent;
        if (extra case [int nextCheckMs, List feeds]) {
          unsent = (nextCheckMs: nextCheckMs, feeds: Set<String>.from(feeds));
        } else if (extra.isNotEmpty) {
          return const _Watch();
        }
        return _Watch(
            revision: row.id,
            nextMs: next,
            unsent: unsent,
            seen: Set<String>.from(seen),
            pending: Set<String>.from(pending));
      }
    } on FormatException {
      // A damaged or unknown record must never opt a list in.
    } on TypeError {
      // Invalid digest lists.
    }
    return const _Watch();
  }
}

/// Only local subscriptions (home_entries scope 0, feeds.account_id NULL).
class RemoteOpmlService {
  RemoteOpmlService({
    required this.isLocal,
    this.transport = const IoLinkPreviewTransport(),
    DnsResolver? resolve,
    this.timeout = const Duration(seconds: 8),
    this.now = DateTime.now,
  }) : resolve = resolve ?? InternetAddress.lookup;

  final bool Function() isLocal;
  final LinkPreviewTransport transport;
  final DnsResolver resolve;
  final Duration timeout;
  final DateTime Function() now;
  static const _prefix = 'opml:';
  static const maxBytes = 1024 * 1024;
  AppDatabase get _db => AppDatabase.instance;

  void _requireLocal() {
    if (!isLocal()) throw StateError('Local account required');
  }

  Future<List<String>> lists() async {
    _requireLocal();
    final rows = await (_db.select(_db.homeEntries)
          ..where((t) => t.scope.equals(0) & t.name.like('$_prefix%')))
        .get();
    _requireLocal();
    return [for (final row in rows) row.name.substring(_prefix.length)];
  }

  SimpleSelectStatement<$HomeEntriesTable, HomeEntry> _rows() =>
      _db.select(_db.homeEntries)
        ..where((t) =>
            t.scope.equals(0) &
            (t.name.like('$_prefix%') | t.name.like('${_Watch.prefix}%')));

  List<RemoteOpmlList> _decode(List<HomeEntry> rows) {
    final watches = {
      for (final row in rows)
        if (row.name.startsWith(_Watch.prefix))
          row.name.split(':')[1]: _Watch.parse(row),
    };
    return [
      for (final row in rows)
        if (row.name.startsWith(_prefix))
          RemoteOpmlList._(row.id, row.name.substring(_prefix.length),
              watches['${row.id}'] ?? const _Watch()),
    ];
  }

  Future<bool> hasActiveChecks() async {
    if (!await _localAccount()) return false;
    // Check the leading deadline without loading or decoding feed digests.
    final active = await _db.customSelect('''
      SELECT 1 FROM home_entries AS w JOIN home_entries AS l
        ON l.id = CAST(substr(w.name, length('${_Watch.prefix}') + 1) AS INTEGER)
      WHERE w.scope = 0 AND l.scope = 0 AND l.name LIKE '$_prefix%'
        AND w.name LIKE '${_Watch.prefix}%'
        AND substr(w.name, instr(w.name, '[') + 1, 1) BETWEEN '0' AND '9'
      LIMIT 1
    ''').getSingleOrNull();
    return active != null && isLocal();
  }

  Stream<List<RemoteOpmlList>> watchLists() {
    _requireLocal();
    return _rows().watch().where((_) => isLocal()).map(_decode);
  }

  Future<_Watch> _watch(int id) async {
    final row = await (_db.select(_db.homeEntries)
          ..where((t) => t.scope.equals(0) & t.name.like('${_Watch.key(id)}%')))
        .getSingleOrNull();
    return row == null ? const _Watch() : _Watch.parse(row);
  }

  Future<int> _clearWatch(int id) => (_db.delete(_db.homeEntries)
        ..where((t) => t.scope.equals(0) & t.name.like('${_Watch.key(id)}%')))
      .go();

  Future<int> _save(int id, _Watch value) async {
    await _clearWatch(id);
    final data = jsonEncode([
      value.nextMs,
      value.seen.toList(),
      value.pending.toList(),
      if (value.unsent case final unsent?) ...[
        unsent.nextCheckMs,
        unsent.feeds.toList()
      ],
    ]);
    final revision = await _db.into(_db.homeEntries).insert(
        HomeEntriesCompanion.insert(scope: 0, name: '${_Watch.key(id)}$data'));
    _requireLocal();
    return revision;
  }

  Future<void> setEnabled(RemoteOpmlList list, bool enabled) =>
      _db.transaction(() async {
        if (await _trackingId(list.url) != list.id) {
          throw StateError('List tracking changed');
        }
        final current = await _watch(list.id);
        if ((current.nextMs != null) == enabled) return;
        await _save(
            list.id, _Watch(nextMs: enabled ? 0 : null, seen: current.seen));
      });

  Future<void> stop(String list) => _db.transaction(() async {
        final id = await _trackingId(list);
        if (id == null) return;
        await _clearWatch(id);
        await (_db.delete(_db.homeEntries)..where((t) => t.id.equals(id))).go();
        _requireLocal();
      });

  Set<String> _digests(List<FlatOpmlFeed> feeds) => {
        for (final feed in feeds)
          sha256.convert(utf8.encode(feed.feedUrl)).toString(),
      };

  int get _tomorrow =>
      now().add(const Duration(days: 1)).millisecondsSinceEpoch;

  Future<bool> _localAccount() async =>
      isLocal() &&
      await (_db.select(_db.syncAccounts)
                ..where((t) => t.isActive.equals(true))
                ..limit(1))
              .getSingleOrNull() ==
          null &&
      isLocal();

  Future<bool> _current(RemoteOpmlList list, int? revision) async =>
      await _localAccount() &&
      await _trackingId(list.url) == list.id &&
      (await _watch(list.id)).revision == revision &&
      isLocal();

  /// [notify] must throw if delivery fails or its scheduler has been disposed.
  Future<void> checkDue(
      {required Future<void> Function(
              int trackingId, int count, Future<bool> Function() stillCurrent)
          notify}) async {
    if (!await _localAccount()) return;
    final elapsed = Stopwatch()..start();
    const totalBudget = Duration(seconds: 12);
    final due = _decode(await _rows().get())
        .where((list) =>
            list.enabled && list._watch.nextMs! <= now().millisecondsSinceEpoch)
        .toList()
      ..sort((a, b) => a._watch.nextMs!.compareTo(b._watch.nextMs!));
    for (final list in due.take(2)) {
      if (!isLocal() || elapsed.elapsed >= totalBudget) return;
      final watch = list._watch;
      try {
        // Reserve delivery as well as downloads across foreground/headless runs.
        final retryAt =
            now().add(const Duration(minutes: 15)).millisecondsSinceEpoch;
        final claim = await _db.transaction(() async {
          if (!await _current(list, watch.revision)) return null;
          return _save(
              list.id,
              _Watch(
                  nextMs: retryAt,
                  seen: watch.seen,
                  pending: watch.pending,
                  unsent: watch.unsent));
        });
        if (claim == null) continue;
        var revision = claim;
        var state = watch;
        if (watch.unsent == null ||
            watch.unsent!.nextCheckMs <= now().millisecondsSinceEpoch) {
          final budget = totalBudget - elapsed.elapsed;
          if (budget <= Duration.zero) return;
          final uri = _uri(list.url, list: true);
          if (uri == null) continue;
          final seen = _digests(await _additions(uri, budget: budget));
          final fresh = seen.difference(watch.seen);
          final pending = watch.pending.intersection(seen)..addAll(fresh);
          final unreported =
              watch.unsent?.feeds.intersection(seen) ?? <String>{};
          unreported.addAll(fresh);
          final nextCheckMs = _tomorrow;
          state = _Watch(
              nextMs: unreported.isEmpty ? nextCheckMs : retryAt,
              seen: seen,
              pending: pending,
              unsent: unreported.isEmpty
                  ? null
                  : (nextCheckMs: nextCheckMs, feeds: unreported));
          final saved = await _db.transaction(() async {
            if (!await _current(list, claim)) return null;
            return _save(list.id, state);
          });
          if (saved == null) continue;
          revision = saved;
        }
        final unsent = state.unsent;
        if (unsent == null) continue;
        Future<bool> stillCurrent() => _current(list, revision);
        if (!await stillCurrent()) continue;
        await notify(list.id, unsent.feeds.length, stillCurrent);
        // Only a successful callback acknowledges delivery. Keep the page hint.
        await _db.transaction(() async {
          if (!await stillCurrent()) return;
          await _save(
              list.id,
              _Watch(
                  nextMs: unsent.nextCheckMs,
                  seen: state.seen,
                  pending: state.pending));
        });
      } catch (_) {
        // A bad list or unavailable notifications must not block the next list.
      }
    }
  }

  Future<RemoteOpmlPreview> check(String url, {bool add = false}) async {
    _requireLocal();
    final list = _uri(url, list: true);
    if (list == null) throw const FormatException();
    final name = list.toString();
    final originalId = await _trackingId(name);
    if (!add && originalId == null) throw StateError('List not tracked');
    final additions = await _additions(list);
    final id = await _db.transaction(() async {
      if (await _trackingId(name) != originalId) {
        throw StateError('List tracking changed');
      }
      final id = originalId ??
          await _db.into(_db.homeEntries).insert(
              HomeEntriesCompanion.insert(scope: 0, name: '$_prefix$name'));
      final enabled = (await _watch(id)).nextMs != null;
      await _save(
          id,
          _Watch(
              nextMs: enabled ? _tomorrow : null, seen: _digests(additions)));
      return id;
    });
    _requireLocal();
    return RemoteOpmlPreview._(this, name, id, additions);
  }

  Future<List<FlatOpmlFeed>> _additions(Uri list, {Duration? budget}) async {
    final content = await _fetch(list, list: true, budget: budget);
    final feeds = OpmlParser.flatten(OpmlParser.parse(content));
    if (feeds.length > 200) throw const FormatException();
    _requireLocal();
    final existing = await (_db.selectOnly(_db.feeds)
          ..addColumns([_db.feeds.feedUrl])
          ..where(_db.feeds.accountId.isNull()))
        .get();
    final seen = {
      for (final row in existing)
        Uri.tryParse(row.read(_db.feeds.feedUrl)!)?.removeFragment(),
    };
    final additions = <FlatOpmlFeed>[];
    for (final feed in feeds) {
      final uri = _uri(feed.feedUrl, list: false);
      if (uri == null || !seen.add(uri)) continue;
      final title = feed.title.trim();
      additions.add(FlatOpmlFeed(
          title: title.isEmpty || title.length > 200 ? uri.host : title,
          feedUrl: uri.toString()));
    }
    return additions;
  }

  Future<int?> _trackingId(String list) async {
    _requireLocal();
    final row = await (_db.select(_db.homeEntries)
          ..where((t) => t.scope.equals(0) & t.name.equals('$_prefix$list')))
        .getSingleOrNull();
    _requireLocal();
    return row?.id;
  }

  Future<int> importSelected(
      RemoteOpmlPreview preview, Set<String> selected) async {
    _requireLocal();
    if (preview._owner != this) return 0;
    final feeds = FeedRepository();
    final rss = RssRemoteDataSource();
    final elapsed = Stopwatch()..start();
    var imported = 0;
    for (final feed in preview.additions) {
      final url = feed.feedUrl;
      if (!selected.contains(url)) continue;
      if (elapsed.elapsed >= const Duration(minutes: 1) ||
          await _trackingId(preview.list) != preview.trackingId) {
        break;
      }
      if (await feeds.isSubscribed(url)) continue;
      try {
        final content = await _fetch(Uri.parse(url), list: false);
        final parsed = rss.parseFeed(content, url);
        final meta = parsed.feed;
        if (parsed.items.isEmpty &&
            ![
              if (meta.title != 'Untitled Feed') meta.title,
              meta.description,
              meta.siteUrl,
              meta.iconUrl
            ].any((value) => value != null && value.trim().isNotEmpty)) {
          continue;
        }
        // Check the tracking row and write the parsed feed in one transaction.
        final added = await _db.transaction(() async {
          if (await _trackingId(preview.list) != preview.trackingId) {
            return false;
          }
          await feeds.addFeed(url, parsed: parsed);
          _requireLocal();
          return true;
        });
        if (!added) break;
        imported++;
      } catch (_) {
        _requireLocal();
        // One unavailable or unsafe source must not block the next selection.
      }
    }
    _requireLocal();
    return imported;
  }

  static final _sensitiveKey = RegExp(
      r'token|secret|password|passwd|passkey|passphrase|signature|credential|bearer|authorization|'
      r'apikey|accesskey|authkey|authcode|privatekey|sessionid|sessionkey|'
      r'^(auth|key|sig|sign|pass|pwd|session|oauth)$');
  static final _keySeparators = RegExp('[^a-z0-9]');

  Uri? _uri(String? value, {required bool list, Uri? base}) {
    final uri = podcastChapterUri(value, base: base);
    // List URLs are persisted and backed up. Avoid guessing which query keys are secrets.
    if (uri == null || !uri.isScheme('https') || (list && uri.hasQuery)) {
      return null;
    }
    if (uri.hasQuery) {
      try {
        for (final key in uri.queryParametersAll.keys) {
          final normalized = key.toLowerCase().replaceAll(_keySeparators, '');
          if (_sensitiveKey.hasMatch(normalized)) return null;
        }
      } on FormatException {
        return null;
      }
    }
    return uri;
  }

  Future<String> _fetch(Uri uri, {required bool list, Duration? budget}) async {
    final duration = budget != null && budget < timeout ? budget : timeout;
    final limit = list ? maxBytes : 2 * maxBytes;
    final elapsed = Stopwatch()..start();
    Duration remaining() {
      final left = duration - elapsed.elapsed;
      if (left <= Duration.zero) throw const HttpException('OPML timeout');
      return left;
    }

    for (var hop = 0; hop <= 3; hop++) {
      _requireLocal();
      final literal = InternetAddress.tryParse(uri.host);
      final addresses = literal == null
          ? await resolve(uri.host).timeout(remaining())
          : [literal];
      if (addresses.isEmpty ||
          addresses.any((ip) =>
              podcastChapterUri(
                  Uri(scheme: 'https', host: ip.address).toString()) ==
              null)) {
        throw const FormatException();
      }
      _requireLocal();
      final left = remaining();
      final response = await transport
          .get(uri,
              address: addresses.first,
              maxBytes: limit,
              acceptHeader: list
                  ? 'application/opml+xml, application/xml, text/xml'
                  : 'application/rss+xml, application/atom+xml, application/xml, text/xml',
              timeout: left)
          .timeout(left);
      _requireLocal();
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final next = _uri(response.location, list: list, base: uri);
        if (next == null) throw const FormatException();
        uri = next;
        continue;
      }
      if (response.statusCode != HttpStatus.ok ||
          response.body.length > limit) {
        throw const FormatException();
      }
      final xml = utf8.decode(response.body);
      _validateXml(xml, list: list);
      return xml;
    }
    throw const FormatException();
  }

  // Bound nesting before running the recursive OPML and feed parsers.
  void _validateXml(String xml, {required bool list}) {
    var depth = 0;
    var outlines = 0;
    var body = false;
    for (final event
        in parseEvents(xml, validateDocument: true, validateNesting: true)) {
      if (event is XmlDoctypeEvent) throw const FormatException();
      if (event is XmlStartElementEvent) {
        if (depth == 0 && list && event.name != 'opml') {
          throw const FormatException();
        }
        if (depth == 1 && event.name == 'body') body = true;
        if (list && event.name == 'outline' && ++outlines > 1000) {
          throw const FormatException();
        }
        if (!event.isSelfClosing && ++depth > 64) throw const FormatException();
      } else if (event is XmlEndElementEvent) {
        depth--;
      }
    }
    if (list && !body) throw const FormatException();
  }
}
