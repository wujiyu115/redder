import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Keep captions keyed by the same resolved URLs used for image selection.
({List<String> urls, List<String> captions, int initialIndex})
    extractArticleGallery(String htmlContent,
        {String? articleUrl, String? selectedUrl}) {
  final base = Uri.tryParse(articleUrl ?? '');
  String? resolve(String? source) {
    final src = source?.trim();
    if (src == null || src.isEmpty) return null;
    final uri = Uri.tryParse(src);
    if (uri == null) return null;
    return (base?.resolveUri(uri) ?? uri).toString();
  }

  final photos = <String, String>{};
  for (final image in html.parseFragment(htmlContent).querySelectorAll('img')) {
    final url = resolve(image.attributes['src']);
    if (url == null || photos[url]?.isNotEmpty == true) continue;
    var parent = image.parent;
    while (parent != null && parent.localName != 'figure') {
      parent = parent.parent;
    }
    photos[url] = parent?.querySelector('figcaption')?.text.trim() ?? '';
  }

  final urls = photos.keys.toList();
  final captions = photos.values.toList();
  final selected = resolve(selectedUrl);
  final index = selected == null ? 0 : urls.indexOf(selected);
  if (selected != null && index < 0) {
    urls.insert(0, selected);
    captions.insert(0, '');
  }
  return (urls: urls, captions: captions, initialIndex: index < 0 ? 0 : index);
}

// An inline run of photos is otherwise one enormous child of the lazy sliver.
final _photoRun = RegExp(
    r'<img\b[^>]*>\s*(?:</a>\s*)?<br\s*/?>\s*(?:<a\b[^>]*>\s*)?<img\b',
    caseSensitive: false);

String splitPhotoRuns(String source) {
  if (!_photoRun.hasMatch(source)) return source;
  final fragment = html.parseFragment(source);
  var changed = false;
  for (final p in fragment.querySelectorAll('p')) {
    if (p.querySelectorAll('img').length < 3) continue;
    final nodes = p.nodes
        .where((node) => node is! dom.Text || node.text.trim().isNotEmpty)
        .toList();
    final photos = <dom.Element>[];
    for (var i = nodes.length - 1; i >= 0; i -= 2) {
      final node = nodes[i];
      if (node is! dom.Element) break;
      final img = node.localName == 'img'
          ? node
          : node.localName == 'a' &&
                  node.text.trim().isEmpty &&
                  node.children.length == 1 &&
                  node.children.first.localName == 'img'
              ? node.children.first
              : null;
      if (img == null ||
          (int.tryParse(img.attributes['width'] ?? '') ?? 160) < 120) {
        break;
      }
      photos.add(node);
      if (i == 0 ||
          nodes[i - 1] is! dom.Element ||
          (nodes[i - 1] as dom.Element).localName != 'br') {
        break;
      }
    }
    if (photos.length < 3) continue;
    final parent = p.parentNode!;
    final after = parent.nodes.skip(parent.nodes.indexOf(p) + 1).firstOrNull;
    for (final photo in photos.reversed) {
      final index = nodes.indexOf(photo);
      if (index > 0 &&
          nodes[index - 1] is dom.Element &&
          (nodes[index - 1] as dom.Element).localName == 'br') {
        nodes[index - 1].remove();
      }
      final block = dom.Element.tag('p')
        ..attributes['data-reeder-photo'] = ''
        ..append(photo);
      parent.insertBefore(block, after);
    }
    if (p.text.trim().isEmpty && p.children.isEmpty && p.id.isEmpty) p.remove();
    changed = true;
  }
  return changed ? fragment.outerHtml : source;
}

bool showCoverAfter(dom.Element paragraph, String? cover, String? articleUrl) {
  if (cover == null ||
      cover.isEmpty ||
      paragraph.text.trim().isEmpty ||
      paragraph.querySelector('img,video,iframe,audio,code') != null) {
    return false;
  }
  dom.Node node = paragraph;
  while (node.parentNode != null) {
    for (final sibling in node.parentNode!.nodes) {
      if (sibling == node) break;
      if (sibling is dom.Element ||
          sibling is dom.Text && sibling.text.trim().isNotEmpty) {
        return false;
      }
    }
    node = node.parentNode!;
    if (node is dom.Element &&
        !const {'div', 'section', 'article', 'body', 'root'}
            .contains(node.localName)) {
      return false;
    }
  }
  final base = Uri.tryParse(articleUrl ?? '');
  Uri? resolve(String src) {
    final uri = Uri.tryParse(src);
    return uri == null ? null : base?.resolveUri(uri) ?? uri;
  }

  final url = resolve(cover);
  if (url == null || !{'https', 'http'}.contains(url.scheme)) return false;
  final images = switch (node) {
    dom.Element e => e.querySelectorAll('img'),
    dom.DocumentFragment f => f.querySelectorAll('img'),
    _ => const <dom.Element>[],
  };
  return !images.any((image) => resolve(image.attributes['src'] ?? '') == url);
}
