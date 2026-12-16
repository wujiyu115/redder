import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/utils/html_parser.dart';

void main() {
  group('stripTags', () {
    test('removes tags, keeps text', () {
      expect(HtmlParser.stripTags('<p>Hello <b>world</b></p>'), 'Hello world');
    });

    test('empty html -> empty', () {
      expect(HtmlParser.stripTags(''), '');
    });
  });

  group('extractSummary', () {
    test('short text returned as-is', () {
      expect(HtmlParser.extractSummary('<p>Short</p>'), 'Short');
    });

    test('long text truncated with ellipsis at word boundary', () {
      final text = List.filled(100, 'word').join(' ');
      final summary = HtmlParser.extractSummary('<p>$text</p>', maxLength: 20);
      expect(summary.endsWith('…'), isTrue);
      expect(summary.length, lessThanOrEqualTo(21));
      expect(summary.contains('word'), isTrue);
    });
  });

  group('extractImageUrls', () {
    test('collects all img src', () {
      const html = '<img src="a.png"><p>x</p><img src="b.jpg">';
      expect(HtmlParser.extractImageUrls(html), ['a.png', 'b.jpg']);
    });

    test('ignores empty src', () {
      const html = '<img src=""><img src="ok.png">';
      expect(HtmlParser.extractImageUrls(html), ['ok.png']);
    });

    test('no images -> empty', () {
      expect(HtmlParser.extractImageUrls('<p>no images</p>'), isEmpty);
    });
  });

  group('extractFirstImageUrl', () {
    test('returns first', () {
      expect(
        HtmlParser.extractFirstImageUrl('<img src="1.png"><img src="2.png">'),
        '1.png',
      );
    });

    test('null when none', () {
      expect(HtmlParser.extractFirstImageUrl('<p>x</p>'), isNull);
    });
  });

  group('wordCount', () {
    test('plain text fast path agrees with HTML and decodes entities', () {
      const plain = '播客 Flutter 3.0 — reader’s guide';
      expect(HtmlParser.wordCount(plain), HtmlParser.wordCount('<p>$plain</p>'));
      expect(HtmlParser.wordCount('one&nbsp;two'), 2);
    });
    test('reading estimates count mixed scripts, not markup or hidden text',
        () {
      expect(HtmlParser.readingEstimate('<p>${'中' * 1000}</p>'), (1000, 5));
      expect(HtmlParser.readingEstimate('word ' * 3000), (3000, 15));
      expect(
          HtmlParser.readingEstimate(
              '<p>${'中English' * 500}</p><div>word</div>'),
          (1001, 6));
      expect(HtmlParser.wordCount('<p>one</p><p>two<br>three</p>'), 3);
      expect(
          HtmlParser.readingEstimate(
              '<script>${'text ' * 300}</script><img alt="photo">'),
          (0, null));
      expect(HtmlParser.readingEstimate('中' * 19), (19, null));
      expect(HtmlParser.readingEstimate('中' * 20), (20, 1));
      expect(HtmlParser.readingEstimate(null), (0, null));
    });

    test('counts words in text', () {
      expect(HtmlParser.wordCount('<p>one two three</p>'), 3);
    });

    test('empty -> 0', () {
      expect(HtmlParser.wordCount('<p></p>'), 0);
    });
  });

  group('extractLinks', () {
    test('collects anchors with href', () {
      const html = '<a href="https://x.com">X</a><a>no href</a>';
      final links = HtmlParser.extractLinks(html);
      expect(links.length, 1);
      expect(links.first.url, 'https://x.com');
      expect(links.first.text, 'X');
    });
  });

  group('hasContent', () {
    test('null / empty -> false', () {
      expect(HtmlParser.hasContent(null), isFalse);
      expect(HtmlParser.hasContent(''), isFalse);
    });

    test('tags only -> false', () {
      expect(HtmlParser.hasContent('<p></p><br>'), isFalse);
    });

    test('real text -> true', () {
      expect(HtmlParser.hasContent('<p>hi</p>'), isTrue);
    });
  });

  group('discoverFeeds', () {
    test('finds rss/atom alternate links', () {
      const html = '''
        <link rel="alternate" type="application/rss+xml" href="/rss" title="RSS">
        <link rel="alternate" type="application/atom+xml" href="/atom">
        <link rel="alternate" type="text/html" href="/page">
      ''';
      final feeds = HtmlParser.discoverFeeds(html);
      expect(feeds.length, 2);
      expect(feeds.first.url, '/rss');
      expect(feeds.first.title, 'RSS');
    });

    test('ignores non-feed types and empty href', () {
      const html = '<link rel="alternate" type="application/rss+xml" href="">';
      expect(HtmlParser.discoverFeeds(html), isEmpty);
    });
  });
}
