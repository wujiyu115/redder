import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../../core/database/app_database.dart';
import '../repositories/tag_repository.dart';
import '../repositories/article_repository.dart';

/// Service for exporting tagged articles as JSON Feed format.
///
/// JSON Feed is a syndication format similar to RSS/Atom but using JSON.
/// Specification: https://www.jsonfeed.org/version/1.1/
///
/// This allows users to share their curated tag collections as
/// subscribable feeds.
///
/// Every export is scoped to exactly one account (including local-only rows
/// when [accountId] is null). Tags and articles owned by another account are
/// rejected or skipped so a share never leaks another account's library.
class JsonFeedExportService {
  final TagRepository _tagRepository;
  final ArticleRepository _articleRepository;

  JsonFeedExportService({
    required TagRepository tagRepository,
    required ArticleRepository articleRepository,
  })  : _tagRepository = tagRepository,
        _articleRepository = articleRepository;

  static const _blockedHtmlTags = 'script,style,iframe,object,embed,form,'
      'input,button,textarea,select,meta,link,base,svg,math,template,noscript';

  static const _urlAttributes = {
    'href',
    'src',
    'xlink:href',
    'action',
    'poster',
    'background',
    'srcset',
  };

  /// Exports a tag's articles as a JSON Feed string.
  ///
  /// [tagId] - The tag to export.
  /// [accountId] - Active account scope; `null` means local-only rows.
  /// [feedTitle] - Optional custom title for the feed.
  /// [feedDescription] - Optional description.
  /// [homePageUrl] - Optional home page URL (HTTP/HTTPS only).
  /// [limit] - Maximum number of items to include (default: 100).
  ///
  /// Returns a JSON string conforming to JSON Feed 1.1 specification.
  Future<String> exportTagAsJsonFeed({
    required int tagId,
    required int? accountId,
    String? feedTitle,
    String? feedDescription,
    String? homePageUrl,
    int limit = 100,
  }) async {
    final tag = await _tagRepository.getTagById(tagId);
    if (tag == null) {
      throw ArgumentError('Tag with id $tagId not found');
    }
    // Built-in tags are app-global; custom tags belong to one account.
    if (!tag.isBuiltIn && tag.accountId != accountId) {
      throw ArgumentError(
        'Tag with id $tagId does not belong to account $accountId',
      );
    }

    final itemIds = await _tagRepository.getItemIdsByTag(
      tagId,
      accountId: accountId,
    );

    final articles = <FeedItem>[];
    for (final itemId in itemIds) {
      final article = await _articleRepository.getArticleById(
        itemId,
        accountId: accountId,
      );
      // Belt-and-braces scope check: TagRepository treats a null account as
      // unscoped, and local-only rows must not include other accounts either.
      if (article == null || article.accountId != accountId) continue;
      if (_safeHttpUrl(article.url) == null) continue;
      articles.add(article);
    }

    // Sort by published date (newest first) before applying the limit.
    articles.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    final selected = limit <= 0 ? <FeedItem>[] : articles.take(limit).toList();

    final feed = {
      'version': 'https://jsonfeed.org/version/1.1',
      'title': feedTitle ?? '${tag.name} - Reeder',
      if (feedDescription != null) 'description': feedDescription,
      if (homePageUrl != null && _safeHttpUrl(homePageUrl) != null)
        'home_page_url': homePageUrl.trim(),
      'items':
          selected.map((article) => _articleToJsonFeedItem(article)).toList(),
    };

    return const JsonEncoder.withIndent('  ').convert(feed);
  }

  /// Exports all tags as a map of tag name → JSON Feed string.
  Future<Map<String, String>> exportAllTagsAsJsonFeeds({
    required int? accountId,
    int limitPerTag = 50,
  }) async {
    final tags = await _tagRepository.getAllTags();
    final result = <String, String>{};

    for (final tag in tags) {
      if (!tag.isBuiltIn && tag.accountId != accountId) continue;
      final itemCount = await _tagRepository.getTagItemCount(
        tag.id,
        accountId: accountId,
      );
      if (itemCount > 0) {
        result[tag.name] = await exportTagAsJsonFeed(
          tagId: tag.id,
          accountId: accountId,
          limit: limitPerTag,
        );
      }
    }

    return result;
  }

  /// Converts a [FeedItem] to a JSON Feed item map.
  Map<String, dynamic> _articleToJsonFeedItem(FeedItem article) {
    final url = _safeHttpUrl(article.url)!;
    final item = <String, dynamic>{
      'id': url,
      'title': article.title,
      'url': url,
    };

    if (article.content != null && article.content!.isNotEmpty) {
      item['content_html'] = _sanitizeHtml(article.content!);
    }

    if (article.summary != null && article.summary!.isNotEmpty) {
      item['summary'] = article.summary;
    }

    final imageUrl = _safeHttpUrl(article.imageUrl);
    if (imageUrl != null) {
      item['image'] = imageUrl;
    }

    if (article.author != null) {
      item['authors'] = [
        {'name': article.author},
      ];
    }

    item['date_published'] = article.publishedAt.toUtc().toIso8601String();

    // Add attachments for audio/video content
    final attachments = <Map<String, dynamic>>[];

    final audioUrl = _safeHttpUrl(article.audioUrl);
    if (audioUrl != null) {
      attachments.add({
        'url': audioUrl,
        'mime_type': 'audio/mpeg',
        if (article.audioDuration != null)
          'duration_in_seconds': article.audioDuration,
      });
    }

    final videoUrl = _safeHttpUrl(article.videoUrl);
    if (videoUrl != null) {
      attachments.add({
        'url': videoUrl,
        'mime_type': 'video/mp4',
      });
    }

    if (attachments.isNotEmpty) {
      item['attachments'] = attachments;
    }

    return item;
  }

  String? _safeHttpUrl(String? value) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return raw;
  }

  /// Removes active content from article HTML before sharing it publicly.
  String _sanitizeHtml(String html) {
    final fragment = html_parser.parseFragment(html);
    for (final element in fragment.querySelectorAll(_blockedHtmlTags)) {
      element.remove();
    }
    for (final element in fragment.querySelectorAll('*')) {
      final attributes = [...element.attributes.entries];
      for (final attribute in attributes) {
        final name = attribute.key.toString().toLowerCase();
        final value = attribute.value.trim().toLowerCase();
        // Browsers ignore ASCII controls inside URL schemes (java\tscript:).
        final scheme = value.replaceAll(RegExp(r'[\u0000-\u0020\u007f]'), '');
        final dangerousScheme = scheme.contains('javascript:') ||
            scheme.contains('vbscript:') ||
            scheme.contains('data:');
        if (name.startsWith('on') ||
            name == 'srcdoc' ||
            name == 'formaction' ||
            (_urlAttributes.contains(name) && dangerousScheme) ||
            (name == 'style' &&
                (value.contains('javascript:') ||
                    value.contains('expression(')))) {
          element.attributes.remove(attribute.key);
        }
      }
    }
    return fragment.outerHtml;
  }
}
