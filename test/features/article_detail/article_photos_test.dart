import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/article_photos.dart';

void main() {
  test('extracts resolved, unique photos and captions from one DOM pass', () {
    final gallery = extractArticleGallery('''
      <figure><img src="/img/one.png"><figcaption> First </figcaption></figure>
      <p><img src='https://cdn.example.com/two.png'></p>
      <figure><img src="/img/one.png" alt="dup"><figcaption>Second</figcaption></figure>
      <img src=img/three.png>
      <img>
    ''', articleUrl: 'https://example.com/posts/1');

    expect(gallery.urls, [
      'https://example.com/img/one.png',
      'https://cdn.example.com/two.png',
      'https://example.com/posts/img/three.png',
    ]);
    expect(gallery.captions, ['First', '', '']);
    expect(gallery.initialIndex, 0);
  });

  test('finds the selected photo after resolving relative URLs and quotes',
      () {
    const html = '''
      <img src="/a.png">
      <figure><img src='b.png'><figcaption>Bee</figcaption></figure>
      <img src="https://example.com/a.png">
    ''';
    final gallery = extractArticleGallery(html,
        articleUrl: 'https://example.com/posts/1',
        selectedUrl: '/posts/b.png');
    expect(gallery.urls, [
      'https://example.com/a.png',
      'https://example.com/posts/b.png',
    ]);
    expect(gallery.captions.last, 'Bee');
    expect(gallery.initialIndex, 1);
  });

  test('decodes entities and keeps the first nonempty caption for duplicates', () {
    final gallery = extractArticleGallery('''
      <img src=""/><img src="  "/><img src="../a.jpg?x=1&amp;y=2">
      <figure><a><img src='//example.com/a.jpg?x=1&amp;y=2'></a>
        <figcaption> A <b>&amp;</b> B </figcaption></figure>
      <img src="//cdn.example.com/b.png">
    ''', articleUrl: 'https://example.com/posts/1',
        selectedUrl: 'https://example.com/a.jpg?x=1&y=2');
    expect(gallery.urls,
        ['https://example.com/a.jpg?x=1&y=2', 'https://cdn.example.com/b.png']);
    expect(gallery.captions, ['A & B', '']);
    expect(gallery.initialIndex, 0);
  });

  test('prepends a selected image missing from the article HTML', () {
    final gallery = extractArticleGallery('<img src="/a.png">',
        articleUrl: 'https://example.com/posts/1',
        selectedUrl: 'https://example.com/extra.png');
    expect(gallery.urls, [
      'https://example.com/extra.png',
      'https://example.com/a.png',
    ]);
    expect(gallery.initialIndex, 0);
  });
}
