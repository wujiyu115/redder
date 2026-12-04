import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/sync_repository.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/sync/local_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_service_registry.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

class _MemoryAuthService extends AuthService {
  final _credentials = <int, SyncCredentials>{};

  @override
  Future<SyncCredentials?> getCredentials(int accountId) async =>
      _credentials[accountId];

  @override
  Future<void> saveCredentials(
      int accountId, SyncCredentials credentials) async {
    _credentials[accountId] = credentials;
  }
}

class _ReaderSession extends LocalSyncService {
  String? username;

  @override
  SyncServiceType get serviceType => SyncServiceType.reader;

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    username = credentials.username;
    return true;
  }

  @override
  Future<SyncResult> fullSync() async => SyncResult.empty();
}

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test(
      'switching Reader accounts and editing an inactive account isolate sessions',
      () async {
    final auth = _MemoryAuthService();
    final repo = SyncRepository(authService: auth);
    final registry = SyncServiceRegistry()
      ..registerFactory(SyncServiceType.reader, _ReaderSession.new);
    final container = ProviderContainer(overrides: [
      authServiceProvider.overrideWithValue(auth),
      syncRepositoryProvider.overrideWithValue(repo),
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
    addTearDown(container.dispose);

    Future<int> createAccount(String name) async {
      final id = await repo.addAccount(SyncServiceType.reader, username: name);
      await auth.saveCredentials(
        id,
        SyncCredentials(serviceType: SyncServiceType.reader, username: name),
      );
      return id;
    }

    final first = await createAccount('first');
    final second = await createAccount('second');
    final accounts = container.read(syncAccountsProvider.notifier);

    await accounts.setActiveAccount(first);
    final firstSession = registry.activeService! as _ReaderSession;
    await accounts.setActiveAccount(second);
    final secondSession = registry.activeService! as _ReaderSession;
    expect(firstSession.username, 'first');
    expect(secondSession.username, 'second');
    expect(secondSession, isNot(same(firstSession)));

    await accounts.updateAccount(
      first,
      const SyncCredentials(
          serviceType: SyncServiceType.reader, username: 'updated'),
    );
    expect(registry.activeService, same(secondSession));
    expect(secondSession.username, 'second');
    expect((await repo.getActiveAccount())?.id, second);
  });
}
