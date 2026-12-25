import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../../core/network/dio_client.dart';
import '../sync/sync_models.dart';

/// Public OAuth client settings supplied at build time via `--dart-define`.
///
/// Only public values belong here. Confidential client secrets must never be
/// compiled into the app; when a provider requires one, point the service's
/// token exchange URL at a server-side exchange endpoint instead.
class OAuthBuildConfig {
  static const String feedlyClientId =
      String.fromEnvironment('FEEDLY_OAUTH_CLIENT_ID');
  static const String feedlyRedirectUri = String.fromEnvironment(
    'FEEDLY_OAUTH_REDIRECT_URI',
    defaultValue: 'reeder://oauth/feedly',
  );
  static const String feedlyTokenExchangeUrl =
      String.fromEnvironment('FEEDLY_OAUTH_TOKEN_EXCHANGE_URL');

  static const String inoreaderClientId =
      String.fromEnvironment('INOREADER_OAUTH_CLIENT_ID');
  static const String inoreaderRedirectUri = String.fromEnvironment(
    'INOREADER_OAUTH_REDIRECT_URI',
    defaultValue: 'reeder://oauth/inoreader',
  );
  static const String inoreaderTokenExchangeUrl =
      String.fromEnvironment('INOREADER_OAUTH_TOKEN_EXCHANGE_URL');
}

/// OAuth 2.0 configuration for a specific service.
class OAuthConfig {
  /// Service handled by this configuration.
  final SyncServiceType serviceType;

  /// Service name for logging.
  final String serviceName;

  /// Public OAuth client ID.
  final String clientId;

  /// Authorization endpoint URL (HTTPS).
  final String authorizationEndpoint;

  /// Provider token endpoint URL (HTTPS).
  final String tokenEndpoint;

  /// Optional server-side token exchange URL. When set, token requests go here
  /// instead of directly to the provider so secrets stay off the client.
  final String? tokenExchangeUrl;

  /// Redirect URI registered with the service.
  final String redirectUri;

  /// OAuth scopes to request.
  final List<String> scopes;

  /// Additional query parameters for the authorization request. Standard
  /// protocol parameters (client_id, redirect_uri, state, PKCE) always win.
  final Map<String, String>? additionalParams;

  const OAuthConfig({
    required this.serviceType,
    required this.serviceName,
    required this.clientId,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.tokenExchangeUrl,
    required this.redirectUri,
    this.scopes = const [],
    this.additionalParams,
  });

  /// Returns the configured OAuth setup for [type], or `null` when required
  /// public configuration is missing or invalid so callers degrade safely.
  static OAuthConfig? forService(SyncServiceType type) {
    switch (type) {
      case SyncServiceType.feedly:
        return feedly();
      case SyncServiceType.inoreader:
        return inoreader();
      default:
        return null;
    }
  }

  /// Feedly OAuth configuration.
  static OAuthConfig? feedly({
    String? clientId,
    String? redirectUri,
    String? tokenExchangeUrl,
  }) {
    return _configured(
      serviceType: SyncServiceType.feedly,
      serviceName: 'Feedly',
      clientId: clientId ?? OAuthBuildConfig.feedlyClientId,
      redirectUri: redirectUri ?? OAuthBuildConfig.feedlyRedirectUri,
      tokenExchangeUrl:
          tokenExchangeUrl ?? OAuthBuildConfig.feedlyTokenExchangeUrl,
      authorizationEndpoint: 'https://cloud.feedly.com/v3/auth/auth',
      tokenEndpoint: 'https://cloud.feedly.com/v3/auth/token',
      scopes: const ['https://cloud.feedly.com/subscriptions'],
    );
  }

  /// Inoreader OAuth configuration.
  static OAuthConfig? inoreader({
    String? clientId,
    String? redirectUri,
    String? tokenExchangeUrl,
  }) {
    return _configured(
      serviceType: SyncServiceType.inoreader,
      serviceName: 'Inoreader',
      clientId: clientId ?? OAuthBuildConfig.inoreaderClientId,
      redirectUri: redirectUri ?? OAuthBuildConfig.inoreaderRedirectUri,
      tokenExchangeUrl:
          tokenExchangeUrl ?? OAuthBuildConfig.inoreaderTokenExchangeUrl,
      authorizationEndpoint: 'https://www.inoreader.com/oauth2/auth',
      tokenEndpoint: 'https://www.inoreader.com/oauth2/token',
      scopes: const ['read', 'write'],
    );
  }

  static OAuthConfig? _configured({
    required SyncServiceType serviceType,
    required String serviceName,
    required String clientId,
    required String redirectUri,
    required String? tokenExchangeUrl,
    required String authorizationEndpoint,
    required String tokenEndpoint,
    required List<String> scopes,
  }) {
    final id = clientId.trim();
    final redirect = redirectUri.trim();
    final exchange = tokenExchangeUrl?.trim();
    if (id.isEmpty ||
        !_isHttpsUrl(authorizationEndpoint) ||
        !_isHttpsUrl(tokenEndpoint)) {
      return null;
    }
    final parsedRedirect = Uri.tryParse(redirect);
    if (redirect.isEmpty ||
        parsedRedirect == null ||
        parsedRedirect.scheme.isEmpty) {
      return null;
    }
    if (exchange != null && exchange.isNotEmpty && !_isHttpsUrl(exchange)) {
      return null;
    }
    return OAuthConfig(
      serviceType: serviceType,
      serviceName: serviceName,
      clientId: id,
      authorizationEndpoint: authorizationEndpoint,
      tokenEndpoint: tokenEndpoint,
      tokenExchangeUrl: exchange == null || exchange.isEmpty ? null : exchange,
      redirectUri: redirect,
      scopes: scopes,
    );
  }

  static bool _isHttpsUrl(String url) => Uri.tryParse(url)?.scheme == 'https';

  static bool isHttpsUrl(String url) => _isHttpsUrl(url);
}

/// Per-login OAuth state and PKCE verifier.
///
/// Kept in memory only: the callback must come from the same login attempt.
class OAuthAuthorizationSession {
  /// Opaque CSRF state sent to the authorization endpoint.
  final String state;

  /// PKCE code verifier kept secret until token exchange.
  final String codeVerifier;

  /// SHA-256 PKCE challenge derived from [codeVerifier].
  final String codeChallenge;

  /// Full authorization URL to open for the user.
  final Uri authorizationUri;

  const OAuthAuthorizationSession({
    required this.state,
    required this.codeVerifier,
    required this.codeChallenge,
    required this.authorizationUri,
  });

  /// Builds a fresh authorization request with random state and S256 PKCE.
  static OAuthAuthorizationSession create(
    OAuthConfig config, {
    Random? random,
  }) {
    final rng = random ?? Random.secure();
    final verifier = _randomToken(rng, 32);
    final state = _randomToken(rng, 24);
    final challenge = base64UrlEncode(
      sha256.convert(utf8.encode(verifier)).bytes,
    ).replaceAll('=', '');

    final uri = Uri.parse(config.authorizationEndpoint).replace(
      queryParameters: {
        ...?config.additionalParams,
        'client_id': config.clientId,
        'redirect_uri': config.redirectUri,
        'response_type': 'code',
        'scope': config.scopes.join(' '),
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      },
    );

    return OAuthAuthorizationSession(
      state: state,
      codeVerifier: verifier,
      codeChallenge: challenge,
      authorizationUri: uri,
    );
  }

  static String _randomToken(Random random, int byteCount) {
    final bytes = List<int>.generate(byteCount, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}

/// OAuth 2.0 authorization code + PKCE flow handler.
///
/// Supports:
/// - Authorization URL generation with state and S256 PKCE
/// - Strict callback validation (redirect URI + state + error/code)
/// - Token exchange and refresh without embedding secrets on the client
class OAuthHandler {
  final DioClient _client;
  final OAuthConfig? Function(SyncServiceType) _configFor;

  OAuthHandler({
    DioClient? client,
    OAuthConfig? Function(SyncServiceType)? configFor,
  })  : _client = client ?? DioClient.instance,
        _configFor = configFor ?? OAuthConfig.forService;

  /// Creates a fresh authorization request for [config].
  OAuthAuthorizationSession beginAuthorization(
    OAuthConfig config, {
    Random? random,
  }) {
    return OAuthAuthorizationSession.create(config, random: random);
  }

  /// Whether [callbackUri] exactly matches the configured redirect URI.
  static bool matchesRedirectUri(OAuthConfig config, Uri callbackUri) {
    final expected = Uri.tryParse(config.redirectUri);
    if (expected == null) return false;
    return callbackUri.scheme == expected.scheme &&
        callbackUri.host == expected.host &&
        callbackUri.path == expected.path &&
        callbackUri.port == expected.port &&
        callbackUri.userInfo == expected.userInfo;
  }

  /// Validates an authorization callback and returns the authorization code.
  ///
  /// Rejects wrong redirects, missing/mismatched state, duplicate parameters,
  /// provider errors and missing codes.
  String validateCallback(
    OAuthConfig config,
    OAuthAuthorizationSession session,
    Uri callbackUri,
  ) {
    if (!matchesRedirectUri(config, callbackUri)) {
      throw const OAuthException('OAuth callback redirect URI does not match');
    }

    final states = callbackUri.queryParametersAll['state'];
    if (states == null ||
        states.length != 1 ||
        !_constantTimeEquals(states.single, session.state)) {
      throw const OAuthException('Invalid OAuth state');
    }

    final errors = callbackUri.queryParametersAll['error'];
    if (errors != null && errors.isNotEmpty) {
      final descriptions = callbackUri.queryParametersAll['error_description'];
      final description = descriptions != null && descriptions.isNotEmpty
          ? descriptions.first
          : null;
      final errorCode = errors.length == 1 ? errors.single : 'invalid_request';
      throw OAuthException(description ?? 'Authorization failed: $errorCode');
    }

    final codes = callbackUri.queryParametersAll['code'];
    if (codes == null || codes.length != 1 || codes.single.trim().isEmpty) {
      throw const OAuthException('Missing authorization code');
    }
    return codes.single;
  }

  /// Exchanges an authorization code for tokens using PKCE (no client secret).
  Future<OAuthTokenResult> exchangeCode(
    OAuthConfig config,
    OAuthAuthorizationSession session,
    String authorizationCode,
  ) async {
    final code = authorizationCode.trim();
    if (code.isEmpty) {
      throw const OAuthException('Missing authorization code');
    }
    return _requestToken(
      config,
      {
        'grant_type': 'authorization_code',
        'code': code,
        'client_id': config.clientId,
        'redirect_uri': config.redirectUri,
        'code_verifier': session.codeVerifier,
      },
    );
  }

  /// Refreshes an expired access token using a refresh token.
  Future<OAuthTokenResult> refreshAccessToken(
    OAuthConfig config,
    String refreshToken,
  ) async {
    final token = refreshToken.trim();
    if (token.isEmpty) {
      throw const OAuthException('Missing refresh token');
    }
    return _requestToken(
      config,
      {
        'grant_type': 'refresh_token',
        'refresh_token': token,
        'client_id': config.clientId,
      },
    );
  }

  /// Returns refreshed credentials, or `null` when no refresh is needed or
  /// possible (non-OAuth service, no refresh token, or missing config).
  Future<SyncCredentials?> refreshCredentials(
    SyncCredentials credentials, {
    bool force = false,
  }) async {
    if (!credentials.serviceType.usesOAuth) return null;
    final refreshToken = credentials.refreshToken;
    if (refreshToken == null || refreshToken.trim().isEmpty) return null;
    if (!force && !credentials.isTokenExpired) return null;
    final config = _configFor(credentials.serviceType);
    if (config == null) return null;

    final result = await refreshAccessToken(config, refreshToken);
    return credentials.copyWithTokens(
      accessToken: result.accessToken,
      refreshToken: result.refreshToken,
      tokenExpiresAt: result.expiresAt,
      clearExpiry: result.expiresAt == null,
    );
  }

  Future<OAuthTokenResult> _requestToken(
    OAuthConfig config,
    Map<String, String> data,
  ) async {
    final endpoint = config.tokenExchangeUrl ?? config.tokenEndpoint;
    if (!OAuthConfig.isHttpsUrl(endpoint) ||
        !OAuthConfig.isHttpsUrl(config.authorizationEndpoint)) {
      throw const OAuthException('OAuth endpoints must use HTTPS');
    }

    developer.log(
      'Requesting OAuth tokens for ${config.serviceName}',
      name: 'Reeder.OAuth',
    );

    try {
      final response = await _client.post<Map<String, dynamic>>(
        endpoint,
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
        ),
      );
      final body = response.data;
      if (body == null) {
        throw const OAuthException('No token data in response');
      }
      return _parseTokenResponse(body);
    } on DioException catch (e) {
      developer.log(
        'Token request failed for ${config.serviceName}: ${e.message}',
        name: 'Reeder.OAuth',
        level: 1000,
      );
      throw OAuthException(
        'Token request failed for ${config.serviceName}',
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// Parses a token response from the OAuth server.
  OAuthTokenResult _parseTokenResponse(Map<String, dynamic> data) {
    final accessToken = data['access_token'];
    if (accessToken is! String || accessToken.trim().isEmpty) {
      throw const OAuthException('No access_token in response');
    }

    final rawExpiresIn = data['expires_in'];
    final expiresInSeconds = rawExpiresIn is int
        ? rawExpiresIn
        : rawExpiresIn is num
            ? rawExpiresIn.toInt()
            : rawExpiresIn is String
                ? int.tryParse(rawExpiresIn)
                : null;
    final expiresAt = expiresInSeconds != null
        ? DateTime.now().add(Duration(seconds: expiresInSeconds))
        : null;

    final refreshToken = data['refresh_token'];

    return OAuthTokenResult(
      accessToken: accessToken,
      refreshToken: refreshToken is String ? refreshToken : null,
      expiresAt: expiresAt,
      tokenType: data['token_type'] as String? ?? 'Bearer',
    );
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }
}

/// Result of an OAuth token exchange or refresh.
class OAuthTokenResult {
  /// The access token.
  final String accessToken;

  /// The refresh token (may be null if not provided).
  final String? refreshToken;

  /// When the access token expires.
  final DateTime? expiresAt;

  /// Token type (usually "Bearer").
  final String tokenType;

  const OAuthTokenResult({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.tokenType = 'Bearer',
  });

  /// Converts to [SyncCredentials] for storage.
  SyncCredentials toCredentials(SyncServiceType serviceType) {
    return SyncCredentials(
      serviceType: serviceType,
      accessToken: accessToken,
      refreshToken: refreshToken,
      tokenExpiresAt: expiresAt,
    );
  }
}

/// Exception thrown during OAuth operations.
class OAuthException implements Exception {
  final String message;
  final int? statusCode;

  const OAuthException(this.message, {this.statusCode});

  @override
  String toString() => 'OAuthException: $message (status: $statusCode)';
}
