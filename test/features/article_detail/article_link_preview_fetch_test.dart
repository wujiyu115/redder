import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview_fetch.dart';

void main() {
  final publicAddress = InternetAddress('93.184.216.34');

  Future<List<InternetAddress>> publicDns(String host) async => [publicAddress];

  LinkPreviewResponse htmlResponse(
    String body, {
    int status = 200,
    String? location,
    String? contentType = 'text/html',
  }) {
    return LinkPreviewResponse(
      statusCode: status,
      body: Uint8List.fromList(utf8.encode(body)),
      location: location,
      contentType: contentType,
    );
  }

  LinkPreviewResponse imageResponse(List<int> body) {
    return LinkPreviewResponse(
      statusCode: 200,
      body: Uint8List.fromList(body),
      contentType: 'image/png',
    );
  }

  LinkPreviewFetcher fetcherFor(
    _FakeTransport transport, {
    DnsResolver? resolve,
    Duration timeout = const Duration(seconds: 1),
    int maxHtmlBytes = 256 * 1024,
  }) {
    return LinkPreviewFetcher(
      transport: transport,
      resolve: resolve ?? publicDns,
      timeout: timeout,
      maxHtmlBytes: maxHtmlBytes,
    );
  }

  group('parsing', () {
    test('reads og metadata and resolves a relative cover', () async {
      final transport = _FakeTransport((url) async {
        if (url.path == '/cover.png') return imageResponse([1, 2, 3]);
        return htmlResponse('''<!doctype html><html><head>
          <title>ignored</title>
          <meta property="og:title" content="Page Title">
          <meta property="og:description" content="  A short
            summary. ">
          <meta property="og:image" content="/cover.png">
        </head><body></body></html>''');
      });

      final card =
          await fetcherFor(transport).fetch('https://example.com/article');

      expect(card.title, 'Page Title');
      expect(card.summary, 'A short summary.');
      expect(card.imageBytes, [1, 2, 3]);
      expect(card.url, 'https://example.com/article');
      expect(transport.requested, [
        Uri.parse('https://example.com/article'),
        Uri.parse('https://example.com/cover.png'),
      ]);
      // Cover requests ask for image content only and no credentials travel.
      expect(transport.acceptHeaders,
          ['text/html,application/xhtml+xml', 'image/*']);
      expect(transport.requested.every((uri) => uri.userInfo.isEmpty), isTrue);
    });

    test('falls back to title, description and twitter:image', () async {
      final transport = _FakeTransport((url) async {
        if (url.host == 'cdn.example.com') return imageResponse([9]);
        return htmlResponse('''<html><head>
          <title>  Plain &amp; Title  </title>
          <meta name="description" content="Plain description">
          <meta name="twitter:image" content="https://cdn.example.com/a.png">
        </head></html>''');
      });

      final card = await fetcherFor(transport).fetch('https://example.com/p');

      expect(card.title, 'Plain & Title');
      expect(card.summary, 'Plain description');
      expect(card.imageBytes, [9]);
    });

    test('drops a cover with an unsupported scheme', () async {
      final transport =
          _FakeTransport((url) async => htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:image" content="javascript:alert(1)">
        </head></html>'''));

      final card = await fetcherFor(transport).fetch('https://example.com/p');

      expect(card.title, 'Title');
      expect(card.imageBytes, isNull);
      expect(transport.requested, [Uri.parse('https://example.com/p')]);
    });

    test('clips very long metadata', () async {
      final long = 'a' * 500;
      final transport = _FakeTransport((url) async => htmlResponse(
          '<html><head><meta property="og:title" content="$long">'
          '<meta property="og:description" content="$long"></head></html>'));

      final card = await fetcherFor(transport).fetch('https://example.com/p');

      expect(card.title!.length, 201);
      expect(card.summary!.length, 401);
    });
  });

  group('security', () {
    test('rejects non-http schemes without any request', () async {
      for (final url in [
        'javascript:alert(1)',
        'file:///etc/passwd',
        'ftp://example.com/a',
        'data:text/html,<h1>x</h1>',
        '/relative/path',
        'https:///no-host',
      ]) {
        final transport = _FakeTransport((_) async => htmlResponse(''));
        await expectLater(
          fetcherFor(transport).fetch(url),
          throwsA(isA<LinkPreviewFailure>()),
          reason: url,
        );
        expect(transport.requested, isEmpty, reason: url);
      }
    });

    test('rejects local and private IP literals without any request', () async {
      for (final host in [
        '127.0.0.1',
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.1',
        '169.254.169.254',
        '100.64.1.1',
        '0.0.0.0',
        '192.0.2.1',
        '198.51.100.1',
        '203.0.113.1',
        '[64:ff9b::a00:1]',
        '[2002:7f00:1::]',
        '[2001:db8::1]',
        '[::1]',
        '[fe80::1]',
        '[fc00::1]',
        '[::ffff:127.0.0.1]',
      ]) {
        final transport = _FakeTransport((_) async => htmlResponse(''));
        await expectLater(
          fetcherFor(transport).fetch('http://$host/private'),
          throwsA(isA<LinkPreviewFailure>()),
          reason: host,
        );
        expect(transport.requested, isEmpty, reason: host);
      }
    });

    test('rejects localhost style host names without any request', () async {
      for (final host in [
        'localhost',
        'app.localhost',
        'printer.local',
        'service.internal',
        'router.home.arpa',
      ]) {
        final transport = _FakeTransport((_) async => htmlResponse(''));
        await expectLater(
          fetcherFor(transport).fetch('https://$host/'),
          throwsA(isA<LinkPreviewFailure>()),
          reason: host,
        );
        expect(transport.requested, isEmpty, reason: host);
      }
    });

    test('rejects hosts resolving to private addresses before connecting',
        () async {
      final transport = _FakeTransport((_) async => htmlResponse(''));
      await expectLater(
        fetcherFor(
          transport,
          resolve: (_) async => [InternetAddress('127.0.0.1')],
        ).fetch('https://rebind.example.com/'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      expect(transport.requested, isEmpty);
    });

    test('rejects a host when any DNS record is private', () async {
      final transport = _FakeTransport((_) async => htmlResponse(''));
      await expectLater(
        fetcherFor(
          transport,
          resolve: (_) async => [publicAddress, InternetAddress('10.1.2.3')],
        ).fetch('https://mixed.example.com/'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      expect(transport.requested, isEmpty);
    });

    test('fails when DNS lookup throws or is empty', () async {
      final throwing = _FakeTransport((_) async => htmlResponse(''));
      await expectLater(
        fetcherFor(throwing,
                resolve: (_) async => throw const SocketException('down'))
            .fetch('https://example.com/'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      final empty = _FakeTransport((_) async => htmlResponse(''));
      await expectLater(
        fetcherFor(empty, resolve: (_) async => [])
            .fetch('https://example.com/'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      expect(throwing.requested, isEmpty);
      expect(empty.requested, isEmpty);
    });

    test('rejects URLs with embedded credentials before requesting', () async {
      final transport = _FakeTransport((_) async => htmlResponse(''));
      await expectLater(
        fetcherFor(transport).fetch('https://user:secret@example.com/page'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      expect(transport.requested, isEmpty);
    });

    test('follows public redirects and validates every hop', () async {
      final transport = _FakeTransport((url) async {
        if (url.path == '/start') {
          return htmlResponse('', status: 301, location: '/final');
        }
        return htmlResponse(
            '<html><head><meta property="og:title" content="Final"></head></html>');
      });

      final card =
          await fetcherFor(transport).fetch('https://example.com/start');

      expect(card.title, 'Final');
      expect(card.url, 'https://example.com/final');
      expect(transport.requested, [
        Uri.parse('https://example.com/start'),
        Uri.parse('https://example.com/final'),
      ]);
    });

    test('rejects redirects to private hosts and non-http schemes', () async {
      for (final location in [
        'http://127.0.0.1/admin',
        'http://169.254.169.254/latest/meta-data/',
        '//localhost/secret',
        'file:///etc/passwd',
        'https://user:password@public.example/',
        'javascript:alert(1)',
      ]) {
        final transport = _FakeTransport(
            (_) async => htmlResponse('', status: 302, location: location));
        await expectLater(
          fetcherFor(transport).fetch('https://example.com/start'),
          throwsA(isA<LinkPreviewFailure>()),
          reason: location,
        );
        expect(
          transport.requested,
          [Uri.parse('https://example.com/start')],
          reason: location,
        );
      }
    });

    test('pins each hop to a checked address and stops on DNS changes',
        () async {
      final transport = _FakeTransport(
          (_) => htmlResponse('', status: 302, location: '/next'));
      var lookups = 0;
      final fetcher = fetcherFor(transport,
          resolve: (host) async =>
              [++lookups == 1 ? publicAddress : InternetAddress('10.0.0.1')]);
      await expectLater(fetcher.fetch('https://example.com/start'),
          throwsA(isA<LinkPreviewFailure>()));
      expect(lookups, 2);
      expect(transport.addresses, [publicAddress]);
    });

    test('times out while resolving without connecting', () async {
      final transport = _FakeTransport((_) => htmlResponse(''));
      final dns = Completer<List<InternetAddress>>();
      await expectLater(
          fetcherFor(transport,
                  resolve: (_) => dns.future,
                  timeout: const Duration(milliseconds: 20))
              .fetch('https://example.com/'),
          throwsA(isA<LinkPreviewFailure>()));
      dns.complete([publicAddress]);
      await Future<void>.delayed(Duration.zero);
      expect(transport.requested, isEmpty);
    });

    test('rejects a redirect chain that loops past the limit', () async {
      final transport = _FakeTransport(
          (_) async => htmlResponse('', status: 307, location: '/loop'));
      await expectLater(
        fetcherFor(transport).fetch('https://example.com/loop'),
        throwsA(isA<LinkPreviewFailure>()),
      );
      expect(transport.requested.length, 6);
    });

    test('skips a cover hosted on a private address', () async {
      final transport =
          _FakeTransport((url) async => htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:image" content="http://192.168.1.10/cover.png">
        </head></html>'''));

      final card = await fetcherFor(transport).fetch('https://example.com/p');

      expect(card.title, 'Title');
      expect(card.imageBytes, isNull);
      expect(transport.requested, [Uri.parse('https://example.com/p')]);
    });

    test('skips a cover whose DNS is private or redirects to private',
        () async {
      final privateDns =
          _FakeTransport((url) async => htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:image" content="https://cdn.example.com/a.png">
        </head></html>'''));
      final privateCard = await fetcherFor(
        privateDns,
        resolve: (host) async => host == 'cdn.example.com'
            ? [InternetAddress('10.0.0.8')]
            : [publicAddress],
      ).fetch('https://example.com/p');
      expect(privateCard.title, 'Title');
      expect(privateCard.imageBytes, isNull);
      expect(privateDns.requested, [Uri.parse('https://example.com/p')]);

      final redirecting = _FakeTransport((url) async {
        if (url.host == 'cdn.example.com') {
          return htmlResponse('',
              status: 302, location: 'http://127.0.0.1/a.png');
        }
        return htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:image" content="https://cdn.example.com/a.png">
        </head></html>''');
      });
      final redirectCard =
          await fetcherFor(redirecting).fetch('https://example.com/p');
      expect(redirectCard.title, 'Title');
      expect(redirectCard.imageBytes, isNull);
      expect(redirecting.requested, [
        Uri.parse('https://example.com/p'),
        Uri.parse('https://cdn.example.com/a.png'),
      ]);
    });

    test('skips a cover response that is not an image', () async {
      final transport = _FakeTransport((url) async {
        if (url.path == '/a.png') return htmlResponse('<html></html>');
        return htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:image" content="/a.png">
        </head></html>''');
      });

      final card = await fetcherFor(transport).fetch('https://example.com/p');

      expect(card.title, 'Title');
      expect(card.imageBytes, isNull);
    });
  });

  group('failure degradation', () {
    test('fails on non-200 page responses', () async {
      final transport = _FakeTransport((_) async => htmlResponse(
          '<html><head><title>x</title></head></html>',
          status: 404));
      await expectLater(
        fetcherFor(transport).fetch('https://example.com/missing'),
        throwsA(isA<LinkPreviewFailure>()),
      );
    });

    test('fails when the page is not html', () async {
      final transport = _FakeTransport(
          (_) async => htmlResponse('binary', contentType: 'application/pdf'));
      await expectLater(
        fetcherFor(transport).fetch('https://example.com/file.pdf'),
        throwsA(isA<LinkPreviewFailure>()),
      );
    });

    test('fails when the page carries no metadata', () async {
      final transport = _FakeTransport(
          (_) async => htmlResponse('<html><body><p>empty</p></body></html>'));
      await expectLater(
        fetcherFor(transport).fetch('https://example.com/p'),
        throwsA(isA<LinkPreviewFailure>()),
      );
    });

    test('fails when the page exceeds the size cap', () async {
      final transport = _FakeTransport((_) async => htmlResponse(
          '<html><head><title>${'a' * 500}</title></head></html>'));
      await expectLater(
        fetcherFor(transport, maxHtmlBytes: 64)
            .fetch('https://example.com/big'),
        throwsA(isA<LinkPreviewFailure>()),
      );
    });

    test('fails on timeout and wraps transport errors', () async {
      final hanging =
          _FakeTransport((_) => Completer<LinkPreviewResponse>().future);
      await expectLater(
        fetcherFor(hanging, timeout: const Duration(milliseconds: 20))
            .fetch('https://example.com/slow'),
        throwsA(isA<LinkPreviewFailure>()),
      );

      final broken = _FakeTransport(
          (_) async => throw const SocketException('connection refused'));
      await expectLater(
        fetcherFor(broken).fetch('https://example.com/down'),
        throwsA(isA<LinkPreviewFailure>()),
      );
    });

    test('disables proxies and force closes the client on timeout', () async {
      final client = _HangingClient();
      final url = Uri.parse('https://example.com/page');
      await HttpOverrides.runZoned(() async {
        await expectLater(
            LinkPreviewFetcher(
                    resolve: publicDns,
                    timeout: const Duration(milliseconds: 50))
                .fetch(url.toString()),
            throwsA(isA<LinkPreviewFailure>()));
      }, createHttpClient: (_) => client);
      expect(client.findProxy!(url), 'DIRECT');
      expect(client.connectionFactory, isNotNull);
      expect(client.forceClosed, isTrue);
    });

    test('overlarge cover is dropped without losing the title', () async {
      final transport = _FakeTransport((url) => url.path == '/cover'
          ? imageResponse([1, 2, 3])
          : htmlResponse(
              '<title>Title</title><meta property="og:image" content="/cover">'));
      final card = await LinkPreviewFetcher(
              transport: transport, resolve: publicDns, maxImageBytes: 2)
          .fetch('https://example.com/article');
      expect(card.title, 'Title');
      expect(card.imageBytes, isNull);
    });

    test('keeps title and summary when the cover fails', () async {
      final transport = _FakeTransport((url) {
        if (url.path == '/cover.png') {
          return Completer<LinkPreviewResponse>().future;
        }
        return Future.value(htmlResponse('''<html><head>
          <meta property="og:title" content="Title">
          <meta property="og:description" content="Summary">
          <meta property="og:image" content="/cover.png">
        </head></html>'''));
      });

      final card = await fetcherFor(
        transport,
        timeout: const Duration(milliseconds: 20),
      ).fetch('https://example.com/p');

      expect(card.title, 'Title');
      expect(card.summary, 'Summary');
      expect(card.imageBytes, isNull);
    });
  });

  group('pinned socket transport', () {
    Future<ServerSocket> serve(String response) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((socket) {
        final request = StringBuffer();
        var sent = false;
        socket.listen(
          (data) {
            request.write(latin1.decode(data));
            if (!sent && request.toString().contains('\r\n\r\n')) {
              sent = true;
              socket.add(utf8.encode(response));
              socket.close();
            }
          },
          onError: (_) {},
        );
      });
      return server;
    }

    Future<LinkPreviewResponse> get(ServerSocket server,
        {int maxBytes = 1024}) {
      return const IoLinkPreviewTransport().get(
        Uri.parse('http://example.test:${server.port}/page'),
        address: InternetAddress.loopbackIPv4,
        maxBytes: maxBytes,
        acceptHeader: 'text/html',
        timeout: const Duration(seconds: 2),
      );
    }

    test('reads a real HTTP response', () async {
      final server =
          await serve('HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n'
              'Content-Length: 2\r\nConnection: close\r\n\r\nhi');
      final response = await get(server);
      expect(response.statusCode, 200);
      expect(response.contentType, 'text/html');
      expect(utf8.decode(response.body), 'hi');
    });

    test('reads a chunked response and returns redirect headers', () async {
      final chunked = await serve(
          'HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n'
          'Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n2\r\nhi\r\n0\r\n\r\n');
      expect(utf8.decode((await get(chunked)).body), 'hi');

      final redirect = await serve('HTTP/1.1 302 Found\r\nLocation: /next\r\n'
          'Content-Length: 0\r\nConnection: close\r\n\r\n');
      final response = await get(redirect);
      expect(response.statusCode, 302);
      expect(response.location, '/next');
    });

    test('rejects a real body over the size cap', () async {
      final server =
          await serve('HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n'
              'Content-Length: 100\r\nConnection: close\r\n\r\n${'a' * 100}');
      await expectLater(
          get(server, maxBytes: 10), throwsA(isA<LinkPreviewFailure>()));
    });
  });

  group('socket release on timeout', () {
    Future<({ServerSocket server, Completer<void> released})>
        stalledServer() async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final released = Completer<void>();
      server.listen((socket) {
        // Read and ignore the request or ClientHello: never send a response.
        socket.listen(
          (_) {},
          onDone: () {
            if (!released.isCompleted) released.complete();
          },
          onError: (_) {},
        );
      });
      return (server: server, released: released);
    }

    Future<void> expectReleasedAfterTimeout(
      Uri url,
      ServerSocket server,
      Completer<void> released,
    ) async {
      const transport = IoLinkPreviewTransport();
      await expectLater(
        transport.get(
          url,
          address: InternetAddress.loopbackIPv4,
          maxBytes: 1024,
          acceptHeader: 'text/html',
          timeout: const Duration(milliseconds: 500),
        ),
        throwsA(isA<Object>()),
      );
      await released.future.timeout(const Duration(seconds: 2));
      await server.close();
    }

    test('destroys a connected socket when the TLS handshake stalls', () async {
      final stalls = await stalledServer();
      await expectReleasedAfterTimeout(
        Uri.parse('https://example.test:${stalls.server.port}/page'),
        stalls.server,
        stalls.released,
      );
    });

    test('destroys a connected socket when the HTTP response stalls', () async {
      final stalls = await stalledServer();
      await expectReleasedAfterTimeout(
        Uri.parse('http://example.test:${stalls.server.port}/page'),
        stalls.server,
        stalls.released,
      );
    });
  });
}

class _FakeTransport implements LinkPreviewTransport {
  _FakeTransport(this.handle);

  final FutureOr<LinkPreviewResponse> Function(Uri url) handle;
  final List<Uri> requested = [];
  final List<String> acceptHeaders = [];
  final List<InternetAddress> addresses = [];

  @override
  Future<LinkPreviewResponse> get(
    Uri url, {
    required InternetAddress address,
    required int maxBytes,
    required String acceptHeader,
    required Duration timeout,
  }) async {
    addresses.add(address);
    requested.add(url);
    acceptHeaders.add(acceptHeader);
    return handle(url);
  }
}

class _HangingClient extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;
  @override
  String Function(Uri)? findProxy;
  @override
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)?
      connectionFactory;
  bool forceClosed = false;

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      Completer<HttpClientRequest>().future;

  @override
  void close({bool force = false}) => forceClosed = force;
}
