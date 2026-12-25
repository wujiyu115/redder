import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;

/// Metadata card loaded only after the user explicitly asks for a web preview.
class LinkPreviewCard {
  const LinkPreviewCard({
    required this.url,
    this.title,
    this.summary,
    this.imageBytes,
  });

  /// Final URL after redirects.
  final String url;
  final String? title;
  final String? summary;
  final Uint8List? imageBytes;
}

/// Thrown when a link preview is unsafe to request or cannot be loaded.
class LinkPreviewFailure implements Exception {
  const LinkPreviewFailure(this.reason);

  final String reason;

  @override
  String toString() => 'LinkPreviewFailure($reason)';
}

/// One HTTP GET response without redirects followed.
class LinkPreviewResponse {
  const LinkPreviewResponse({
    required this.statusCode,
    required this.body,
    this.location,
    this.contentType,
  });

  final int statusCode;
  final Uint8List body;
  final String? location;
  final String? contentType;
}

/// Single-hop GET seam so preview fetching stays testable without a network.
abstract class LinkPreviewTransport {
  Future<LinkPreviewResponse> get(
    Uri url, {
    required InternetAddress address,
    required int maxBytes,
    required String acceptHeader,
    required Duration timeout,
  });
}

typedef DnsResolver = Future<List<InternetAddress>> Function(String host);

/// Default transport: each request uses a fresh client with no cookies, no
/// credentials and no caller headers, so nothing is forwarded.
class IoLinkPreviewTransport implements LinkPreviewTransport {
  const IoLinkPreviewTransport();

  @override
  Future<LinkPreviewResponse> get(
    Uri url, {
    required InternetAddress address,
    required int maxBytes,
    required String acceptHeader,
    required Duration timeout,
  }) async {
    var cancelled = false;
    RawSocket? pinned;
    final client = HttpClient();
    client
      ..connectionTimeout = timeout
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, _, __) async {
        // Pin the vetted IP. TLS still uses the URL host for SNI and certificates.
        final tcp = await RawSocket.startConnect(address, uri.port);
        final raw = await tcp.socket;
        if (cancelled) {
          await raw.close();
          throw const SocketException('Connection cancelled');
        }
        pinned = raw;
        final Future<RawSocket> socket = uri.scheme == 'http'
            ? Future<RawSocket>.value(raw)
            : RawSecureSocket.secure(raw, host: uri.host);
        return ConnectionTask.fromSocket<Socket>(
          socket.then((socket) {
            if (cancelled) {
              unawaited(socket.close());
              throw const SocketException('Connection cancelled');
            }
            pinned = socket;
            return _PinnedSocket(socket);
          }),
          () {
            cancelled = true;
            final socket = pinned;
            if (socket != null) unawaited(socket.close());
          },
        );
      };
    final deadline = Timer(timeout, () {
      cancelled = true;
      client.close(force: true);
    });
    try {
      final request = await client.getUrl(url);
      request
        ..followRedirects = false
        ..persistentConnection = false;
      request.headers.set(HttpHeaders.acceptHeader, acceptHeader);
      final response = await request.close();
      final body = BytesBuilder(copy: false);
      if (response.statusCode == HttpStatus.ok) {
        if (response.contentLength > maxBytes) {
          throw const LinkPreviewFailure('response too large');
        }
        await for (final chunk in response) {
          if (body.length + chunk.length > maxBytes) {
            throw const LinkPreviewFailure('response too large');
          }
          body.add(chunk);
        }
      }
      return LinkPreviewResponse(
        statusCode: response.statusCode,
        body: body.takeBytes(),
        location: response.headers.value(HttpHeaders.locationHeader),
        contentType: response.headers.contentType?.mimeType,
      );
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }
}

/// Wraps a raw (plain or TLS) socket as a [Socket] with a working [destroy].
///
/// `SecureSocket.secure` detaches the raw socket from its [Socket], so the
/// wrapper can no longer close the connection while a TLS handshake stalls.
/// Keeping the [RawSocket] reachable lets cancel close it at any stage.
class _PinnedSocket extends Stream<Uint8List> implements Socket {
  _PinnedSocket(this._raw) {
    _controller = StreamController<Uint8List>(
      onPause: () => _raw.readEventsEnabled = false,
      onResume: () {
        _raw.readEventsEnabled = true;
        _pumpReads();
      },
    );
    _raw.listen(_onEvent, onError: _onError, onDone: _onDone);
  }

  final RawSocket _raw;
  late final StreamController<Uint8List> _controller;
  final Completer<void> _done = Completer<void>();
  final List<Completer<void>> _flushWaiters = [];
  Encoding _encoding = utf8;
  List<int>? _writeBuffer;
  int _writeOffset = 0;
  bool _writeClosed = false;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void _onEvent(RawSocketEvent event) {
    switch (event) {
      case RawSocketEvent.read:
        _pumpReads();
      case RawSocketEvent.write:
        _flushWrites();
      case RawSocketEvent.readClosed:
      case RawSocketEvent.closed:
        _pumpReads();
        _closeController();
    }
  }

  void _pumpReads() {
    if (_controller.isClosed || _controller.isPaused) return;
    while (_raw.available() > 0) {
      final data = _raw.read();
      if (data == null || data.isEmpty) break;
      _controller.add(data);
    }
  }

  void _flushWrites() {
    final buffer = _writeBuffer;
    if (buffer == null) return;
    while (_writeOffset < buffer.length) {
      final written =
          _raw.write(buffer, _writeOffset, buffer.length - _writeOffset);
      if (written <= 0) {
        _raw.writeEventsEnabled = true; // wait until writable again
        return;
      }
      _writeOffset += written;
    }
    _writeBuffer = null;
    _writeOffset = 0;
    final waiters = List.of(_flushWaiters);
    _flushWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
    if (_writeClosed) unawaited(_raw.close());
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_controller.isClosed) _controller.addError(error, stackTrace);
    _closeController();
  }

  void _onDone() => _closeController();

  void _closeController() {
    if (!_controller.isClosed) _controller.close();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  void add(List<int> data) {
    final pending = _writeBuffer;
    if (pending != null) {
      final merged = Uint8List(pending.length - _writeOffset + data.length)
        ..setRange(0, pending.length - _writeOffset, pending, _writeOffset)
        ..setRange(pending.length - _writeOffset,
            pending.length - _writeOffset + data.length, data);
      _writeBuffer = merged;
    } else {
      _writeBuffer = data;
    }
    _writeOffset = 0;
    _flushWrites();
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _controller.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) {
    final completer = Completer<void>();
    stream.listen(
      add,
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  @override
  Future flush() {
    if (_writeBuffer == null) return Future<void>.value();
    final waiter = Completer<void>();
    _flushWaiters.add(waiter);
    return waiter.future;
  }

  @override
  Future close() {
    _writeClosed = true;
    if (_writeBuffer == null) {
      unawaited(_raw.close());
    } else {
      _flushWrites();
    }
    return done;
  }

  @override
  Future get done => _done.future;

  @override
  void destroy() {
    unawaited(_raw.close());
    _closeController();
  }

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _raw.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);

  @override
  InternetAddress get address => _raw.address;

  @override
  int get port => _raw.port;

  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;

  @override
  int get remotePort => _raw.remotePort;

  @override
  Encoding get encoding => _encoding;

  @override
  set encoding(Encoding value) => _encoding = value;

  @override
  void write(Object? object) => add(_encoding.encode('$object'));

  @override
  void writeln([Object? object = '']) => add(_encoding.encode('$object\n'));

  @override
  void writeCharCode(int charCode) =>
      add(_encoding.encode(String.fromCharCode(charCode)));

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      write(objects.join(separator));
}

const _redirectStatuses = {301, 302, 303, 307, 308};
const _blockedHostSuffixes = [
  '.localhost',
  '.local',
  '.internal',
  '.home.arpa',
];

/// Accepts only absolute http(s) URLs without embedded credentials.
Uri _parsePublicWebUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw const LinkPreviewFailure('invalid url');
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    throw const LinkPreviewFailure('unsupported scheme');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const LinkPreviewFailure('credentials are not allowed');
  }
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (host.contains('%') || uri.port < 1 || uri.port > 65535) {
    throw const LinkPreviewFailure('invalid host or port');
  }
  if (host == 'localhost' || _blockedHostSuffixes.any(host.endsWith)) {
    throw const LinkPreviewFailure('local host');
  }
  final literal = InternetAddress.tryParse(host);
  if (literal == null &&
      (!host.contains('.') || RegExp(r'^[0-9.]+$').hasMatch(host))) {
    throw const LinkPreviewFailure('invalid host');
  }
  if (literal != null && !_isPublicInternetAddress(literal)) {
    throw const LinkPreviewFailure('private address');
  }
  return uri.removeFragment();
}

/// Rejects any address outside the public internet: loopback, private,
/// link-local, CGNAT, multicast and reserved ranges.
bool _isPublicInternetAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 16) {
    // Only global unicast, excluding transition mechanisms and documentation.
    if (bytes[0] & 0xe0 != 0x20) return false;
    final prefix = ByteData.sublistView(bytes).getUint32(0);
    return prefix & 0xffff0000 != 0x20020000 && // 6to4
        prefix & 0xfffffe00 != 0x20010000 && // includes Teredo
        prefix != 0x20010db8 &&
        prefix & 0xfffff000 != 0x3fff0000;
  }
  if (bytes.length != 4) return false;
  final a = bytes[0], b = bytes[1], c = bytes[2];
  if (a == 0 || a == 10 || a == 127 || a >= 224) return false;
  if (a == 100 && b >= 64 && b <= 127) return false; // CGNAT
  if (a == 169 && b == 254) return false;
  if (a == 172 && b >= 16 && b <= 31) return false;
  if (a == 192 &&
      (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))) {
    return false;
  }
  if (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) return false;
  if (a == 203 && b == 0 && c == 113) return false;
  return true;
}

Future<InternetAddress> _publicAddress(Uri url, DnsResolver resolve) async {
  final literal = InternetAddress.tryParse(url.host);
  if (literal != null) return literal; // Already checked by parsePublicWebUrl.
  final addresses = await resolve(url.host);
  if (addresses.isEmpty || !addresses.every(_isPublicInternetAddress)) {
    throw const LinkPreviewFailure('no safe address');
  }
  return addresses.first;
}

/// Extracts title, summary and cover reference from a page's HTML.
({String? title, String? summary, String? imageRef}) _parseDocument(
    String html) {
  final document = html_parser.parse(html);
  final meta = <String, String>{};
  for (final element in document.querySelectorAll('meta')) {
    final content = _clean(element.attributes['content']);
    if (content == null) continue;
    for (final key in [
      element.attributes['property'],
      element.attributes['name'],
      element.attributes['itemprop'],
    ]) {
      final name = key?.trim().toLowerCase();
      if (name != null && name.isNotEmpty) {
        meta.putIfAbsent(name, () => content);
      }
    }
  }
  final title = _clip(
    meta['og:title'] ??
        meta['twitter:title'] ??
        _clean(document.querySelector('title')?.text),
    200,
  );
  final summary = _clip(
    meta['og:description'] ??
        meta['description'] ??
        meta['twitter:description'],
    400,
  );
  final imageRef = meta['og:image'] ??
      meta['og:image:url'] ??
      meta['og:image:secure_url'] ??
      meta['twitter:image'] ??
      meta['twitter:image:src'];
  return (title: title, summary: summary, imageRef: imageRef);
}

String? _clean(String? value) {
  if (value == null) return null;
  final collapsed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return collapsed.isEmpty ? null : collapsed;
}

String? _clip(String? value, int max) {
  final cleaned = _clean(value);
  if (cleaned == null) return null;
  final runes = cleaned.runes;
  if (runes.length <= max) return cleaned;
  return '${String.fromCharCodes(runes.take(max))}…';
}

/// Fetches a page preview on explicit user request.
///
/// Only public http(s) hosts are requested. Every redirect hop, DNS result and
/// cover URL is validated before connecting.
class LinkPreviewFetcher {
  LinkPreviewFetcher({
    LinkPreviewTransport? transport,
    DnsResolver? resolve,
    this.timeout = const Duration(seconds: 8),
    this.maxHtmlBytes = 256 * 1024,
    this.maxImageBytes = 2 * 1024 * 1024,
    this.maxRedirects = 5,
  })  : _transport = transport ?? const IoLinkPreviewTransport(),
        _resolve = resolve ?? InternetAddress.lookup;

  final LinkPreviewTransport _transport;
  final DnsResolver _resolve;
  final Duration timeout;
  final int maxHtmlBytes;
  final int maxImageBytes;
  final int maxRedirects;

  Future<LinkPreviewCard> fetch(String rawUrl) async {
    final clock = Stopwatch()..start();
    final start = _parsePublicWebUrl(rawUrl);
    final page = await _get(start, clock);
    final document =
        _parseDocument(utf8.decode(page.response.body, allowMalformed: true));
    Uint8List? imageBytes;
    if (document.imageRef case final imageRef?) {
      try {
        final imageUri =
            _parsePublicWebUrl(page.finalUrl.resolve(imageRef).toString());
        final image = await _get(imageUri, clock, image: true);
        imageBytes = image.response.body;
      } catch (_) {
        imageBytes = null;
      }
    }
    final title = document.title;
    final summary = document.summary;
    if (title == null && summary == null && imageBytes == null) {
      throw const LinkPreviewFailure('no preview metadata');
    }
    return LinkPreviewCard(
      url: page.finalUrl.toString(),
      title: title,
      summary: summary,
      imageBytes: imageBytes,
    );
  }

  Future<({Uri finalUrl, LinkPreviewResponse response})> _get(
      Uri start, Stopwatch clock,
      {bool image = false}) async {
    final maxBytes = image ? maxImageBytes : maxHtmlBytes;
    Duration remaining() {
      final left = timeout - clock.elapsed;
      if (left <= Duration.zero) throw const LinkPreviewFailure('timeout');
      return left;
    }

    var current = start;
    for (var hop = 0;; hop++) {
      final LinkPreviewResponse response;
      try {
        final dnsTimeout = remaining();
        final address =
            await _publicAddress(current, _resolve).timeout(dnsTimeout);
        final limit = remaining();
        response = await _transport
            .get(
              current,
              address: address,
              maxBytes: maxBytes,
              acceptHeader:
                  image ? 'image/*' : 'text/html,application/xhtml+xml',
              timeout: limit,
            )
            .timeout(limit);
      } on LinkPreviewFailure {
        rethrow;
      } catch (_) {
        throw const LinkPreviewFailure('request failed');
      }
      if (_redirectStatuses.contains(response.statusCode)) {
        final location = response.location?.trim();
        if (location == null || location.isEmpty) {
          throw const LinkPreviewFailure('invalid redirect');
        }
        if (hop == maxRedirects) {
          throw const LinkPreviewFailure('too many redirects');
        }
        final Uri next;
        try {
          next = current.resolve(location);
        } catch (_) {
          throw const LinkPreviewFailure('invalid redirect');
        }
        current = _parsePublicWebUrl(next.toString());
        continue;
      }
      final mime = response.contentType?.split(';').first.trim().toLowerCase();
      final accepted = image
          ? const {
              'image/png',
              'image/jpeg',
              'image/webp',
              'image/gif',
              'image/avif'
            }.contains(mime)
          : mime == 'text/html' || mime == 'application/xhtml+xml';
      if (response.statusCode != HttpStatus.ok ||
          response.body.isEmpty ||
          response.body.length > maxBytes ||
          !accepted) {
        throw const LinkPreviewFailure('unexpected response');
      }
      return (finalUrl: current, response: response);
    }
  }
}
