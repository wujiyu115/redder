import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';
import '../../data/repositories/settings_repository.dart';
import '../../features/podcast_player/auto_downloads.dart';
import '../../data/services/article_retention.dart';
import '../providers/scheduled_tasks_provider.dart';
import '../providers/account_provider.dart';
import '../providers/reminder_provider.dart';
import '../../data/services/excerpt_review_service.dart';
import '../../data/services/article_prefetch.dart';
import '../../data/services/filter_action_service.dart';
import '../../data/services/background_refresh_service.dart';
import '../../data/services/sync/sync_engine.dart';
import '../../data/services/sync/sync_models.dart';
import '../../features/article_list/article_list_controller.dart';
import '../../features/filter/filter_action_providers.dart';
import '../../features/source_list/source_list_controller.dart';
import '../providers/sync_provider.dart';

/// Keeps an active sync account in step with its server while the app runs.
///
/// Before this widget existed the only way to pull remote changes was a manual
/// refresh: the periodic timer re-fetched every feed's RSS URL directly and
/// nothing happened on launch or on resume, so a Reader / FreshRSS account
/// could sit unnoticed behind its server.
///
/// Responsibilities:
/// - restore + sync on cold start (throttled),
/// - sync when the app returns to the foreground (throttled),
/// - route the periodic [BackgroundRefreshService] tick through a real sync,
/// - flush offline read/star actions as soon as the network comes back,
/// - refresh open timelines once a sync brought changes.
class SyncLifecycleBridge extends ConsumerStatefulWidget {
  const SyncLifecycleBridge({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SyncLifecycleBridge> createState() =>
      _SyncLifecycleBridgeState();
}

class _SyncLifecycleBridgeState extends ConsumerState<SyncLifecycleBridge>
    with WidgetsBindingObserver {
  static const _log = AppLogger('AutoSync');

  /// Do not sync again this soon after a successful one. Keeps app-switching
  /// and rapid launches from hammering the server.
  static const Duration _minGap = Duration(minutes: 1);

  /// Android reports "connected" a beat before the interface can carry
  /// traffic (DHCP, routes). Pushing immediately burns a queue retry, so wait
  /// for the link to settle before flushing.
  static const Duration _reconnectSettleDelay = Duration(seconds: 3);

  /// If the flush still failed (or the link flapped again), try once more.
  static const Duration _reconnectRetryDelay = Duration(seconds: 8);

  late final SyncEngine _engine;

  /// Listens for "network is back" so offline read/star actions get pushed
  /// immediately instead of waiting for the next resume / timer tick.
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// Guards against overlapping runs (timer tick + resume + startup).
  bool _running = false;
  int? _previewAccount;

  @override
  void initState() {
    super.initState();
    _engine = ref.read(syncEngineProvider);
    _engine.onSyncCompleted = _onSyncCompleted;

    WidgetsBinding.instance.addObserver(this);
    BackgroundRefreshService.setSyncHandler(_onPeriodicTick,
        onFeedsUpdated: _onSyncCompleted);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureReconnectListener();
      unawaited(_pruneOnStartup());
      unawaited(_syncIfStale(reason: 'startup'));
    });
  }

  Future<void> _pruneOnStartup() async {
    try {
      final account = await ref.read(activeAccountIdProvider.future);
      if (!mounted) return;
      final days = await ref.read(retentionProvider(account).future);
      if (!mounted || days == 0) return;
      final count = await _engine.runExclusive(() async {
        if (!mounted ||
            ref.read(accountSwitchProvider) != account ||
            ref.read(retentionProvider(account)).valueOrNull != days) {
          return 0;
        }
        return pruneArticles(account, days);
      });
      if (mounted && count > 0) {
        ref.invalidate(articleListControllerProvider);
        ref.invalidate(sourceListControllerProvider);
      }
    } catch (e) {
      _log.warning('Startup retention skipped: ${e.runtimeType}');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(scheduledTasksProvider);
      ref.invalidate(dueReviewCardsProvider);
      ref.invalidate(reminderBindingProvider);
      ref.invalidate(autoDownloadsProvider);
      ref.invalidate(articlePrefetchProvider);
      unawaited(_syncIfStale(reason: 'resume'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BackgroundRefreshService.setSyncHandler(null);
    final subscription = _connectivitySub;
    _connectivitySub = null;
    unawaited(subscription?.cancel());
    _engine.onSyncCompleted = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(syncStatusProvider, (_, status) {
      if (status.valueOrNull != SyncStatus.syncing) _previewAccount = null;
    });
    ref.listen(initialImportProvider, (_, accountId) {
      if (accountId == null || _previewAccount == accountId) return;
      _previewAccount = accountId;
      ref.invalidate(sourceListControllerProvider);
      ref.invalidate(articleListControllerProvider);
    });
    ref.watch(reminderBindingProvider(
        Localizations.localeOf(context).languageCode == 'zh'));
    ref.watch(scheduledTasksProvider);
    ref.watch(autoDownloadsProvider);
    ref.watch(articlePrefetchProvider);
    return widget.child;
  }

  /// Periodic tick handler for [BackgroundRefreshService].
  ///
  /// Returns `true` when a remote account handled the tick, so the service
  /// skips its plain-RSS fallback.
  Future<bool> _onPeriodicTick() async {
    if (await _activeAccount() == null) return false;
    await _runSync(reason: 'periodic');
    return true;
  }

  /// Replays pending writes before applying the automatic refresh settings.
  Future<void> _syncIfStale({required String reason}) async {
    final account = await _activeAccount();
    if (!mounted) return;
    if (account == null) {
      _log.info('$reason: no active sync account, skipping');
      return;
    }

    final pending = await _pendingCount(account.id, reason: reason);
    if (!mounted) return;
    if (pending != null && pending > 0) {
      await _runSync(reason: '$reason pending changes');
      return;
    }

    if (!await _autoRefreshEnabled() || !mounted) return;

    final lastSyncAt = account.lastSyncAt;
    if (lastSyncAt != null) {
      final age = DateTime.now().difference(lastSyncAt);
      if (age < _minGap) {
        _log.info('$reason: synced ${age.inSeconds}s ago, skipping');
        return;
      }
    }

    await _runSync(reason: reason);
  }

  Future<void> _runSync({required String reason}) async {
    if (_running || _engine.currentStatus == SyncStatus.syncing) {
      _log.info('$reason: sync already running, skipping');
      return;
    }

    _running = true;
    final stopwatch = Stopwatch()..start();
    try {
      final result = await _engine.sync();
      _log.info(
        '$reason: sync finished in ${stopwatch.elapsedMilliseconds}ms — $result',
      );
    } catch (e) {
      // Network/auth hiccups must never break app startup or resume.
      _log.error('$reason: sync failed', error: e);
    } finally {
      _running = false;
    }
  }

  Future<SyncAccountInfo?> _activeAccount() async {
    try {
      return await ref.read(syncRepositoryProvider).getActiveAccount();
    } catch (e) {
      _log.error('activeAccount: lookup failed', error: e);
      return null;
    }
  }

  /// Watches connectivity even when automatic pulls are disabled.
  void _ensureReconnectListener() {
    if (_connectivitySub != null || !mounted) return;
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen(
        (results) {
          if (!mounted) return;
          ref.invalidate(autoDownloadsProvider);
          ref.invalidate(articlePrefetchProvider);
          final online = !results.contains(ConnectivityResult.none);
          if (online) unawaited(_flushPendingState(reason: 'reconnect'));
        },
        onError: (Object e) => _log.error(
          'connectivity stream failed',
          error: e,
        ),
      );
    } catch (e) {
      // Platform without connectivity support — resume / timer still cover us.
      _log.error('connectivity listener unavailable', error: e);
    }
  }

  /// Pushes read/star actions that were recorded while offline.
  ///
  /// Runs even when automatic refresh is set to manual: those actions are the
  /// user's own writes, and dropping them silently loses reading progress.
  Future<void> _flushPendingState({required String reason}) async {
    final account = await _activeAccount();
    if (account == null) return;

    final pending = await _pendingCount(account.id, reason: reason);
    if (pending == null || pending == 0) return;

    // Two attempts: the network may still be settling right after the event,
    // and a failed push increments the queue retry counter.
    for (var attempt = 1; attempt <= 2; attempt++) {
      await Future<void>.delayed(
        attempt == 1 ? _reconnectSettleDelay : _reconnectRetryDelay,
      );
      if (!mounted) return;

      final remaining = await _pendingCount(account.id, reason: reason);
      if (remaining == null || remaining == 0) return;

      _log.info('$reason: flushing $remaining pending state change(s)');
      await _runSync(reason: reason);
    }
  }

  /// Pending queue size, or null when it cannot be read right now.
  Future<int?> _pendingCount(int accountId, {required String reason}) async {
    try {
      return await ref.read(syncQueueProvider).getQueueSize(accountId);
    } catch (e) {
      _log.error('$reason: queue lookup failed', error: e);
      return null;
    }
  }

  Future<bool> _autoRefreshEnabled() async {
    try {
      final settings = await SettingsRepository().getSettings();
      return settings.autoRefreshIntervalMinutes > 0;
    } catch (e) {
      _log.error('autoRefreshEnabled: settings lookup failed', error: e);
      return true;
    }
  }

  Future<void> _runFilterActions() async {
    try {
      final applied = await runFilterActionsAfterSync(
        resolveAccount: () =>
            ref.read(accountSwitchProvider.notifier).resolve(),
        currentAccount: () => ref.read(accountSwitchProvider),
        service: ref.read(filterActionServiceProvider),
        isMounted: () => mounted,
      );
      if (applied > 0 && mounted) {
        ref.invalidate(articleListControllerProvider);
        ref.invalidate(sourceListControllerProvider);
      }
    } catch (e) {
      _log.warning('Filter actions skipped: ${e.runtimeType}');
    }
  }

  /// A sync brought data in — reload the timelines that are already built.
  void _onSyncCompleted() {
    if (!mounted) return;
    unawaited(_runFilterActions());
    ref.invalidate(autoDownloadsProvider);
    ref.invalidate(articlePrefetchProvider);
    ref.invalidate(sourceListControllerProvider);
    // Keep a timeline opened during import anchored to the reader's position.
    if (_previewAccount == null || _previewAccount != _engine.statusAccountId) {
      ref.read(timelineSyncProvider.notifier).state++;
    }
  }
}
