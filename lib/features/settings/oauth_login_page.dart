import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/auth/oauth_handler.dart';
import '../../data/services/sync/sync_models.dart';
import '../../shared/providers/sync_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';

/// Runs the OAuth authorization flow for a sync service in a dedicated WebView
/// and returns the resulting [SyncCredentials] to the previous route.
class OAuthLoginPage extends ConsumerStatefulWidget {
  final String serviceType;

  const OAuthLoginPage({super.key, required this.serviceType});

  @override
  ConsumerState<OAuthLoginPage> createState() => _OAuthLoginPageState();
}

class _OAuthLoginPageState extends ConsumerState<OAuthLoginPage> {
  late final SyncServiceType _serviceType;
  late final OAuthConfig? _config;
  late final OAuthHandler _handler;
  OAuthAuthorizationSession? _session;
  int _attempt = 0;
  bool _exchanging = false;
  bool _callbackHandled = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _serviceType = SyncServiceType.values.firstWhere(
      (type) => type.name == widget.serviceType,
      orElse: () => SyncServiceType.local,
    );
    _config = ref.read(oauthConfigProvider(_serviceType));
    _handler = ref.read(oauthHandlerProvider);
    _startAuthorization();
  }

  void _startAuthorization() {
    final config = _config;
    if (config == null) return;
    _session = _handler.beginAuthorization(config);
    _callbackHandled = false;
    _exchanging = false;
    _errorMessage = null;
  }

  void _retry() {
    setState(() {
      _attempt++;
      _startAuthorization();
    });
  }

  Future<void> _handleCallback(Uri callbackUri) async {
    if (_callbackHandled) return;
    _callbackHandled = true;
    final config = _config;
    final session = _session;
    if (config == null || session == null) return;

    setState(() {
      _exchanging = true;
      _errorMessage = null;
    });

    try {
      final code = _handler.validateCallback(config, session, callbackUri);
      final token = await _handler.exchangeCode(config, session, code);
      if (mounted) {
        context.pop(token.toCredentials(_serviceType));
      }
    } catch (error) {
      developer.log(
        'OAuth sign-in failed for ${config.serviceName}: $error',
        name: 'Reeder.OAuth',
        level: 900,
      );
      if (!mounted) return;
      setState(() {
        _attempt++;
        _startAuthorization();
        _errorMessage = AppLocalizations.of(context)!.accountVerificationFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final config = _config;
    final session = _session;

    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.signInWith(_serviceType.displayName),
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: config == null || session == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppDimensions.spacingM),
                child: Text(
                  l10n.oauthNotConfigured(_serviceType.displayName),
                  textAlign: TextAlign.center,
                  style: theme.typography.body.copyWith(
                    color: theme.secondaryTextColor,
                  ),
                ),
              ),
            )
          : _exchanging
              ? Semantics(
                  liveRegion: true,
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CupertinoActivityIndicator(color: theme.accentColor),
                        const SizedBox(width: AppDimensions.spacingS),
                        Text(
                          l10n.verifyingCredentials,
                          style: theme.typography.body,
                        ),
                      ],
                    ),
                  ),
                )
              : _errorMessage != null
                  ? _buildError(theme, l10n)
                  : InAppWebView(
                      key: ValueKey(_attempt),
                      initialUrlRequest: URLRequest(
                        url: WebUri(session.authorizationUri.toString()),
                      ),
                      initialSettings: InAppWebViewSettings(
                        javaScriptEnabled: true,
                        mediaPlaybackRequiresUserGesture: true,
                      ),
                      shouldOverrideUrlLoading: (controller, action) async {
                        if (!action.isForMainFrame) {
                          return NavigationActionPolicy.ALLOW;
                        }
                        final uri = _callbackUri(action.request.url);
                        if (uri == null) return NavigationActionPolicy.ALLOW;
                        unawaited(_handleCallback(uri));
                        return NavigationActionPolicy.CANCEL;
                      },
                      onLoadStart: (controller, url) {
                        final uri = _callbackUri(url);
                        if (uri == null) return;
                        unawaited(controller.stopLoading());
                        unawaited(_handleCallback(uri));
                      },
                    ),
    );
  }

  Uri? _callbackUri(WebUri? url) {
    final config = _config;
    if (config == null || url == null) return null;
    final uri = Uri.tryParse(url.toString());
    if (uri == null) return null;
    return OAuthHandler.matchesRedirectUri(config, uri) ? uri : null;
  }

  Widget _buildError(ReederThemeData theme, AppLocalizations l10n) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDimensions.spacing),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: theme.typography.body.copyWith(
                color: theme.destructiveColor,
              ),
            ),
            const SizedBox(height: AppDimensions.spacingL),
            ReederButton.filled(
              label: l10n.signIn,
              onPressed: _retry,
            ),
          ],
        ),
      ),
    );
  }
}
