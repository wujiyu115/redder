import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview_fetch.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  Widget host(
    Widget child, {
    bool cacheImages = true,
    Locale locale = const Locale('en'),
  }) {
    return ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(cacheImages)],
      child: WidgetsApp(
        color: const Color(0xFF000000),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, __) => builder(context),
        ),
        home: ReederTheme(data: lightTheme, child: child),
      ),
    );
  }

  Widget article(
    String content, {
    void Function(String)? onImageTap,
    String? articleUrl,
  }) {
    return CustomScrollView(slivers: [
      ArticleContentView(
        content: content,
        onImageTap: onImageTap,
        articleUrl: articleUrl,
      ),
    ]);
  }

  Offset textPoint(WidgetTester tester, String text, [String? needle]) {
    final render = tester.renderObject<RenderParagraph>(
      find.textContaining(text, findRichText: true).first,
    );
    final plain = render.text.toPlainText(includePlaceholders: false);
    final target = needle ?? text;
    final start = plain.indexOf(target);
    final boxes = render.getBoxesForSelection(TextSelection(
      baseOffset: start,
      extentOffset: start + target.length,
    ));
    return render.localToGlobal(boxes.first.toRect().center);
  }

  testWidgets(
      'long press previews a link locally, then opens and copies only on demand',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'https://example.com/a?b=1';
    await tester.pumpWidget(host(article(
      '<p><a href="$url">article link</a></p>',
    )));
    await tester.pumpAndSettle();
    expect(find.text('article link', findRichText: true), findsOneWidget);

    await tester.longPressAt(textPoint(tester, 'article link'));
    await tester.pumpAndSettle();

    expect(find.text('Link Preview'), findsOneWidget);
    expect(find.text('article link'), findsOneWidget);
    expect(find.text(url), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(channels.requests, isEmpty);
    expect(channels.copied, isNull);

    await tester.tap(find.text('Open Link'));
    await tester.pumpAndSettle();

    expect(channels.requests, [('launch', url)]);
    expect(channels.copied, isNull);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('copy link writes the URL to the clipboard and dismisses',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'https://example.com/copy';
    await tester.pumpWidget(host(article(
      '<p><a href="$url">copy link</a></p>',
    )));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, 'copy link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy Link'));
    await tester.pumpAndSettle();

    expect(channels.copied, url);
    expect(channels.requests, isEmpty);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('a normal link tap still opens the URL without a preview',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'https://example.com/tap';
    await tester.pumpWidget(host(article(
      '<p><a href="$url">tap link</a></p>',
    )));
    await tester.pumpAndSettle();

    await tester.tapOnText(find.textRange.ofSubstring('tap link'));
    await tester.pumpAndSettle();

    expect(channels.requests, [
      ('canLaunch', url),
      ('launch', url),
    ]);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('unsafe link schemes preview and copy but cannot be opened',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'javascript:alert(1)';
    await tester.pumpWidget(host(article(
      '<p><a href="$url">bad link</a></p>',
    )));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, 'bad link'));
    await tester.pumpAndSettle();

    expect(find.text('Link Preview'), findsOneWidget);
    expect(find.text(url), findsOneWidget);
    expect(find.text('This link cannot be opened safely'), findsOneWidget);

    await tester.tap(find.text('Open Link'));
    await tester.pumpAndSettle();
    expect(channels.requests, isEmpty);
    expect(find.text('Link Preview'), findsOneWidget);

    await tester.tap(find.text('Copy Link'));
    await tester.pumpAndSettle();
    expect(channels.copied, url);
  });

  testWidgets('a failed launch keeps the preview open with an inline error',
      (tester) async {
    final channels = _TestChannels(tester, launchResult: false);
    await tester.pumpWidget(host(article(
      '<p><a href="https://example.com/fail">failing link</a></p>',
    )));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, 'failing link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Link'));
    await tester.pumpAndSettle();

    expect(channels.requests, [
      ('launch', 'https://example.com/fail'),
    ]);
    expect(find.text('Could not open link'), findsOneWidget);
    expect(find.text('Link Preview'), findsOneWidget);
  });

  testWidgets('relative links resolve against the article URL in the preview',
      (tester) async {
    await tester.pumpWidget(host(article(
      '<p><a href="/next?a=1">relative link</a></p>',
      articleUrl: 'https://example.com/post',
    )));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, 'relative link'));
    await tester.pumpAndSettle();

    expect(find.text('https://example.com/next?a=1'), findsOneWidget);
  });

  testWidgets('preview strings follow the Chinese locale', (tester) async {
    await tester.pumpWidget(host(
      article('<p><a href="https://example.com/zh">中文链接</a></p>'),
      locale: const Locale('zh'),
    ));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, '中文链接'));
    await tester.pumpAndSettle();

    expect(find.text('链接预览'), findsOneWidget);
    expect(find.text('打开链接'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
  });

  testWidgets('long press on a link inside SelectableRegion opens the preview',
      (tester) async {
    String? selected;
    await tester.pumpWidget(host(SelectableRegion(
      selectionControls: cupertinoTextSelectionHandleControls,
      contextMenuBuilder: (_, __) => const SizedBox.shrink(),
      onSelectionChanged: (content) => selected = content?.plainText,
      child: article(
          '<p><a href="https://example.com/sel">selectable link</a></p>'),
    )));
    await tester.pumpAndSettle();

    await tester.longPressAt(textPoint(tester, 'selectable link'));
    await tester.pumpAndSettle();

    expect(find.text('Link Preview'), findsOneWidget);
    expect(find.text('https://example.com/sel'), findsOneWidget);
    expect(selected ?? '', isNot(contains('selectable link')));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('long press on plain text still selects words without a preview',
      (tester) async {
    String? selected;
    await tester.pumpWidget(host(SelectableRegion(
      selectionControls: cupertinoTextSelectionHandleControls,
      contextMenuBuilder: (_, __) => const SizedBox.shrink(),
      onSelectionChanged: (content) => selected = content?.plainText,
      child: article('<p>selectable words here</p>'),
    )));
    await tester.pumpAndSettle();

    await tester
        .longPressAt(textPoint(tester, 'selectable words here', 'selectable'));
    await tester.pumpAndSettle();

    expect(selected?.trim(), isNotEmpty);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('image taps stay on the image viewer', (tester) async {
    final channels = _TestChannels(tester);
    String? tapped;
    await tester.pumpWidget(host(
      article(
        '<p><a href="https://example.com/page">'
        '<img width="640" height="360" src="https://example.com/a.png" alt="Diagram">'
        '</a></p>',
        onImageTap: (url) => tapped = url,
      ),
      cacheImages: false,
    ));

    // Tap the placeholder before the blocked test HTTP request resolves.
    await tester.tapAt(tester.getCenter(find.byType(Image)));
    await tester.pumpAndSettle();

    expect(tapped, 'https://example.com/a.png');
    expect(channels.requests, isEmpty);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets(
      'loads title, summary and cover only after the user taps load, keeping open working',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'https://example.com/page';
    final requested = <String>[];
    final pending = Completer<LinkPreviewCard>();
    Future<LinkPreviewCard> load(String target) {
      requested.add(target);
      return pending.future;
    }

    await tester
        .pumpWidget(host(_PreviewLauncher(url: url, loadPreview: load)));
    await tester.tap(find.text('preview link'));
    await tester.pumpAndSettle();

    expect(find.text('Link Preview'), findsOneWidget);
    expect(find.text('Load Web Preview'), findsOneWidget);
    expect(requested, isEmpty);
    expect(find.text('Loaded Title'), findsNothing);

    await tester.tap(find.text('Load Web Preview'));
    await tester.pumpAndSettle();

    expect(requested, [url]);
    expect(find.text('Loading…'), findsOneWidget);
    await tester.tap(find.text('Loading…'));
    expect(requested, [url]);
    pending.complete(LinkPreviewCard(
      url: url,
      title: 'Loaded Title',
      summary: 'Loaded summary.',
      imageBytes: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg=='),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Loaded Title'), findsOneWidget);
    expect(find.text('Loaded summary.'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Load Web Preview'), findsNothing);
    expect(find.text('Open Link'), findsOneWidget);
    expect(find.text('Copy Link'), findsOneWidget);

    await tester.tap(find.text('Open Link'));
    await tester.pumpAndSettle();

    expect(channels.requests, [('launch', url)]);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets(
      'a failed preview load shows an inline error and keeps offline copy working',
      (tester) async {
    final channels = _TestChannels(tester);
    const url = 'https://example.com/offline';
    final requested = <String>[];
    Future<LinkPreviewCard> load(String target) async {
      requested.add(target);
      throw const LinkPreviewFailure('offline');
    }

    await tester
        .pumpWidget(host(_PreviewLauncher(url: url, loadPreview: load)));
    await tester.tap(find.text('preview link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load Web Preview'));
    await tester.pumpAndSettle();

    expect(requested, [url]);
    expect(find.text('Could not load web preview'), findsOneWidget);
    expect(find.text('Link Preview'), findsOneWidget);
    expect(find.text('Load Web Preview'), findsOneWidget);
    expect(find.text('Open Link'), findsOneWidget);
    expect(find.text('Copy Link'), findsOneWidget);

    await tester.tap(find.text('Copy Link'));
    await tester.pumpAndSettle();

    expect(channels.copied, url);
    expect(channels.requests, isEmpty);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('closing the sheet ignores late request errors', (tester) async {
    final pending = Completer<LinkPreviewCard>();
    await tester.pumpWidget(host(_PreviewLauncher(
      url: 'https://example.com/',
      loadPreview: (_) => pending.future,
    )));
    await tester.tap(find.text('preview link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load Web Preview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    pending.completeError(const LinkPreviewFailure('offline'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Link Preview'), findsNothing);
  });

  testWidgets('unsafe links cannot request a web preview', (tester) async {
    const url = 'javascript:alert(1)';
    final requested = <String>[];
    Future<LinkPreviewCard> load(String target) async {
      requested.add(target);
      return LinkPreviewCard(url: target);
    }

    await tester
        .pumpWidget(host(_PreviewLauncher(url: url, loadPreview: load)));
    await tester.tap(find.text('preview link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load Web Preview'));
    await tester.pumpAndSettle();

    expect(requested, isEmpty);
    expect(find.text('This link cannot be opened safely'), findsOneWidget);
    expect(find.text('Could not load web preview'), findsNothing);
  });
}

class _PreviewLauncher extends StatelessWidget {
  const _PreviewLauncher({required this.url, required this.loadPreview});

  final String url;
  final Future<LinkPreviewCard> Function(String) loadPreview;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        onTap: () =>
            showArticleLinkPreview(context, url: url, loadPreview: loadPreview),
        child: const Text('preview link'),
      ),
    );
  }
}

class _TestChannels {
  _TestChannels(WidgetTester tester, {this.launchResult = true}) {
    _messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        final arguments = call.arguments as Map<Object?, Object?>?;
        final url = arguments?['url'] as String?;
        if (call.method == 'launch' && url != null) {
          requests.add(('launch', url));
          return launchResult;
        }
        if (call.method == 'canLaunch' && url != null) {
          requests.add(('canLaunch', url));
          return true;
        }
        return null;
      },
    );
    _messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments as Map<Object?, Object?>?;
        copied = arguments?['text'] as String?;
      }
      return null;
    });
    addTearDown(dispose);
  }

  final bool launchResult;
  final TestDefaultBinaryMessenger _messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final List<(String, String)> requests = [];
  String? copied;

  void dispose() {
    _messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      null,
    );
    _messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  }
}
