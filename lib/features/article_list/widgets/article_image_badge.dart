import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/html_parser.dart';
import '../../../data/models/feed_item.dart';

/// Whether [item] contains more than one distinct image.
///
/// Timeline projections flag multi-image rows with [multiImageMarker] instead
/// of loading their full gallery JSON. Rows built directly may carry JSON in
/// [FeedItem.imageUrls]; only when that is absent/unusable does this fall back
/// to parsing [FeedItem.content]. Callers cache the result in State so HTML is
/// not parsed again on rebuilds.
bool articleHasMultipleImages(FeedItem item) {
  final raw = item.imageUrls;
  if (raw == multiImageMarker) return true;
  if (raw != null && raw.isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final count = decoded
            .whereType<String>()
            .where((url) => url.trim().isNotEmpty)
            .toSet()
            .length;
        if (count > 1) return true;
        if (count == 1) return false;
      }
    } on FormatException {
      // Treat invalid stored JSON as absent and fall back to the body.
    }
  }
  final content = item.content;
  if (content == null || content.isEmpty) return false;
  // Most search results have one or no image; avoid parsing each full article.
  var imageTags = 0;
  for (final _ in RegExp('<img\\b', caseSensitive: false).allMatches(content)) {
    if (++imageTags > 1) break;
  }
  if (imageTags < 2) return false;
  final count = HtmlParser.extractImageUrls(content)
      .where((url) => url.trim().isNotEmpty)
      .toSet()
      .length;
  return count > 1;
}

/// Small marker shown on list rows whose post contains multiple images.
class MultiImageBadge extends StatelessWidget {
  const MultiImageBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return const Text('🖼', style: TextStyle(fontSize: 10));
  }
}
