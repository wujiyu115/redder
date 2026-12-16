import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/data/services/reader_view_service.dart';

void main() {
  late String page;
  late Interceptors interceptors;
  late Interceptor response;

  setUp(() {
    interceptors = DioClient.instance.dio.interceptors;
    response = InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response<String>(
        requestOptions: options,
        data: page,
        statusCode: 200,
      ));
    });
    interceptors.add(response);
  });

  tearDown(() => interceptors.remove(response));

  test('verification pages fall back to RSS even when wrapped in an article', () async {
    page = '<title>Just a moment...</title><article>Verify you are human</article>';
    final result = await ReaderViewService().extractContent('https://test/article',fallbackContent:'<p>RSS</p>');
    expect(result,'<p>RSS</p>');
  });

  test('extracts the story body and removes nested recommendation cards',
      () async {
    final paragraph =
        List.filled(8, 'A paragraph from the original story.').join(' ');
    page = '''
      <article>
        <h1>Story title</h1>
        <div class="storytext">
          <figure>
            <img src="cover.webp">
            <figcaption>Photo credit <b class="hide-caption">hide caption</b></figcaption>
            <button class="toggle-caption">toggle caption</button>
          </figure>
          <div><p>$paragraph</p></div>
          <div class="bucketwrap internallink inset2col">
            <div><h3>Read this other story</h3></div>
            <div><p>Summary of the recommended story</p></div>
          </div>
          <h2>What to look for</h2>
          <p>Last paragraph with <a class="internallink" href="https://example.com/maps">a map</a>.</p>
        </div>
        <p>Site footer outside the story body</p>
      </article>
    ''';

    final content = await ReaderViewService().extractContent(
      'https://example.com/story',
      articleTitle: 'Story title',
      fallbackContent: '<p>RSS summary</p>',
    );

    expect(content, contains(paragraph));
    expect(content, contains('src="cover.webp"'));
    expect(content, contains('Photo credit'));
    expect(content, contains('<h2>What to look for</h2>'));
    expect(content, contains('href="https://example.com/maps">a map</a>'));
    for (final clutter in [
      'Story title',
      'recommended story',
      'other story',
      'hide caption',
      'toggle caption',
      'Site footer',
      'RSS summary',
    ]) {
      expect(content, isNot(contains(clutter)));
    }
  });

  test('removes a matching headline while preserving other headings', () async {
    page = '''
      <article>
        <h1>Story &amp; <em>heading</em></h1>
        <h2>A real section</h2>
        <p>Short story.</p>
      </article>
    ''';

    final content = await ReaderViewService().extractContent(
      'https://example.com/story',
      articleTitle: 'Story & heading',
    );

    expect(content, isNot(contains('<h1>')));
    expect(content, contains('<h2>A real section</h2>'));
    expect(content, contains('<p>Short story.</p>'));
  });
}
