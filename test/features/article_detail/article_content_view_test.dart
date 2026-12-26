import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart'
    show HtmlWidget, RenderMode;

import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/narration_document.dart';
import 'package:reeder/features/article_detail/reading_layout.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  Widget host(Widget child, {bool cacheImages = true}) {
    return ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(cacheImages)],
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, __) => builder(context),
        ),
        home: ReederTheme(data: lightTheme, child: child),
      ),
    );
  }

  /// Builds HTML with [paragraphs] block-level elements so the sliver layout
  /// has plenty of separate children, plus one remote image.
  String buildHtml(int paragraphs) {
    final buffer = StringBuffer('<p>hello world</p>');
    for (var i = 0; i < paragraphs; i++) {
      buffer.write('<p>paragraph $i</p>');
    }
    buffer.write('<img src="https://example.com/a.png">');
    return buffer.toString();
  }

  testWidgets(
      'book style indents Chinese paragraphs only, and live resizing preserves links',
      (tester) async {
    final current =
        ValueNotifier(const ReadingLayout(preset: ReadingPreset.book));
    addTearDown(current.dispose);
    await tester.pumpWidget(host(ValueListenableBuilder<ReadingLayout>(
      valueListenable: current,
      builder: (context, layout, _) => CustomScrollView(slivers: [
        ArticleContentView(
          content:
              '<p>中文<a href="https://example.com">链接</a></p><p>English</p><blockquote><p>引用</p></blockquote>',
          layout: layout,
          fontSize: layout.fontSize,
          lineHeight: layout.lineHeight,
        )
      ]),
    )));
    await tester.pumpAndSettle();
    RichText rich(String needle) => tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere((w) => w.text.toPlainText().contains(needle));
    expect(rich('中文').textAlign, TextAlign.justify);
    expect(rich('中文').text.toPlainText(includePlaceholders: false), '中文链接');
    expect(rich('中文').text.toPlainText(), startsWith('\uFFFC'));
    expect(rich('English').text.toPlainText(), 'English');
    expect(rich('引用').text.toPlainText(), '引用');
    current.value = current.value.change(option: LayoutOption.size, value: 6);
    await tester.pumpAndSettle();
    expect(rich('English').text.style!.fontSize, 22);
  });

  testWidgets('find reaches the last section and returns to the first hit',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final matches = ArticleMatches('Story', List.generate(30, (i) {
      return '<h2>Section $i</h2><p>Needle $i ${'reading ' * 18}</p>';
    }).join(), 'Needle');
    final original = matches.content;
    Future<void> jump(int index) async {
      matches.move(index - matches.index);
      expect(matches.content, same(original));
      await tester.pumpWidget(host(CustomScrollView(
        controller: controller,
        slivers: [
          ArticleContentView(
            content: matches.content,
            findAnchor: matches.anchor,
            findFraction: matches.fraction,
          ),
        ],
      )));
      await tester.pumpAndSettle();
      final hit = find.byWidgetPredicate((w) => w is RichText &&
          w.text.toPlainText().contains('Needle $index '));
      expect(hit, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(hit);
      final first = paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 1, extentOffset: 7)).first;
      expect(paragraph.localToGlobal(first.toRect().center).dy,
          inInclusiveRange(0, 479));
      var highlighted = false;
      tester.widget<RichText>(hit).text.visitChildren((span) {
        if (span.style?.backgroundColor == const Color(0xffffab40)) {
          highlighted = true;
        }
        return true;
      });
      expect(highlighted, isTrue);
    }

    await jump(0);
    await jump(29);
    await jump(0);
    await jump(14);
  });

  testWidgets('outline jumps can change anchors without changing the HTML',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final html = '<h2 id="top">Start</h2>${'<p>Paragraph</p>' * 25}'
        '<h2 id="end">End</h2>';
    Future<void> jump(String? anchor) async {
      await tester.pumpWidget(host(CustomScrollView(
        controller: controller,
        slivers: [ArticleContentView(content: html, findAnchor: anchor)],
      )));
      await tester.pumpAndSettle();
    }

    await jump(null);
    await jump('end');
    expect(controller.offset, greaterThan(0));
    await jump('top');
    expect(controller.offset, closeTo(0, 1));
  });

  testWidgets('toggling the cover option re-splits the long lead without duplicating the image',
      (tester) async {
    ReadingLayout layout(bool cover) => ReadingLayout(
        preset: ReadingPreset.comfort,
        profiles: {
          ReadingPreset.comfort: {LayoutOption.cover: cover ? 1 : 0}
        });
    final current = ValueNotifier(layout(false));
    addTearDown(current.dispose);
    final head = '<p>${'第一段 ' * 80}</p><p>Next</p>';
    final source = '$head${'<p>${'text ' * 30}</p>' * 170}';
    await tester.pumpWidget(host(ValueListenableBuilder<ReadingLayout>(
      valueListenable: current,
      builder: (context, value, _) => CustomScrollView(slivers: [
        ArticleContentView(
          content: source,
          layout: value,
          cover: 'https://example.com/cover.jpg',
          articleUrl: 'https://example.com/article',
          fontSize: value.fontSize,
          lineHeight: value.lineHeight,
        )
      ]),
    ), cacheImages: false));
    await tester.pump();
    expect(find.byType(HtmlWidget, skipOffstage: false), findsNWidgets(2));
    expect(find.byType(Image), findsNothing);

    current.value = layout(true);
    await tester.pump();
    for (var i = 0; i < 20 && find.byType(Image).evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(find.byType(HtmlWidget, skipOffstage: false), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    current.value = layout(false);
    await tester.pump();
    await tester.pump();
    expect(find.byType(HtmlWidget, skipOffstage: false), findsNWidgets(2));
    expect(find.byType(Image), findsNothing);
  });

  testWidgets(
      'a long simple lead renders immediately without dropping text or splitting anchors',
      (tester) async {
    final head = '<p>${'第一段 ' * 80}</p><p>Next</p>';
    final tail = '<p>${'text ' * 30}</p>' * 170;
    Future<List<String>> render(String source) async {
      await tester.pumpWidget(host(
          CustomScrollView(slivers: [ArticleContentView(content: source)])));
      return tester
          .widgetList<HtmlWidget>(find.byType(HtmlWidget, skipOffstage: false))
          .map((w) => w.html)
          .toList();
    }

    final parts = await render(head + tail);
    expect(parts, hasLength(2));
    expect(parts.join(), head + tail);
    expect(find.textContaining('第一段', findRichText: true), findsOneWidget);
    final anchored = '<p id="start">Intro</p>$head$tail';
    expect(await render(anchored), [anchored]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('speech follows table cells in the vertical article viewport',
      (tester) async {
    final document = NarrationDocument('<p>Before the table.</p>'
        '<table><tr><th>Component</th><th>Version</th></tr>'
        '<tr><td>Network</td><td>Updated</td></tr></table>');
    final sentence = ValueNotifier(0);
    final controller = ScrollController(initialScrollOffset: 1000);
    addTearDown(sentence.dispose);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(CustomScrollView(
      controller: controller,
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 1200)),
        ValueListenableBuilder<int>(
          valueListenable: sentence,
          builder: (_, index, __) => ArticleContentView(
            content: document.markup,
            spokenSentence: index,
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 1200)),
      ],
    )));
    await tester.pumpAndSettle();
    for (final cell in ['Component', 'Version', 'Network', 'Updated']) {
      sentence.value = document.sentences.indexWhere((s) => s.text == cell);
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(900), reason: cell);
      final target = find.textContaining(cell, findRichText: true);
      final viewport = tester.getRect(find.byType(CustomScrollView));
      expect(viewport.contains(tester.getCenter(target)), isTrue, reason: cell);
    }
  });

  testWidgets('a long run of photos builds only the viewport', (tester) async {
    final images = List.generate(
        48,
        (i) =>
            '<img width="640" height="1280" src="https://example.com/$i.jpg">');
    await tester.pumpWidget(host(
        CustomScrollView(slivers: [
          ArticleContentView(
            content: '<p>Intro<br>${images.join('<br>')}</p>',
            layout: const ReadingLayout(),
          )
        ]),
        cacheImages: false));
    await tester.pump();
    expect(find.byType(Image).evaluate().length, inInclusiveRange(1, 5));
  });

  testWidgets('renders text inside a CustomScrollView (sliver mode)',
      (tester) async {
    // Mirrors the real page structure: header sliver, then the HTML wrapped in
    // SliverPadding + ReederTheme (both proxy widgets).
    await tester.pumpWidget(
      host(
        CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: ReederTheme(
                data: lightTheme,
                child: const ArticleContentView(
                  content: '<p>hello world</p>',
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('hello world', findRichText: true), findsOneWidget);
  });

  testWidgets('does not build off-screen blocks eagerly', (tester) async {
    // 300 paragraphs is far taller than the 600px test viewport.
    final html = buildHtml(300);

    await tester.pumpWidget(
      host(
        CustomScrollView(
          slivers: [ArticleContentView(content: html)],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('hello world', findRichText: true), findsOneWidget);
    // The trailing paragraphs are outside the viewport and must not be built,
    // which is what keeps off-screen images from being fetched.
    expect(find.text('paragraph 299', findRichText: true), findsNothing);
  });

  testWidgets('renders in column mode when embedded in a box scroll view',
      (tester) async {
    await tester.pumpWidget(
      host(
        const SingleChildScrollView(
          child: ArticleContentView(
            content: '<p>hello world</p>',
            renderMode: RenderMode.column,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('hello world', findRichText: true), findsOneWidget);
  });

  for (final cacheImages in [true, false]) {
    testWidgets('remote image swaps its placeholder once (cache: $cacheImages)',
        (tester) async {
      await tester.pumpWidget(
        host(
          const CustomScrollView(
            slivers: [
              ArticleContentView(
                content: '<img src="https://example.com/a.png" alt="Diagram">',
              ),
            ],
          ),
          cacheImages: cacheImages,
        ),
      );
      await tester.pump();

      final finder = find.byType(Image);
      final image = tester.widget<Image>(finder);
      final provider = image.image as ResizeImage;
      expect(provider.width, isPositive);
      expect(
          provider.imageProvider,
          cacheImages
              ? isA<CachedNetworkImageProvider>()
              : isA<NetworkImage>());
      expect(image.loadingBuilder, isNull);
      expect(find.bySemanticsLabel('Diagram'), findsOneWidget);
      const decoded = SizedBox();
      final context = tester.element(finder);
      expect(
        image.frameBuilder!(context, decoded, null, false),
        isA<AspectRatio>(),
      );
      expect(image.frameBuilder!(context, decoded, 0, false), same(decoded));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bionic reading stays synchronous for short content',
      (tester) async {
    await tester.pumpWidget(
      host(
        const CustomScrollView(
          slivers: [
            ArticleContentView(
                content: '<p>hello world</p>', bionicReading: true),
          ],
        ),
      ),
    );
    await tester.pump();

    // First frame already carries the bolded text (no isolate round-trip).
    expect(find.text('hello world', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bionic reading on a large document renders via isolate',
      (tester) async {
    final paragraph = '<p>${'lorem ipsum dolor sit amet ' * 4}</p>';
    final html = List.filled(300, paragraph).join();
    // Sanity: this must exceed the synchronous transform limit.
    expect(html.length, greaterThan(20000));

    await tester.pumpWidget(
      host(
        CustomScrollView(
          slivers: [ArticleContentView(content: html, bionicReading: true)],
        ),
      ),
    );
    await tester.pump();

    // Nothing is rendered while the transform runs off-thread.
    expect(
        find.textContaining('lorem ipsum', findRichText: true), findsNothing);

    // Let the isolate finish, then pump the resulting frame.
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (find
          .textContaining('lorem ipsum', findRichText: true)
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('lorem ipsum', findRichText: true),
      findsWidgets,
    );
  });
}
