import '../../core/database/app_database.dart';
import '../../data/models/feed_item.dart';

String articleLinkKey(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.hasAuthority ||
      !(uri.isScheme('http') || uri.isScheme('https'))) {
    return raw;
  }
  if (!uri.hasQuery) return uri.toString();
  final kept = uri.query.split('&').where((part) {
    final key = part.split('=').first.toLowerCase();
    return !key.startsWith('utm_') && key != 'fbclid' && key != 'gclid';
  }).join('&');
  if (kept == uri.query) return uri.toString();
  final base = uri.removeFragment().toString().split('?').first;
  return '$base${kept.isEmpty ? '' : '?$kept'}${uri.hasFragment ? '#${uri.fragment}' : ''}';
}

/// Collapse only the currently loaded rows. The controller retains every ID.
class ArticleSources {
  final rows = <FeedItem>[];
  final copies = <int, List<FeedItem>>{};
  final indices = <int, int>{};

  ArticleSources(List<FeedItem> items) {
    final first = <String, FeedItem>{};
    for (final item in items) {
      if (item.contentType == ContentType.article &&
          item.audioUrl == null &&
          item.videoUrl == null &&
          item.url.isNotEmpty) {
        final main = first.putIfAbsent(articleLinkKey(item.url), () => item);
        if (main.id != item.id) {
          (copies[main.id] ??= [main]).add(item);
          indices[item.id] = main.id;
          continue;
        }
      }
      rows.add(item);
    }
  }
}
