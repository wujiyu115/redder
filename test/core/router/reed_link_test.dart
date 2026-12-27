import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/router/reed_link.dart';

void main() {
  test('reed links prefill HTTPS and preserve feed paths and queries', () {
    expect(reedFeedUrl('reed://feed-url.com'), 'https://feed-url.com');
    expect(
      reedFeedUrl('reed://News.Example.com:8443/a%20b/feed?lang=en&n=2#item'),
      'https://news.example.com:8443/a%20b/feed?lang=en&n=2',
    );
  });

  test('launch, share, widget and OAuth URLs never become feed searches', () {
    for (final value in [
      'reed://',
      'reeder://incoming-share',
      'reeder://widget/openUnread',
      'reeder://oauth/feedly?code=secret',
      'reeder://oauth/inoreader?code=secret',
      'https://feed-url.com',
      'feed-url.com',
      null,
      42,
    ]) {
      expect(reedFeedUrl(value), isNull, reason: '$value');
    }
  });

  test('only valid domain authorities are accepted without credentials', () {
    for (final target in [
      'https://example.com',
      'file:///etc/hosts',
      'javascript:alert(1)',
      '/example.com',
      'example.com\\@evil.com',
      'user:pass@a.com',
      '@example.com',
      'foo%40example.com',
      'example.com%2f@other.com',
      'localhost',
      'sub.localhost',
      'localhost.',
      'router.local',
      'metadata.google.internal',
      'printer.home.arpa',
      'router.lan',
      '127.0.0.1',
      '0.0.0.0',
      '10.0.0.1',
      '192.168.0.1',
      '169.254.169.254',
      '127.1',
      '2130706433',
      '0x7f.0x00.0x00.0x01',
      '0177.0.0.1',
      '[::1]',
      '[::ffff:127.0.0.1]',
      '8.8.8.8',
      'example.com:0',
      'example.com:65536',
      'example.com:bad',
      'example.com:',
      'ex ample.com',
      'example.com/\nfeed',
      'example.com/%xx',
      'example.com/%0d%0a',
      'example.com/feed?x=%00',
      'bad..example.com',
      '-bad.example.com',
      'bad-.example.com',
      'example.com/${'a' * 8192}',
    ]) {
      expect(reedFeedUrl('reed://$target'), isNull, reason: target);
    }
  });
}
