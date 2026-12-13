import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/constants/app_durations.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_toast.dart';

/// In-app browser page for viewing web content.
///
/// Features:
/// - WebView with full browser capabilities
/// - Navigation controls (back, forward, refresh)
/// - Share and open in external browser
/// - Loading progress indicator
/// - Page title display
class InAppBrowserPage extends StatefulWidget {
  /// The URL to load.
  final String url;

  const InAppBrowserPage({
    super.key,
    required this.url,
  });

  @override
  State<InAppBrowserPage> createState() => _InAppBrowserPageState();
}

class _InAppBrowserPageState extends State<InAppBrowserPage> {
  InAppWebViewController? _webViewController;
  String _currentUrl = '';
  String _pageTitle = '';
  double _progress = 0.0;
  bool _isLoading = true;
  bool _slowLoad = false;
  String? _loadError;
  WebUri? _startedUrl;
  WebUri? _earlyErrorUrl;
  Timer? _slowLoadTimer;
  bool _canGoBack = false;
  bool _canGoForward = false;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _watchForSlowLoad();
  }

  @override
  void dispose() {
    _slowLoadTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ReederScaffold(
      navBar: ReederNavBar(
        titleWidget: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_pageTitle.isNotEmpty)
              Text(
                _pageTitle,
                style: theme.typography.caption.copyWith(
                  color: theme.primaryTextColor,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            Text(
              _currentUrl,
              style: theme.typography.caption.copyWith(
                color: theme.tertiaryTextColor,
                fontSize: 10,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        showBackButton: true,
        onBack: () => context.pop(),
        actions: [
          ReederButton.icon(
            label: l10n.openInExternalBrowser,
            icon: Text(
              '↗',
              style: TextStyle(fontSize: 18, color: theme.accentColor),
            ),
            onPressed: _openInExternalBrowser,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isLoading && _progress > 0)
            SizedBox(
              height: 2,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    children: [
                      Container(
                        height: 2,
                        color: theme.separatorColor,
                      ),
                      AnimatedContainer(
                        duration: AppDurations.micro,
                        height: 2,
                        width: constraints.maxWidth * _progress,
                        color: theme.accentColor,
                      ),
                    ],
                  );
                },
              ),
            ),

          if (_isLoading || _loadError != null) _buildLoadStatus(theme, l10n),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(
                url: WebUri(widget.url),
              ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                mediaPlaybackRequiresUserGesture: true,
              ),
              onWebViewCreated: (controller) {
                _webViewController = controller;
              },
              onLoadStart: (_, url) => _startLoad(url),
              onLoadStop: (_, url) {
                if (!mounted) return;
                _startedUrl = null;
                _earlyErrorUrl = null;
                _finishLoad(url);
                _updateNavigationState();
              },
              onUpdateVisitedHistory: (_, url, __) {
                if (!mounted) return;
                if (url != null) setState(() => _currentUrl = url.toString());
                _updateNavigationState();
              },
              onTitleChanged: (_, title) {
                if (mounted) setState(() => _pageTitle = title ?? '');
              },
              onProgressChanged: (_, progress) {
                if (!mounted || !_isLoading) return;
                if (progress == 100) {
                  _finishLoad(null);
                } else {
                  setState(() => _progress = progress / 100.0);
                }
              },
              onReceivedError: (_, request, error) {
                if (request.isForMainFrame == true) {
                  _failLoad(request.url, error.description);
                }
              },
              onReceivedHttpError: (_, request, response) {
                if (request.isForMainFrame == true) {
                  final status = response.statusCode;
                  _failLoad(request.url, status == null ? '' : 'HTTP $status');
                }
              },
            ),
          ),

          // Bottom toolbar
          _buildBottomToolbar(theme),
        ],
      ),
    );
  }

  void _startLoad(WebUri? url) {
    if (!mounted) return;
    _startedUrl = url;
    // Android can deliver a main-frame HTTP error before onLoadStart.
    final keepError = url != null && url == _earlyErrorUrl;
    _earlyErrorUrl = null;
    if (keepError) return;
    final wasLoading = _isLoading;
    setState(() {
      if (url != null && url.toString() != _currentUrl) {
        _currentUrl = url.toString();
        _pageTitle = '';
      }
      _isLoading = true;
      _loadError = null;
      if (!wasLoading || url == null) {
        _progress = 0;
        _slowLoad = false;
      }
    });
    if (!wasLoading || url == null) _watchForSlowLoad();
  }

  void _watchForSlowLoad() {
    _slowLoadTimer?.cancel();
    _slowLoadTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && _isLoading) setState(() => _slowLoad = true);
    });
  }

  void _failLoad(WebUri url, String error) {
    if (_startedUrl != url) _earlyErrorUrl = url;
    _finishLoad(url, error: error);
  }

  void _finishLoad(WebUri? url, {String? error}) {
    if (!mounted) return;
    _slowLoadTimer?.cancel();
    setState(() {
      _currentUrl = url?.toString() ?? _currentUrl;
      _isLoading = false;
      if (error != null) _loadError = error;
    });
  }

  Widget _buildLoadStatus(ReederThemeData theme, AppLocalizations l10n) {
    final error = _loadError;
    final message = error == null
        ? (_slowLoad ? l10n.browserSlowLoading : l10n.loading)
        : l10n.browserPageLoadFailed;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spacingM,
        vertical: AppDimensions.spacingS,
      ),
      child: Column(
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              error == null || error.isEmpty ? message : '$message ($error)',
              style: theme.typography.caption.copyWith(
                color: theme.secondaryTextColor,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          if (_slowLoad || error != null)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                ReederButton.text(label: l10n.retry, onPressed: _reload),
                ReederButton.text(
                  label: l10n.openInExternalBrowser,
                  onPressed: _openInExternalBrowser,
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _reload() async {
    final controller = _webViewController;
    if (controller == null) return;
    _startLoad(null);
    try {
      await controller.reload();
    } on PlatformException catch (error) {
      _finishLoad(null, error: error.message ?? error.code);
    }
  }

  Widget _buildBottomToolbar(ReederThemeData theme) {
    return Container(
      height: AppDimensions.bottomBarHeight,
      decoration: BoxDecoration(
        color: theme.backgroundColor,
        border: Border(
          top: BorderSide(
            color: theme.separatorColor,
            width: AppDimensions.separatorThickness,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          // Back
          _ToolbarButton(
            icon: '‹',
            fontSize: 28,
            isEnabled: _canGoBack,
            color: theme.accentColor,
            disabledColor: theme.tertiaryTextColor,
            onTap: _canGoBack ? () => _webViewController?.goBack() : null,
          ),

          // Forward
          _ToolbarButton(
            icon: '›',
            fontSize: 28,
            isEnabled: _canGoForward,
            color: theme.accentColor,
            disabledColor: theme.tertiaryTextColor,
            onTap: _canGoForward ? () => _webViewController?.goForward() : null,
          ),

          // Refresh
          _ToolbarButton(
            icon: '↻',
            fontSize: 20,
            isEnabled: true,
            color: theme.accentColor,
            disabledColor: theme.tertiaryTextColor,
            onTap: _reload,
          ),

          // Share
          _ToolbarButton(
            icon: '↗',
            fontSize: 20,
            isEnabled: true,
            color: theme.accentColor,
            disabledColor: theme.tertiaryTextColor,
            onTap: _shareUrl,
          ),
        ],
      ),
    );
  }

  Future<void> _updateNavigationState() async {
    final canGoBack = await _webViewController?.canGoBack() ?? false;
    final canGoForward = await _webViewController?.canGoForward() ?? false;
    if (mounted) {
      setState(() {
        _canGoBack = canGoBack;
        _canGoForward = canGoForward;
      });
    }
  }

  Future<void> _shareUrl() async {
    await Share.share(_currentUrl, subject: _pageTitle);
  }

  Future<void> _openInExternalBrowser() async {
    final uri = Uri.tryParse(_currentUrl);
    try {
      if (uri != null &&
          uri.hasAuthority &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return;
      }
    } on PlatformException {
      // Launch can fail when the device has no external browser.
    }
    if (mounted) {
      ReederToast.show(
        context,
        AppLocalizations.of(context)!.browserExternalOpenFailed,
        isError: true,
      );
    }
  }
}

/// A single button in the browser toolbar.
class _ToolbarButton extends StatelessWidget {
  final String icon;
  final double fontSize;
  final bool isEnabled;
  final Color color;
  final Color disabledColor;
  final VoidCallback? onTap;

  const _ToolbarButton({
    required this.icon,
    this.fontSize = 20,
    required this.isEnabled,
    required this.color,
    required this.disabledColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isEnabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 56,
        height: AppDimensions.bottomBarHeight,
        child: Center(
          child: Text(
            icon,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w300,
              color: isEnabled ? color : disabledColor,
            ),
          ),
        ),
      ),
    );
  }
}
