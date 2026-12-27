import 'dart:convert';
import 'dart:io';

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

/// Only local subscriptions (home_entries scope 0, feeds.account_id NULL).
class RemoteOpmlService {
  RemoteOpmlService({
    required this.isLocal,
    this.transport = const IoLinkPreviewTransport(),
    DnsResolver? resolve,
    this.timeout = const Duration(seconds: 8),
  }) : resolve = resolve ?? InternetAddress.lookup;

  final bool Function() isLocal;
  final LinkPreviewTransport transport;
  final DnsResolver resolve;
  final Duration timeout;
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

  Future<void> stop(String list) => _db.transaction(() async {
        _requireLocal();
        await (_db.delete(_db.homeEntries)
              ..where(
                  (t) => t.scope.equals(0) & t.name.equals('$_prefix$list')))
            .go();
        _requireLocal();
      });

  Future<RemoteOpmlPreview> check(String url, {bool add = false}) async {
    _requireLocal();
    final list = _uri(url, list: true);
    if (list == null) throw const FormatException();
    final name = list.toString();
    final originalId = await _trackingId(name);
    if (!add && originalId == null) throw StateError('List not tracked');
    final content = await _fetch(list, list: true);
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
    final id = await _db.transaction(() async {
      if (await _trackingId(name) != originalId) {
        throw StateError('List tracking changed');
      }
      if (originalId != null) return originalId;
      final id = await _db
          .into(_db.homeEntries)
          .insert(HomeEntriesCompanion.insert(scope: 0, name: '$_prefix$name'));
      _requireLocal();
      return id;
    });
    _requireLocal();
    return RemoteOpmlPreview._(this, name, id, additions);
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

  Future<String> _fetch(Uri uri, {required bool list}) async {
    final limit = list ? maxBytes : 2 * maxBytes;
    final elapsed = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - elapsed.elapsed;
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
