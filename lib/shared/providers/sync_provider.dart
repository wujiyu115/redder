import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';
import '../../data/datasources/local/sync_local_ds.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/services/auth/auth_service.dart';
import '../../data/services/sync/feedbin_sync_service.dart';
import '../../data/services/sync/feedly_sync_service.dart';
import '../../data/services/sync/freshrss_sync_service.dart';
import '../../data/services/sync/inoreader_sync_service.dart';
import '../../data/services/sync/reader_sync_service.dart';
import '../../data/services/sync/sync_bridge.dart';
import '../../data/services/sync/sync_engine.dart';
import '../../data/services/sync/sync_models.dart';
import '../../data/services/sync/sync_queue.dart';
import '../../data/services/sync/sync_service.dart';
import '../../data/services/sync/sync_service_registry.dart';
import 'account_provider.dart';

/// Provider for the [SyncRepository] singleton.
final syncRepositoryProvider = Provider<SyncRepository>((ref) {
  return SyncRepository();
});

/// Provider for the [AuthService] singleton.
final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService();
});

/// Provider for the [SyncServiceRegistry] singleton.
///
/// Registers all available sync service factories so that
/// [SyncAccountsNotifier] can authenticate against them.
final syncServiceRegistryProvider = Provider<SyncServiceRegistry>((ref) {
  final registry = SyncServiceRegistry();
  registry.registerFactory(SyncServiceType.feedbin, FeedbinSyncService.new);
  registry.registerFactory(SyncServiceType.feedly, FeedlySyncService.new);
  registry.registerFactory(SyncServiceType.inoreader, InoreaderSyncService.new);
  registry.registerFactory(SyncServiceType.freshRss, FreshRssSyncService.new);
  registry.registerFactory(SyncServiceType.reader, ReaderSyncService.new);
  return registry;
});

/// Provider for all sync accounts.
final syncAccountsProvider = StateNotifierProvider<SyncAccountsNotifier,
    AsyncValue<List<SyncAccountInfo>>>(
  (ref) => SyncAccountsNotifier(ref),
);

/// Provider for the currently active sync account.
final activeSyncAccountProvider = FutureProvider<SyncAccountInfo?>((ref) {
  final repo = ref.watch(syncRepositoryProvider);
  return repo.getActiveAccount();
});

/// Provider for available sync services metadata.
final availableSyncServicesProvider = Provider<List<SyncServiceInfo>>((ref) {
  final registry = ref.watch(syncServiceRegistryProvider);
  return registry.availableServices;
});

/// Provider for the [SyncLocalDataSource] singleton.
final syncLocalDataSourceProvider = Provider<SyncLocalDataSource>((ref) {
  return SyncLocalDataSource();
});

/// Provider for the [SyncQueue] singleton.
final syncQueueProvider = Provider<SyncQueue>((ref) {
  final syncLocalDs = ref.watch(syncLocalDataSourceProvider);
  return SyncQueue(syncLocalDs);
});

/// Provider for the [SyncEngine] singleton.
final syncEngineProvider = Provider<SyncEngine>((ref) {
  final registry = ref.watch(syncServiceRegistryProvider);
  final syncLocalDs = ref.watch(syncLocalDataSourceProvider);
  final syncQueue = ref.watch(syncQueueProvider);
  return SyncEngine(
    registry: registry,
    localDataSource: syncLocalDs,
    syncQueue: syncQueue,
  );
});

/// Provider for the [SyncBridge] singleton.
///
/// Provides a unified interface for local operations with remote sync.
final syncBridgeProvider = Provider<SyncBridge>((ref) {
  return SyncBridge(
    feedRepo: FeedRepository(),
    articleRepo: ArticleRepository(),
    syncLocalDs: ref.watch(syncLocalDataSourceProvider),
    syncEngine: ref.watch(syncEngineProvider),
    registry: ref.watch(syncServiceRegistryProvider),
    syncQueue: ref.watch(syncQueueProvider),
  );
});

/// Provider for sync status stream.
final syncStatusProvider = StreamProvider<SyncStatus>((ref) {
  final engine = ref.watch(syncEngineProvider);
  return Stream.multi((controller) {
    final subscription = engine.syncStatusStream.listen(
      controller.addSync,
      onError: controller.addErrorSync,
      onDone: controller.closeSync,
    );
    controller.onCancel = subscription.cancel;
    controller.addSync(engine.currentStatus);
  });
});

/// Binds [service] to [accountId] when it writes account-scoped local rows.
void _bindAccount(SyncService service, int accountId) {
  // Pattern match instead of `is`: Dart does not promote a value of the
  // unrelated `SyncService` type to this capability interface.
  if (service case final AccountScopedSyncService bound) {
    bound.bindAccount(accountId);
  }
}

/// Notifier that manages sync accounts state.
class SyncAccountsNotifier
    extends StateNotifier<AsyncValue<List<SyncAccountInfo>>> {
  static const _log = AppLogger('Sync');

  final Ref _ref;
  late final SyncRepository _repository;
  late final AuthService _authService;

  SyncAccountsNotifier(this._ref) : super(const AsyncValue.loading()) {
    _repository = _ref.read(syncRepositoryProvider);
    _authService = _ref.read(authServiceProvider);
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    _log.info('_loadAccounts: loading accounts');
    try {
      final accounts = await _repository.getAccounts();
      state = AsyncValue.data(accounts);
      _log.info('_loadAccounts: loaded ${accounts.length} accounts');
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Adds a new sync account with credentials.
  ///
  /// Validates credentials by calling [SyncService.authenticate] before
  /// persisting. If authentication fails, the account and credentials
  /// are cleaned up and an exception is thrown.
  Future<void> addAccount(
    SyncServiceType serviceType,
    SyncCredentials credentials, {
    String? serverUrl,
    String? username,
  }) async {
    _log.info(
        'addAccount: starting for ${serviceType.displayName} (user: $username)');
    int? accountId;
    bool accountCleaned = false;
    try {
      accountId = await _repository.addAccount(
        serviceType,
        serverUrl: serverUrl,
        username: username,
      );
      _log.info('addAccount: account created with id=$accountId');

      await _authService.saveCredentials(accountId, credentials);
      _log.info('addAccount: credentials saved for account $accountId');

      // Verify credentials against the remote service
      final registry = _ref.read(syncServiceRegistryProvider);
      final syncService = registry.createService(serviceType);
      if (syncService != null) {
        _log.info(
            'addAccount: authenticating with ${serviceType.displayName}…');
        final authenticated = await syncService.authenticate(credentials);
        if (!authenticated) {
          _log.warning(
              'addAccount: authentication failed for account $accountId, cleaning up');
          await _repository.removeAccount(accountId);
          accountCleaned = true;
          throw Exception(
              'Authentication failed. Please check your credentials.');
        }
        _log.info(
            'addAccount: authentication succeeded for account $accountId');

        // Bind the service to the account and trigger full sync to write data
        // to the local DB
        _bindAccount(syncService, accountId);

        await _performFullSync(syncService, accountId);
      } else {
        _log.warning(
            'addAccount: no SyncService registered for ${serviceType.displayName}, skipping verification');
      }

      await _ref.read(accountSwitchProvider.notifier).switchAccount(accountId);
      registry.clearActiveService();
      if (syncService != null) registry.activateService(syncService);
      _log.info('addAccount: account $accountId set as active');

      await _loadAccounts();
    } catch (e, st) {
      _log.error('addAccount: failed for ${serviceType.displayName}',
          error: e, stackTrace: st);
      if (accountId != null && !accountCleaned) {
        try {
          await _repository.removeAccount(accountId);
          _log.info('addAccount: cleaned up partial account $accountId');
        } catch (cleanupError) {
          _log.error('addAccount: cleanup failed for account $accountId',
              error: cleanupError);
        }
      }
      state = AsyncValue.error(e, st);
      rethrow;
    }
  }

  /// Performs a full sync using the sync service's fullSync method.
  ///
  /// This replaces the old _syncRemoteFeeds approach by delegating to
  /// the sync service's fullSync which now writes data to the local database
  /// with proper accountId association.
  Future<void> _performFullSync(SyncService syncService, int accountId) async {
    try {
      _log.info('_performFullSync: starting full sync for account $accountId');

      // Bind the service to the account it is about to write for
      _bindAccount(syncService, accountId);

      // Trigger full sync which now writes to local DB
      final result = await syncService.fullSync();
      _log.info('_performFullSync: completed — $result');

      // No manual invalidation here: `activeAccountIdProvider` and
      // `activeAccountInfoProvider` already watch `syncAccountsProvider`, so
      // they refresh themselves once `addAccount` updates the account list.
      // Invalidating them from inside this notifier while it is still
      // notifying threw CircularDependencyError on device.
    } catch (e) {
      // Don't fail the entire addAccount flow if sync fails
      _log.error('_performFullSync: failed for account $accountId', error: e);
    }
  }

  /// Updates an existing sync account's credentials and details.
  ///
  /// Validates the new credentials by calling [SyncService.authenticate]
  /// before persisting. If authentication fails, the previous credentials
  /// are restored and an exception is thrown.
  Future<void> updateAccount(
    int accountId,
    SyncCredentials credentials, {
    String? serverUrl,
    String? username,
  }) async {
    _log.info(
        'updateAccount: starting for account $accountId (user: $username)');

    final previousCredentials = await _authService.getCredentials(accountId);

    try {
      final registry = _ref.read(syncServiceRegistryProvider);
      final syncService = registry.createService(credentials.serviceType);
      if (syncService != null && !await syncService.authenticate(credentials)) {
        throw Exception('Authentication failed. Please check your credentials.');
      }

      await _authService.saveCredentials(accountId, credentials);
      try {
        await _repository.updateAccount(
          accountId,
          serverUrl: serverUrl,
          username: username,
        );
      } catch (_) {
        if (previousCredentials == null) {
          await _authService.deleteCredentials(accountId);
        } else {
          await _authService.saveCredentials(accountId, previousCredentials);
        }
        rethrow;
      }

      if (syncService != null) {
        _bindAccount(syncService, accountId);
        final activeAccount = await _repository.getActiveAccount();
        if (activeAccount?.id == accountId) {
          registry.activateService(syncService);
        }
        await _performFullSync(syncService, accountId);
      }

      await _loadAccounts();
      _log.info('updateAccount: completed successfully for account $accountId');
    } catch (e, st) {
      _log.error('updateAccount: failed for account $accountId',
          error: e, stackTrace: st);
      state = AsyncValue.error(e, st);
      rethrow;
    }
  }

  /// Removes a sync account.
  Future<void> removeAccount(int accountId) async {
    _log.info('removeAccount: removing account $accountId');
    try {
      final wasActive = (await _repository.getActiveAccount())?.id == accountId;
      await _repository.removeAccount(accountId);
      if (wasActive && await _repository.getActiveAccount() == null) {
        _ref.read(syncServiceRegistryProvider).clearActiveService();
        await _ref.read(accountSwitchProvider.notifier).clearActiveAccount();
      }
      await _loadAccounts();
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Sets an account as active and triggers global data refresh.
  Future<void> setActiveAccount(int accountId) async {
    _log.info('setActiveAccount: setting account $accountId as active');
    try {
      final account = await _repository.getAccountById(accountId);
      if (account == null) return;

      final registry = _ref.read(syncServiceRegistryProvider);
      final service = registry.createService(account.serviceType);
      var authenticated = false;
      if (service != null) {
        _bindAccount(service, accountId);
        try {
          final credentials = await _authService.getCredentials(accountId);
          authenticated = credentials != null && await service.authenticate(credentials);
        } catch (e) {
          _log.warning('setActiveAccount: authentication deferred for account $accountId');
        }
      }

      await _ref.read(accountSwitchProvider.notifier).switchAccount(accountId);
      registry.clearActiveService();
      if (authenticated && service != null) registry.activateService(service);

      await _loadAccounts();
      _log.info(
          'setActiveAccount: account $accountId set as active successfully');
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Refreshes the accounts list.
  Future<void> refreshAccounts() {
    _log.info('refreshAccounts: refreshing accounts list');
    return _loadAccounts();
  }
}
