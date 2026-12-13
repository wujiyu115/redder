import 'package:flutter/cupertino.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/browser/in_app_browser_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

class _FakeWebViewPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) =>
      _FakeWebView(params);
}

class _FakeWebView extends PlatformInAppWebViewWidget {
  _FakeWebView(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;

  @override
  void dispose() {}
}

class _FakeController extends PlatformInAppWebViewController {
  _FakeController()
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 1),
        );

  int reloads = 0;

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<bool> canGoForward() async => false;
}

void main() {
  testWidgets('shows slow loading, ignores a broken image and retries failures',
      (tester) async {
    InAppWebViewPlatform.instance = _FakeWebViewPlatform();
    final url = WebUri('https://example.com/story');
    final platformController = _FakeController();
    final controller =
        InAppWebViewController.fromPlatform(platform: platformController);
    await tester.pumpWidget(CupertinoApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ReederTheme(
        data: lightTheme,
        child: InAppBrowserPage(url: url.toString()),
      ),
    ));
    final events =
        tester.widget<InAppWebView>(find.byType(InAppWebView)).platform.params;
    events.onWebViewCreated!(controller);
    expect(find.text('加载中...'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    events.onLoadStart!(controller, url);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('网页加载时间较长'), findsOneWidget);
    expect(find.text('用外部浏览器打开'), findsOneWidget);

    events.onReceivedHttpError!(
      controller,
      WebResourceRequest(
          url: WebUri('https://example.com/cover.png'), isForMainFrame: false),
      WebResourceResponse(statusCode: 404),
    );
    await tester.pump();
    expect(find.textContaining('网页加载失败'), findsNothing);

    events.onLoadStop!(controller, url);
    final failedUrl = WebUri('https://example.com/unavailable');
    events.onReceivedHttpError!(
      controller,
      WebResourceRequest(url: failedUrl, isForMainFrame: true),
      WebResourceResponse(statusCode: 503),
    );
    events.onLoadStart!(controller, failedUrl);
    events.onProgressChanged!(controller, 100);
    events.onLoadStop!(controller, failedUrl);
    await tester.pump();
    expect(find.text('网页加载失败 (HTTP 503)'), findsOneWidget);
    expect(find.text('网页加载时间较长'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(platformController.reloads, 1);
    expect(find.text('加载中...'), findsOneWidget);
    expect(find.textContaining('网页加载失败'), findsNothing);

    events.onLoadStart!(controller, failedUrl);
    events.onProgressChanged!(controller, 100);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('加载中...'), findsNothing);
    expect(find.text('网页加载时间较长'), findsNothing);
    events.onLoadStop!(controller, failedUrl);
    await tester.pump();
  });
}
