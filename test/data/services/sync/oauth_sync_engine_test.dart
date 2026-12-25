import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/auth/oauth_handler.dart';
import 'package:reeder/data/services/sync/sync_engine.dart';
import 'package:reeder/data/services/sync/sync_models.dart';

import '../../../test_mocks.mocks.dart';

class _MemoryAuthService extends AuthService {
  SyncCredentials? stored;

  _MemoryAuthService(this.stored);

  @override
  Future<SyncCredentials?> getCredentials(int accountId) async => stored;

  @override
  Future<void> saveCredentials(
      int accountId, SyncCredentials credentials) async {
    stored = credentials;
  }
}

class _FakeOAuthHandler extends OAuthHandler {
  int refreshCalls = 0;
  final SyncCredentials? Function(SyncCredentials credentials, bool force)
      onRefresh;

  _FakeOAuthHandler(this.onRefresh, {required MockDioClient client})
      : super(client: client);

  @override
  Future<SyncCredentials?> refreshCredentials(
    SyncCredentials credentials, {
    bool force = false,
  }) async {
    refreshCalls++;
    return onRefresh(credentials, force);
  }
}

void main() {
  test('restores OAuth accounts with refreshed tokens and persists them',
      () async {
    final expired = SyncCredentials(
      serviceType: SyncServiceType.feedly,
      accessToken: 'expired-access',
      refreshToken: 'refresh-token',
      tokenExpiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    final fresh = expired.copyWithTokens(
      accessToken: 'fresh-access',
      refreshToken: 'fresh-refresh',
      tokenExpiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    final auth = _MemoryAuthService(expired);
    final registry = MockSyncServiceRegistry();
    final localDataSource = MockSyncLocalDataSource();
    final syncQueue = MockSyncQueue();
    final service = MockSyncService();
    final connectivity = MockConnectivity();
    final oauth = _FakeOAuthHandler(
      (credentials, force) {
        expect(force, isFalse);
        expect(credentials.accessToken, 'expired-access');
        return fresh;
      },
      client: MockDioClient(),
    );

    final account = SyncAccount(
      id: 7,
      serviceType: SyncServiceType.feedly.index,
      serverUrl: null,
      username: null,
      isActive: true,
      lastSyncAt: null,
      syncState: null,
      createdAt: DateTime(2024, 1, 1),
    );
    when(localDataSource.getActiveAccount()).thenAnswer((_) async => account);
    when(registry.activeService).thenReturn(null);
    when(registry.getService(SyncServiceType.feedly)).thenReturn(service);
    when(registry.setActiveService(SyncServiceType.feedly)).thenReturn(true);
    when(service.isAuthenticated).thenReturn(false);
    when(service.authenticate(any)).thenAnswer((_) async => true);
    when(service.serviceName).thenReturn('Feedly');
    when(connectivity.checkConnectivity())
        .thenAnswer((_) async => [ConnectivityResult.wifi]);

    final engine = SyncEngine(
      registry: registry,
      localDataSource: localDataSource,
      syncQueue: syncQueue,
      connectivity: connectivity,
      authService: auth,
      oauthHandler: oauth,
    );
    addTearDown(engine.dispose);

    expect(await engine.ensureActiveService(), isTrue);
    expect(oauth.refreshCalls, 1);
    expect(auth.stored?.accessToken, 'fresh-access');
    expect(auth.stored?.refreshToken, 'fresh-refresh');

    final captured = verify(service.authenticate(captureAny)).captured;
    expect((captured.single as SyncCredentials).accessToken, 'fresh-access');
  });
}
