import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/models/filter_helpers.dart';
import 'package:reeder/data/models/filter_matcher.dart';

Filter _filter({
  List<String> include = const [],
  List<String> exclude = const [],
  FilterMatchMode mode = FilterMatchMode.any,
  bool matchWholeWord = false,
}) {
  final now = DateTime(2026);
  return Filter(
    id: 1,
    name: 'f',
    includeKeywords: encodeFilterIncludeKeywords(include, mode),
    excludeKeywords: jsonEncode(exclude),
    mediaTypes: '[]',
    feedTypes: '[]',
    matchWholeWord: matchWholeWord,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
  );
}

FeedItem _item({String title = 'Title', String? summary, String? content}) {
  final now = DateTime(2026);
  return FeedItem(
    id: 1,
    feedId: 1,
    title: title,
    url: 'https://example.test/1',
    summary: summary,
    content: content,
    publishedAt: now,
    fetchedAt: now,
    contentType: ContentType.article,
    isRead: false,
    isStarred: false,
    createdAt: now,
  );
}

void main() {
  group('legacy includeKeywords compatibility', () {
    test('plain JSON list keeps match-any semantics and vetoes excludes', () {
      final filter = Filter(
        id: 1,
        name: 'legacy',
        includeKeywords: '["flutter","rust"]',
        excludeKeywords: '["spam"]',
        mediaTypes: '[]',
        feedTypes: '[]',
        matchWholeWord: false,
        sortOrder: 0,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

      expect(filter.matchMode, FilterMatchMode.any);
      expect(filter.includeKeywordsList, ['flutter', 'rust']);
      expect(
          filter.matches(_item(title: 'Flutter news'), FeedType.blog), isTrue);
      expect(filter.matches(_item(title: 'Rust news'), FeedType.blog), isTrue);
      expect(filter.matches(_item(title: 'Dart news'), FeedType.blog), isFalse);
      expect(
        filter.matches(_item(title: 'Flutter spam'), FeedType.blog),
        isFalse,
      );
    });

    test('default mode encodes the same plain list as before', () {
      expect(
        encodeFilterIncludeKeywords(['a', 'b'], FilterMatchMode.any),
        jsonEncode(['a', 'b']),
      );
    });

    test('malformed or incomplete envelopes fall back to any', () {
      Filter raw(String include) => Filter(
            id: 1,
            name: 'f',
            includeKeywords: include,
            excludeKeywords: '[]',
            mediaTypes: '[]',
            feedTypes: '[]',
            matchWholeWord: false,
            sortOrder: 0,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          );

      expect(raw('not json').includeKeywordsList, isEmpty);
      expect(raw('not json').matchMode, FilterMatchMode.any);
      expect(raw('{"mode":"all"}').includeKeywordsList, isEmpty);
      expect(raw('{"mode":"all"}').matchMode, FilterMatchMode.all);
      expect(raw('{"mode":"unknown","keywords":["a"]}').matchMode,
          FilterMatchMode.any);
      expect(raw('{"mode":"all","keywords":["a","b"]}').includeKeywordsList,
          ['a', 'b']);
    });
  });

  group('match-all mode', () {
    test('requires every include keyword across title, summary and content',
        () {
      final filter = _filter(
        include: ['flutter', 'dart'],
        mode: FilterMatchMode.all,
      );

      expect(filter.matchMode, FilterMatchMode.all);
      expect(
        filter.matches(
          _item(title: 'Flutter and Dart release'),
          FeedType.blog,
        ),
        isTrue,
      );
      expect(
        filter.matches(_item(title: 'Flutter only'), FeedType.blog),
        isFalse,
      );
      expect(
        filter.matches(
          _item(
            title: 'Flutter tips',
            summary: 'Dart patterns',
          ),
          FeedType.blog,
        ),
        isTrue,
      );
      expect(
        filter.matches(
          _item(title: 'Flutter tips', content: '<p>Dart patterns</p>'),
          FeedType.blog,
        ),
        isTrue,
      );
    });

    test('exclude keywords still veto wherever they appear', () {
      final filter = _filter(
        include: ['flutter', 'dart'],
        exclude: ['spam'],
        mode: FilterMatchMode.all,
      );

      expect(
        filter.matches(
          _item(title: 'Flutter Dart', content: '<p>spam</p>'),
          FeedType.blog,
        ),
        isFalse,
      );
      expect(
        filter.matches(
          _item(title: 'Flutter Dart', content: '<p>clean</p>'),
          FeedType.blog,
        ),
        isTrue,
      );
    });

    test('whole word applies to every required keyword', () {
      final filter = _filter(
        include: ['cat', 'dog'],
        mode: FilterMatchMode.all,
        matchWholeWord: true,
      );

      expect(
          filter.matches(_item(title: 'cat and dog'), FeedType.blog), isTrue);
      expect(
        filter.matches(_item(title: 'category and dog'), FeedType.blog),
        isFalse,
      );
    });

    test('missing body cannot satisfy the remaining keywords', () {
      final filter = _filter(
        include: ['flutter', 'hello world'],
        mode: FilterMatchMode.all,
      );

      expect(
        filter.matches(_item(title: 'Flutter hello'), FeedType.blog),
        isFalse,
      );
      expect(
        filter.matches(
          _item(title: 'Flutter', content: '<p>hello world</p>'),
          FeedType.blog,
        ),
        isTrue,
      );
    });

    test('exclude-only rules ignore the mode', () {
      final filter = _filter(
        exclude: ['spam'],
        mode: FilterMatchMode.all,
      );

      expect(filter.matches(_item(title: 'clean'), FeedType.blog), isTrue);
      expect(filter.matches(_item(title: 'spam'), FeedType.blog), isFalse);
    });

    test('needsContent covers both modes', () {
      final matcher = FilterMatcher(_filter(
        include: ['a', 'b'],
        mode: FilterMatchMode.all,
      ));
      expect(matcher.needsContent, isTrue);
    });
  });
}
