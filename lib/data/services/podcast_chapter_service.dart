import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../features/article_detail/widgets/article_link_preview_fetch.dart';
import 'podcast_service.dart';

final podcastChapterServiceProvider =
    Provider<PodcastChapterService>((_) => PodcastChapterService());

/// Only public unicast destinations, including every DNS answer on every hop.
bool _publicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 16) {
    // Global unicast excluding 6to4, special-purpose and documentation ranges.
    final prefix = ByteData.sublistView(bytes).getUint32(0);
    return bytes[0] & 0xe0 == 0x20 &&
        prefix & 0xffff0000 != 0x20020000 &&
        prefix & 0xfffffe00 != 0x20010000 &&
        prefix != 0x20010db8 &&
        prefix & 0xfffff000 != 0x3fff0000;
  }
  if (bytes.length != 4) return false;
  final a = bytes[0], b = bytes[1], c = bytes[2];
  if (a == 0 || a == 10 || a == 127 || a >= 224) return false;
  if (a == 100 && b >= 64 && b <= 127) return false;
  if (a == 169 && b == 254) return false;
  if (a == 172 && b >= 16 && b <= 31) return false;
  if (a == 192 &&
      (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))) {
    return false;
  }
  if (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) return false;
  return !(a == 203 && b == 0 && c == 113);
}

Uri? podcastChapterUri(String? link, {Uri? base}) {
  if (link == null || link.trim().isEmpty || link.length > 8192) return null;
  final parsed = Uri.tryParse(link.trim());
  if (parsed == null) return null;
  final uri = base?.resolveUri(parsed) ?? parsed;
  if (!(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  final host = uri.host.replaceFirst(RegExp(r'\.$'), '');
  if (host.isEmpty ||
      host.contains('%') ||
      host == 'localhost' ||
      const ['.localhost', '.local', '.internal', '.home.arpa']
          .any(host.endsWith)) {
    return null;
  }
  final literal = InternetAddress.tryParse(host);
  if (literal != null) {
    if (!_publicAddress(literal)) return null;
  } else if (!host.contains('.') || RegExp(r'^[0-9.]+$').hasMatch(host)) {
    return null;
  }
  return uri.removeFragment();
}

class PodcastChapterService {
  PodcastChapterService({
    this.directory = getTemporaryDirectory,
    this.transport = const IoLinkPreviewTransport(),
    DnsResolver? resolve,
    this.timeout = const Duration(seconds: 6),
  }) : resolve = resolve ?? InternetAddress.lookup;

  final Future<Directory> Function() directory;
  final LinkPreviewTransport transport;
  final DnsResolver resolve;
  final Duration timeout;
  static const maxBytes = 512 * 1024;

  // Subscriptions, refreshes and account removal can use different instances.
  static Future<void> _writes = Future.value();
  Future<void> _mutate(Future<void> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _root() async =>
      Directory('${(await directory()).path}/reeder-chapters');

  Future<Directory> _scope(int? account) async =>
      Directory('${(await _root()).path}/${account ?? 'local'}');

  Future<File> _index(int feedId, int? account) async =>
      File('${(await _scope(account)).path}/$feedId.json');

  Future<void> clearAccount(int? account) => _clear(() => _scope(account));
  Future<void> clearAll() => _clear(_root);

  Future<void> _clear(Future<Directory> Function() resolveDirectory) =>
      _mutate(() async {
        try {
          final dir = await resolveDirectory();
          await dir.delete(recursive: true);
        } on PathNotFoundException {
          // This account may never have played a podcast.
        } on MissingPluginException {
          if (Platform.isAndroid || Platform.isIOS) rethrow;
        }
      });

  // Match storeItems' per-feed article identity without retaining article URLs.
  String _key(String url) => sha256.convert(utf8.encode(url)).toString();

  Future<Map<String, String>> _read(File file) async {
    if (!await file.exists()) return {};
    try {
      return Map<String, String>.from(jsonDecode(await file.readAsString()));
    } catch (_) {
      return {};
    }
  }

  /// Keep older episodes outside the current RSS window. A missing tag on a
  /// refreshed episode removes its previous link.
  Future<void> update(int feedId, int? account, Map<String, String?> links) =>
      _mutate(() async {
        try {
          final file = await _index(feedId, account);
          final index = await _read(file);
          if (index.isEmpty && links.values.every((url) => url == null)) return;
          var changed = false;
          for (final entry in links.entries) {
            final key = _key(entry.key);
            if (index[key] == entry.value) continue;
            changed = true;
            if (entry.value == null) {
              index.remove(key);
            } else {
              index[key] = entry.value!;
            }
          }
          if (!changed) return;
          if (index.isEmpty) {
            await file.delete();
            return;
          }
          await file.parent.create(recursive: true);
          final temp =
              File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
          await temp.writeAsString(jsonEncode(index));
          await temp.rename(file.path);
        } catch (_) {
          // Disposable metadata must not fail a subscription or refresh.
        }
      });

  Future<List<PodcastChapter>> load(FeedItem episode) async {
    try {
      final file = await _index(episode.feedId, episode.accountId);
      final links = await _read(file);
      var uri = podcastChapterUri(links[_key(episode.url)]);
      final elapsed = Stopwatch()..start();
      Duration remaining() {
        final left = timeout - elapsed.elapsed;
        if (left <= Duration.zero) throw const HttpException('Chapter timeout');
        return left;
      }

      for (var hop = 0; uri != null && hop <= 3; hop++) {
        final literal = InternetAddress.tryParse(uri.host);
        final addresses = literal == null
            ? await resolve(uri.host).timeout(remaining())
            : [literal];
        if (addresses.isEmpty || !addresses.every(_publicAddress)) {
          return const [];
        }
        // The transport connects directly to this IP and preserves TLS SNI.
        final limit = remaining();
        final response = await transport
            .get(uri,
                address: addresses.first,
                maxBytes: maxBytes,
                acceptHeader: 'application/json+chapters, application/json',
                timeout: limit)
            .timeout(limit);
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          uri = podcastChapterUri(response.location, base: uri);
          continue;
        }
        if (response.statusCode != HttpStatus.ok ||
            response.body.length > maxBytes) {
          return const [];
        }
        return chaptersFromJson(utf8.decode(response.body));
      }
    } catch (_) {
      // Invalid or unavailable publisher metadata leaves the local chapters intact.
    }
    return const [];
  }
}
