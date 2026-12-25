import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/widgets.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/providers/sync_provider.dart';
import '../../data/services/sync/sync_models.dart';

/// Login page for a specific sync service.
class ServiceLoginPage extends ConsumerStatefulWidget {
  final String serviceType;

  const ServiceLoginPage({
    super.key,
    required this.serviceType,
  });

  @override
  ConsumerState<ServiceLoginPage> createState() => _ServiceLoginPageState();
}

class _ServiceLoginPageState extends ConsumerState<ServiceLoginPage> {
  late final SyncServiceType _serviceType;
  late final TextEditingController _serverUrlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  bool _isLoading = false;
  String? _errorMessage;
  String? _serverUrlError;
  String? _usernameError;
  String? _passwordError;

  @override
  void initState() {
    super.initState();
    _serviceType = SyncServiceType.values.firstWhere(
      (type) => type.name == widget.serviceType,
      orElse: () => SyncServiceType.feedbin,
    );
    _serverUrlController = TextEditingController();
    _usernameController = TextEditingController();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Validates all input fields. Returns true if valid.
  bool _validate(AppLocalizations l10n) {
    bool isValid = true;

    setState(() {
      _serverUrlError = null;
      _usernameError = null;
      _passwordError = null;
    });

    if (_serviceType.requiresServerUrl) {
      final serverUrl = _serverUrlController.text.trim();
      if (serverUrl.isEmpty) {
        _serverUrlError = l10n.fieldRequired;
        isValid = false;
      } else if (!serverUrl.startsWith('http://') &&
          !serverUrl.startsWith('https://')) {
        _serverUrlError = l10n.invalidServerUrl;
        isValid = false;
      }
    }

    if (!_serviceType.usesOAuth) {
      if (_usernameController.text.trim().isEmpty) {
        _usernameError = l10n.fieldRequired;
        isValid = false;
      }
      if (_passwordController.text.trim().isEmpty) {
        _passwordError = l10n.fieldRequired;
        isValid = false;
      }
    }

    if (!isValid) {
      setState(() {});
    }
    return isValid;
  }

  Future<void> _handleOAuthLogin(AppLocalizations l10n) async {
    if (_isLoading) return;
    setState(() => _errorMessage = null);

    final credentials = await context.push<SyncCredentials>(
      '/settings/accounts/oauth/${_serviceType.name}',
    );
    if (!mounted || credentials == null) return;

    setState(() => _isLoading = true);
    try {
      await ref.read(syncAccountsProvider.notifier).addAccount(
            _serviceType,
            credentials,
          );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        context.go('/settings/accounts');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage = l10n.accountVerificationFailed;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _handleLogin(AppLocalizations l10n) async {
    if (_isLoading || !_validate(l10n)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final credentials = SyncCredentials(
        serviceType: _serviceType,
        serverUrl: _serviceType.requiresServerUrl
            ? _serverUrlController.text.trim()
            : null,
        username: _usernameController.text.trim(),
        password: _passwordController.text.trim(),
      );

      await ref.read(syncAccountsProvider.notifier).addAccount(
            _serviceType,
            credentials,
            serverUrl: credentials.serverUrl,
            username: credentials.username,
          );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        context.go('/settings/accounts');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage = l10n.accountVerificationFailed;
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final usesOAuth = _serviceType.usesOAuth;
    final requiresServerUrl = _serviceType.requiresServerUrl;
    final oauthConfigured =
        usesOAuth && ref.watch(oauthConfigProvider(_serviceType)) != null;

    return ReederScaffold(
      navBar: ReederNavBar(
        title: _serviceType.displayName,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppDimensions.spacing),
        children: [
          const SizedBox(height: AppDimensions.spacingS),
          if (usesOAuth) ...[
            Padding(
              padding: const EdgeInsets.all(AppDimensions.spacingM),
              child: Text(
                oauthConfigured
                    ? l10n.signInDesc(_serviceType.displayName)
                    : l10n.oauthNotConfigured(_serviceType.displayName),
                style: theme.typography.body.copyWith(
                  color: theme.secondaryTextColor,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            if (_errorMessage != null) ...[
              _buildFieldError(_errorMessage!, theme),
              const SizedBox(height: AppDimensions.spacingM),
            ],
            if (_isLoading)
              Semantics(
                liveRegion: true,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CupertinoActivityIndicator(color: theme.accentColor),
                    const SizedBox(width: AppDimensions.spacingS),
                    Flexible(
                      child: Text(
                        l10n.verifyingCredentials,
                        style: theme.typography.body,
                      ),
                    ),
                  ],
                ),
              )
            else if (!oauthConfigured)
              Opacity(
                opacity: 0.4,
                child: ReederButton.filled(
                  label: l10n.signInWith(_serviceType.displayName),
                  onPressed: null,
                  disabled: true,
                ),
              )
            else
              ReederButton.filled(
                label: l10n.signInWith(_serviceType.displayName),
                onPressed: () => _handleOAuthLogin(l10n),
              ),
          ] else if (requiresServerUrl) ...[
            // Self-hosted services
            _buildFieldLabel(l10n.serverUrl, theme),
            ReederTextField(
              controller: _serverUrlController,
              placeholder: l10n.serverUrlHint,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() => _serverUrlError = null),
            ),
            if (_serverUrlError != null)
              _buildFieldError(_serverUrlError!, theme),
            const SizedBox(height: AppDimensions.spacingM),

            _buildFieldLabel(l10n.username, theme),
            ReederTextField(
              controller: _usernameController,
              placeholder: l10n.username,
              onChanged: (_) => setState(() => _usernameError = null),
            ),
            if (_usernameError != null)
              _buildFieldError(_usernameError!, theme),
            const SizedBox(height: AppDimensions.spacingM),

            _buildFieldLabel(l10n.password, theme),
            ReederTextField(
              controller: _passwordController,
              placeholder: l10n.password,
              obscureText: true,
              onChanged: (_) => setState(() => _passwordError = null),
            ),
            if (_passwordError != null)
              _buildFieldError(_passwordError!, theme),
            const SizedBox(height: AppDimensions.spacingXL),
          ] else ...[
            // Email/password services (Feedbin)
            _buildFieldLabel(l10n.email, theme),
            ReederTextField(
              controller: _usernameController,
              placeholder: l10n.email,
              keyboardType: TextInputType.emailAddress,
              onChanged: (_) => setState(() => _usernameError = null),
            ),
            if (_usernameError != null)
              _buildFieldError(_usernameError!, theme),
            const SizedBox(height: AppDimensions.spacingM),

            _buildFieldLabel(l10n.password, theme),
            ReederTextField(
              controller: _passwordController,
              placeholder: l10n.password,
              obscureText: true,
              onChanged: (_) => setState(() => _passwordError = null),
            ),
            if (_passwordError != null)
              _buildFieldError(_passwordError!, theme),
            const SizedBox(height: AppDimensions.spacingXL),
          ],
          if (!usesOAuth) ...[
            if (_errorMessage != null) ...[
              _buildFieldError(_errorMessage!, theme),
              const SizedBox(height: AppDimensions.spacingM),
            ],
            if (_isLoading)
              Semantics(
                liveRegion: true,
                child:
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CupertinoActivityIndicator(color: theme.accentColor),
                  const SizedBox(width: AppDimensions.spacingS),
                  Flexible(
                      child: Text(l10n.verifyingCredentials,
                          style: theme.typography.body)),
                ]),
              )
            else
              ReederButton.filled(
                  label: l10n.signIn, onPressed: () => _handleLogin(l10n)),
          ],
          const SizedBox(height: AppDimensions.spacingXXL),
        ],
      ),
    );
  }

  Widget _buildFieldLabel(String label, ReederThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppDimensions.spacingXS),
      child: Text(
        label,
        style: theme.typography.caption.copyWith(
          color: theme.secondaryTextColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildFieldError(String error, ReederThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: AppDimensions.spacingXS),
      child: Text(
        error,
        style: theme.typography.caption.copyWith(
          color: theme.destructiveColor,
        ),
      ),
    );
  }
}
