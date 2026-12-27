import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';
import '../../data/datasources/local/sync_local_ds.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/services/article_archive_service.dart';
import '../../data/services/auth/auth_service.dart';
import '../../data/services/podcast_chapter_service.dart';
import '../../data/services/json_feed_auto_publish_service.dart';
import '../../data/services/auth/oauth_handler.dart';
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
  return SyncRepository(
    archives: ref.watch(articleArchiveServiceProvider),
    chapters: ref.watch(podcastChapterServiceProvider),
  );
});

/// Provider for the [AuthService] singleton.
final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService();
});

/// Provider for per-service OAuth configuration. Returns `null` when public
/// client configuration is missing or invalid. Override this provider to
/// supply runtime configuration instead of `--dart-define` values.
final oauthConfigProvider = Provider.family<OAuthConfig?, SyncServiceType>(
  (ref, serviceType) => OAuthConfig.forService(serviceType),
);

/// Provider for OAuth flow handling.
final oauthHandlerProvider = Provider<OAuthHandler>((ref) {
  return OAuthHandler(
    configFor: (type) => ref.read(oauthConfigProvider(type)),
  );
});

final syncProgressProvider =
    StateProvider<({int accountId, int processed, int total})?>((_) => null);

/// Only announce a committed batch once, and only for the active first import.
final initialImportProvider = Provider<int?>((ref) {
  final id = ref.watch(syncProgressProvider
      .select((p) => p != null && p.processed > 0 ? p.accountId : null));
  if (id == null) return null;
  final accounts = ref.watch(syncAccountsProvider).valueOrNull;
  return accounts != null &&
          accounts.any((a) => a.id == id && a.isActive && a.lastSyncAt == null)
      ? id
      : null;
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
  registry.registerFactory(
      SyncServiceType.reader,
      () => ReaderSyncService(
            onProgress: (accountId, processed, total) {
              ref.read(syncProgressProvider.notifier).state = total == 0
                  ? null
                  : (accountId: accountId, processed: processed, total: total);
            },
          ));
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
    authService: ref.watch(authServiceProvider),
    oauthHandler: ref.watch(oauthHandlerProvider),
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
    _ref.listen(syncStatusProvider, (previous, next) {
      if (previous?.valueOrNull == SyncStatus.syncing &&
          next.valueOrNull == SyncStatus.idle) {
        unawaited(_loadAccounts());
      }
    });
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    _log.info('_loadAccounts: loading accounts');
    try {
      final accounts = await _repository.getAccounts();
      if (mounted) state = AsyncValue.data(accounts);
      _log.info('_loadAccounts: loaded ${accounts.length} accounts');
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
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
    if (serviceType == SyncServiceType.feedbin) {
      if (credentials.serviceType != serviceType ||
          credentials.username == null ||
          (username != null && username != credentials.username)) {
        throw StateError('Feedbin credentials do not match the account');
      }
      username = credentials.username;
    }
    int? accountId;
    try {
      final registry = _ref.read(syncServiceRegistryProvider);
      final syncService = registry.createService(serviceType);
      if (syncService == null || !await syncService.authenticate(credentials)) {
        throw StateError('Authentication failed');
      }
      accountId = await _repository.addAccount(
        serviceType,
        serverUrl: serverUrl,
        username: username,
      );
      _log.info('addAccount: account created with id=$accountId');

      await _authService.saveCredentials(accountId, credentials);
      _log.info('addAccount: credentials saved for account $accountId');

      _bindAccount(syncService, accountId);
      await _ref.read(accountSwitchProvider.notifier).switchAccount(accountId);
      registry.clearActiveService();
      registry.activateService(syncService);
      await _loadAccounts();
      unawaited(_syncVerified(accountId, syncService));
    } catch (e, st) {
      _log.error('addAccount: failed for ${serviceType.displayName}',
          error: e, stackTrace: st);
      if (accountId != null) {
        try {
          await _repository.removeAccount(accountId);
          _log.info('addAccount: cleaned up partial account $accountId');
        } catch (cleanupError) {
          _log.error('addAccount: cleanup failed for account $accountId',
              error: cleanupError);
        }
      }
      rethrow;
    }
  }

  // Authentication is complete. A failed import can be retried without signing in again.
  Future<void> _syncVerified(int accountId, SyncService service) async {
    try {
      await _ref
          .read(syncBridgeProvider)
          .refreshAccount(accountId, verifiedSession: service);
    } catch (e) {
      _log.warning('Account $accountId saved, sync failed: $e');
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

    final account = await _repository.getAccountById(accountId);
    if (account == null || account.serviceType != credentials.serviceType) {
      throw StateError('Sync account changed');
    }
    final previousCredentials = await _authService.getCredentials(accountId);
    // Feedbin mappings and pending uploads belong to the original login.
    if (account.serviceType == SyncServiceType.feedbin &&
        (account.username == null ||
            credentials.username != account.username ||
            (username != null && username != account.username) ||
            (previousCredentials != null &&
                previousCredentials.username != account.username))) {
      throw StateError('Add a separate account for a different Feedbin login');
    }
    // A blank password can reuse the saved login only for its exact identity.
    if (!credentials.serviceType.usesOAuth &&
        credentials.password == null &&
        previousCredentials?.password != null) {
      final saved = previousCredentials!;
      if (credentials.serviceType != saved.serviceType ||
          credentials.serverUrl != saved.serverUrl ||
          credentials.username != saved.username ||
          (serverUrl != null && serverUrl != saved.serverUrl) ||
          (username != null && username != saved.username)) {
        throw StateError('Changing server or username requires a password');
      }
      credentials = saved;
    }

    try {
      final registry = _ref.read(syncServiceRegistryProvider);
      final syncService = registry.createService(credentials.serviceType);
      if (syncService == null || !await syncService.authenticate(credentials)) {
        throw Exception(
            'Authentication failed. Please check your credentials.');
      }

      // Reauthorization may select a different OAuth user even on the same host.
      if (credentials.serviceType.usesOAuth ||
          previousCredentials?.serviceType != credentials.serviceType ||
          previousCredentials?.username != credentials.username ||
          previousCredentials?.serverUrl != credentials.serverUrl) {
        await JsonFeedAutoPublishService.removeForAccount(accountId);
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

      _bindAccount(syncService, accountId);
      final activeAccount = await _repository.getActiveAccount();
      if (activeAccount?.id == accountId) {
        registry.activateService(syncService);
      }
      await _loadAccounts();
      unawaited(_syncVerified(accountId, syncService));
      _log.info('updateAccount: completed successfully for account $accountId');
    } catch (e, st) {
      _log.error('updateAccount: failed for account $accountId',
          error: e, stackTrace: st);
      rethrow;
    }
  }

  /// Removes a sync account.
  Future<void> removeAccount(int accountId) async {
    _log.info('removeAccount: removing account $accountId');
    try {
      final wasActive = (await _repository.getActiveAccount())?.id == accountId;
      await JsonFeedAutoPublishService.removeForAccount(accountId);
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
          if (credentials != null) {
            authenticated =
                await _authenticateWithRefresh(service, accountId, credentials);
          }
        } catch (e) {
          _log.warning(
              'setActiveAccount: authentication deferred for account $accountId');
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

  Future<bool> _authenticateWithRefresh(
    SyncService service,
    int accountId,
    SyncCredentials credentials,
  ) async {
    final oauthHandler = _ref.read(oauthHandlerProvider);
    var current = credentials;
    var refreshed = false;
    try {
      final updated = await oauthHandler.refreshCredentials(current);
      if (updated != null) {
        await _authService.saveCredentials(accountId, updated);
        current = updated;
        refreshed = true;
      }
    } catch (e) {
      _log.warning('OAuth token refresh failed for account $accountId: $e');
    }

    if (await service.authenticate(current)) return true;
    if (refreshed) return false;

    try {
      final retried =
          await oauthHandler.refreshCredentials(current, force: true);
      if (retried == null) return false;
      await _authService.saveCredentials(accountId, retried);
      return await service.authenticate(retried);
    } catch (e) {
      _log.warning('OAuth token refresh failed for account $accountId: $e');
      return false;
    }
  }

  /// Refreshes the accounts list.
  Future<void> refreshAccounts() {
    _log.info('refreshAccounts: refreshing accounts list');
    return _loadAccounts();
  }
}
