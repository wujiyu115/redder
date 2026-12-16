import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../../core/network/dio_client.dart';

/// Extracts the main content of a web page for Reader View.
class ReaderViewService {
  final DioClient _client;

  ReaderViewService({DioClient? client})
      : _client = client ?? DioClient.instance;

  static const _articleBodies =
      '[itemprop="articleBody"], .post-content, .article-content, '
      '.entry-content, .post-body, .article-body, .story-body, '
      '.storytext, .main-content';

  static const _clutter =
      'script, style, nav, footer, aside, [hidden], [aria-hidden="true"], '
      '.related, .related-posts, .related-content, .recommended-stories, '
      'div.internallink, .toggle-caption, .hide-caption, .social, '
      '.share-tools, .comments, .sidebar, '
      '.newsletter, .subscribe, .popup, .modal, .cookie-banner, .banner, '
      '[class^="ad-"], [class*=" ad-"], [class^="ads-"], [class*=" ads-"]';

  /// Uses the feed content when the original page cannot be extracted.
  Future<String> extractContent(
    String url, {
    String? articleTitle,
    String? fallbackContent,
  }) async {
    try {
      final html = await _client.getString(url);
      final extracted = _extractMainContent(html, articleTitle);
      if (extracted != null && extracted.isNotEmpty) return extracted;
    } catch (_) {
      // Try the feed content if fetching or parsing the page fails.
    }

    if (fallbackContent != null && fallbackContent.isNotEmpty) {
      final fallback = Element.tag('div')..innerHtml = fallbackContent;
      _removeClutter(fallback);
      return fallback.innerHtml.trim();
    }

    throw Exception('Unable to extract article content');
  }

  String? _extractMainContent(String html, String? articleTitle) {
    final document = html_parser.parse(html);
    final body = document.body!;
    final challenge = RegExp(r'just a moment|verify (that )?you are human|security verification|安全验证|人机验证', caseSensitive: false);
    if (challenge.hasMatch(document.querySelector('title')?.text ?? '') ||
        body.querySelector('#challenge-form, #cf-challenge-running') != null ||
        (body.querySelector('article, main') == null &&
            body.querySelector('.g-recaptcha, form[action*="captcha"]') != null)) {
      return null;
    }
    _removeClutter(body);

    final article = body.querySelector('article');
    final candidates = [
      ...(article ?? body).querySelectorAll(_articleBodies),
      if (article != null) article,
      ...body.querySelectorAll('main, [role="main"]'),
    ];
    for (final candidate in candidates) {
      if (candidate != article && candidate.text.trim().length <= 200) continue;
      final content = _contentHtml(candidate, articleTitle);
      if (content.isNotEmpty) return content;
    }

    final paragraphContainers = {
      for (final paragraph in body.querySelectorAll('p'))
        if (paragraph.parent != null) paragraph.parent!,
    };
    Element? bestBlock;
    var bestScore = 100;
    for (final block in paragraphContainers) {
      final length = block.text.trim().length;
      if (length < 100) continue;
      final score = length ~/ 10 +
          block.querySelectorAll('p').length * 30 -
          block.querySelectorAll('a').length * 5;
      if (score <= bestScore) continue;
      bestBlock = block;
      bestScore = score;
    }
    return bestBlock == null ? null : _contentHtml(bestBlock, articleTitle);
  }

  void _removeClutter(Element root) {
    for (final element in root.querySelectorAll(_clutter)) {
      element.remove();
    }
    final hiddenStyle =
        RegExp(r'(^|;)\s*display\s*:\s*none\b', caseSensitive: false);
    for (final element in root.querySelectorAll('[style]')) {
      if (hiddenStyle.hasMatch(element.attributes['style']!)) element.remove();
    }
    for (final paragraph in root.querySelectorAll('p:empty')) {
      paragraph.remove();
    }
  }

  String _contentHtml(Element body, String? articleTitle) {
    final heading = body.querySelector('h1');
    if (heading != null &&
        articleTitle != null &&
        _normalizedTitle(heading.text) == _normalizedTitle(articleTitle)) {
      heading.remove();
    }
    return body.innerHtml.trim();
  }

  String _normalizedTitle(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}
