import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/data/services/auth/oauth_handler.dart';
import 'package:reeder/data/services/sync/sync_models.dart';

import '../../../test_mocks.mocks.dart';

OAuthAuthorizationSession _sessionFor(OAuthConfig config) =>
    OAuthHandler().beginAuthorization(config);

void main() {
  group('OAuthConfig', () {
    test('is unavailable without a public client id', () {
      expect(OAuthConfig.feedly(clientId: ''), isNull);
      expect(OAuthConfig.inoreader(clientId: '   '), isNull);
      expect(OAuthConfig.forService(SyncServiceType.feedbin), isNull);
      expect(OAuthConfig.forService(SyncServiceType.local), isNull);
    });

    test('exposes safe public defaults when configured', () {
      final config = OAuthConfig.feedly(clientId: 'public-client');

      expect(config, isNotNull);
      expect(config!.serviceType, SyncServiceType.feedly);
      expect(config.clientId, 'public-client');
      expect(config.authorizationEndpoint, startsWith('https://'));
      expect(config.tokenEndpoint, startsWith('https://'));
      expect(config.redirectUri, 'reeder://oauth/feedly');
      expect(config.scopes, ['https://cloud.feedly.com/subscriptions']);
      expect(config.tokenExchangeUrl, isNull);
    });

    test('accepts an HTTPS server-side exchange URL only', () {
      expect(
        OAuthConfig.inoreader(
          clientId: 'client',
          tokenExchangeUrl: 'https://auth.example.com/oauth/token',
        )!
            .tokenExchangeUrl,
        'https://auth.example.com/oauth/token',
      );
      expect(
        OAuthConfig.inoreader(
          clientId: 'client',
          tokenExchangeUrl: 'http://auth.example.com/oauth/token',
        ),
        isNull,
      );
    });

    test('rejects an invalid redirect URI', () {
      expect(OAuthConfig.feedly(clientId: 'client', redirectUri: ''), isNull);
      expect(
        OAuthConfig.feedly(clientId: 'client', redirectUri: 'no-scheme'),
        isNull,
      );
    });
  });

  group('OAuthAuthorizationSession', () {
    late OAuthConfig config;

    setUp(() {
      config = OAuthConfig.feedly(clientId: 'public-client')!;
    });

    test('builds an authorization URL with state and S256 PKCE', () {
      final session = _sessionFor(config);
      final params = session.authorizationUri.queryParameters;

      expect(session.authorizationUri.origin, 'https://cloud.feedly.com');
      expect(params['client_id'], 'public-client');
      expect(params['redirect_uri'], 'reeder://oauth/feedly');
      expect(params['response_type'], 'code');
      expect(params['scope'], 'https://cloud.feedly.com/subscriptions');
      expect(params['state'], session.state);
      expect(params['code_challenge_method'], 'S256');
      expect(params['code_challenge'], session.codeChallenge);
      expect(params.containsKey('client_secret'), isFalse);
      expect(session.codeVerifier.length, greaterThanOrEqualTo(43));

      final expectedChallenge = base64UrlEncode(
        sha256.convert(utf8.encode(session.codeVerifier)).bytes,
      ).replaceAll('=', '');
      expect(session.codeChallenge, expectedChallenge);
    });

    test('generates distinct state and verifier per attempt', () {
      final first = _sessionFor(config);
      final second = _sessionFor(config);

      expect(first.state, isNot(second.state));
      expect(first.codeVerifier, isNot(second.codeVerifier));
    });

    test('standard parameters cannot be overridden by additional params', () {
      const configWithExtra = OAuthConfig(
        serviceType: SyncServiceType.feedly,
        serviceName: 'Feedly',
        clientId: 'public-client',
        authorizationEndpoint: 'https://cloud.feedly.com/v3/auth/auth',
        tokenEndpoint: 'https://cloud.feedly.com/v3/auth/token',
        redirectUri: 'reeder://oauth/feedly',
        additionalParams: {'state': 'attacker', 'prompt': 'consent'},
      );
      final session = _sessionFor(configWithExtra);

      expect(session.authorizationUri.queryParameters['state'], session.state);
      expect(session.authorizationUri.queryParameters['prompt'], 'consent');
    });
  });

  group('OAuth callback validation', () {
    late OAuthConfig config;
    late OAuthAuthorizationSession session;
    late OAuthHandler handler;

    setUp(() {
      config = OAuthConfig.inoreader(clientId: 'public-client')!;
      handler = OAuthHandler();
      session = handler.beginAuthorization(config);
    });

    test('returns the code for a valid callback', () {
      final callback = Uri.parse(
        'reeder://oauth/inoreader?code=auth-code&state=${session.state}',
      );

      expect(handler.validateCallback(config, session, callback), 'auth-code');
    });

    test('rejects a callback with a different redirect uri', () {
      for (final uri in [
        'https://oauth/inoreader?code=x&state=${session.state}',
        'reeder://evil/inoreader?code=x&state=${session.state}',
        'reeder://oauth/feedly?code=x&state=${session.state}',
        'reeder://oauth/inoreader/extra?code=x&state=${session.state}',
      ]) {
        expect(
          () => handler.validateCallback(config, session, Uri.parse(uri)),
          throwsA(isA<OAuthException>()),
          reason: uri,
        );
      }
    });

    test('rejects missing, duplicate or mismatched state', () {
      for (final query in [
        'code=x',
        'code=x&state=wrong',
        'code=x&state=${session.state}&state=${session.state}',
      ]) {
        expect(
          () => handler.validateCallback(
            config,
            session,
            Uri.parse('reeder://oauth/inoreader?$query'),
          ),
          throwsA(isA<OAuthException>()),
          reason: query,
        );
      }
    });

    test('surfaces provider errors after state validation', () {
      final callback = Uri.parse(
        'reeder://oauth/inoreader?error=access_denied'
        '&error_description=User%20denied&state=${session.state}',
      );

      expect(
        () => handler.validateCallback(config, session, callback),
        throwsA(
          isA<OAuthException>().having(
            (e) => e.message,
            'message',
            contains('User denied'),
          ),
        ),
      );
    });

    test('rejects a missing or empty code', () {
      for (final query in [
        'state=${session.state}',
        'code=&state=${session.state}',
        'code=a&code=b&state=${session.state}',
      ]) {
        expect(
          () => handler.validateCallback(
            config,
            session,
            Uri.parse('reeder://oauth/inoreader?$query'),
          ),
          throwsA(isA<OAuthException>()),
          reason: query,
        );
      }
    });
  });

  group('OAuth token exchange', () {
    late MockDioClient mockClient;
    late OAuthHandler handler;
    late OAuthConfig config;
    late OAuthAuthorizationSession session;

    setUp(() {
      mockClient = MockDioClient();
      handler = OAuthHandler(client: mockClient);
      config = OAuthConfig.inoreader(clientId: 'public-client')!;
      session = handler.beginAuthorization(config);
    });

    test('sends PKCE verifier and no client secret on code exchange', () async {
      when(mockClient.post<Map<String, dynamic>>(
        any,
        data: anyNamed('data'),
        options: anyNamed('options'),
      )).thenAnswer((_) async => Response(
            requestOptions: RequestOptions(path: config.tokenEndpoint),
            statusCode: 200,
            data: {
              'access_token': 'access',
              'refresh_token': 'refresh',
              'expires_in': 3600,
            },
          ));

      final result = await handler.exchangeCode(config, session, 'auth-code');

      final captured = verify(mockClient.post<Map<String, dynamic>>(
        captureAny,
        data: captureAnyNamed('data'),
        options: anyNamed('options'),
      )).captured;
      expect(captured[0], config.tokenEndpoint);
      final body = captured[1] as Map<String, dynamic>;
      expect(body['grant_type'], 'authorization_code');
      expect(body['code'], 'auth-code');
      expect(body['client_id'], 'public-client');
      expect(body['redirect_uri'], 'reeder://oauth/inoreader');
      expect(body['code_verifier'], session.codeVerifier);
      expect(body.containsKey('client_secret'), isFalse);

      expect(result.accessToken, 'access');
      expect(result.refreshToken, 'refresh');
      expect(result.expiresAt, isNotNull);
    });

    test('uses a configured server exchange URL without adding secrets',
        () async {
      final proxied = OAuthConfig.inoreader(
        clientId: 'public-client',
        tokenExchangeUrl: 'https://auth.example.com/oauth/token',
      )!;
      when(mockClient.post<Map<String, dynamic>>(
        any,
        data: anyNamed('data'),
        options: anyNamed('options'),
      )).thenAnswer((_) async => Response(
            requestOptions: RequestOptions(path: proxied.tokenExchangeUrl!),
            statusCode: 200,
            data: {'access_token': 'access'},
          ));

      await handler.exchangeCode(proxied, session, 'auth-code');

      final captured = verify(mockClient.post<Map<String, dynamic>>(
        captureAny,
        data: captureAnyNamed('data'),
        options: anyNamed('options'),
      )).captured;
      expect(captured[0], 'https://auth.example.com/oauth/token');
      expect(
        (captured[1] as Map<String, dynamic>).containsKey('client_secret'),
        isFalse,
      );
    });

    test('refreshes tokens with the refresh token and no secret', () async {
      when(mockClient.post<Map<String, dynamic>>(
        any,
        data: anyNamed('data'),
        options: anyNamed('options'),
      )).thenAnswer((_) async => Response(
            requestOptions: RequestOptions(path: config.tokenEndpoint),
            statusCode: 200,
            data: {'access_token': 'new-access', 'expires_in': 60},
          ));

      final result = await handler.refreshAccessToken(config, 'refresh-token');

      final captured = verify(mockClient.post<Map<String, dynamic>>(
        captureAny,
        data: captureAnyNamed('data'),
        options: anyNamed('options'),
      )).captured;
      final body = captured[1] as Map<String, dynamic>;
      expect(body['grant_type'], 'refresh_token');
      expect(body['refresh_token'], 'refresh-token');
      expect(body['client_id'], 'public-client');
      expect(body.containsKey('client_secret'), isFalse);
      expect(result.accessToken, 'new-access');
    });

    test('wraps transport failures without leaking request data', () async {
      when(mockClient.post<Map<String, dynamic>>(
        any,
        data: anyNamed('data'),
        options: anyNamed('options'),
      )).thenThrow(DioException(
        requestOptions: RequestOptions(path: config.tokenEndpoint),
        response: Response(
          requestOptions: RequestOptions(path: config.tokenEndpoint),
          statusCode: 401,
          data: {'error': 'invalid_grant'},
        ),
      ));

      expect(
        () => handler.exchangeCode(config, session, 'auth-code'),
        throwsA(
          isA<OAuthException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.toString(), 'toString',
                  isNot(contains('auth-code'))),
        ),
      );
    });
  });

  group('OAuth credential refresh', () {
    test('skips refresh when the token is not expired', () async {
      final handler = OAuthHandler(
        configFor: (_) => OAuthConfig.feedly(clientId: 'public-client'),
      );
      final credentials = SyncCredentials(
        serviceType: SyncServiceType.feedly,
        accessToken: 'access',
        refreshToken: 'refresh',
        tokenExpiresAt: DateTime.now().add(const Duration(hours: 1)),
      );

      expect(await handler.refreshCredentials(credentials), isNull);
    });

    test('returns null for unconfigured providers', () async {
      final handler = OAuthHandler(
        configFor: (_) => null,
        client: MockDioClient(),
      );
      final credentials = SyncCredentials(
        serviceType: SyncServiceType.feedly,
        accessToken: 'access',
        refreshToken: 'refresh',
        tokenExpiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );

      expect(await handler.refreshCredentials(credentials), isNull);
    });

    test('refreshes expired credentials and keeps account fields', () async {
      final mockClient = MockDioClient();
      final config = OAuthConfig.feedly(clientId: 'public-client')!;
      when(mockClient.post<Map<String, dynamic>>(
        any,
        data: anyNamed('data'),
        options: anyNamed('options'),
      )).thenAnswer((_) async => Response(
            requestOptions: RequestOptions(path: config.tokenEndpoint),
            statusCode: 200,
            data: {
              'access_token': 'fresh-access',
              'refresh_token': 'fresh-refresh',
              'expires_in': 3600,
            },
          ));
      final handler = OAuthHandler(
        client: mockClient,
        configFor: (_) => config,
      );
      final expired = SyncCredentials(
        serviceType: SyncServiceType.feedly,
        username: 'user@example.com',
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
        tokenExpiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );

      final refreshed = await handler.refreshCredentials(expired);

      expect(refreshed, isNotNull);
      expect(refreshed!.accessToken, 'fresh-access');
      expect(refreshed.refreshToken, 'fresh-refresh');
      expect(refreshed.username, 'user@example.com');
      expect(refreshed.isTokenExpired, isFalse);
    });
  });
}
