import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/providers/account_provider.dart';
import 'reading_position_sync.dart';
import 'webdav_backup.dart';

final readingPositionSyncProvider =
    Provider((ref) => ReadingPositionSyncService());

final readingPositionAutoSyncProvider = Provider((ref) {
  final auto = ReadingPositionAutoSync(
    service: ref.watch(readingPositionSyncProvider),
    loadConfig: WebDavBackupService().loadConfig,
    activeAccount: () async {
      await ref.read(accountSwitchProvider.notifier).resolve();
      return ref.read(activeAccountIdProvider.future);
    },
    isCurrent: (id) {
      final account = ref.read(activeAccountIdProvider);
      return !account.isLoading &&
          account.asData != null &&
          account.requireValue == id &&
          ref.read(accountSwitchProvider) == id;
    },
  );
  ref.onDispose(auto.dispose);
  return auto;
});

class ReadingPositionAutoSync {
  ReadingPositionAutoSync({
    required this.service,
    required this.loadConfig,
    required this.activeAccount,
    this.isCurrent,
    this.debounce = const Duration(seconds: 2),
  });

  final ReadingPositionSyncService service;
  final Future<WebDavConfig> Function() loadConfig;
  final Future<int?> Function() activeAccount;
  final bool Function(int?)? isCurrent;
  final Duration debounce;
  void Function()? onApplied;
  Timer? _timer;
  Future<ReadingPositionSyncResult?>? _running;
  bool _disposed = false;

  Future<ReadingPositionSyncResult?> syncNow({(int?,)? reading}) {
    if (_disposed) return Future.value();
    return _running ??= _run(reading).whenComplete(() => _running = null);
  }

  Future<ReadingPositionSyncResult?> _run((int?,)? reading) async {
    try {
      final id = await activeAccount();
      bool current() => !_disposed && (isCurrent?.call(id) ?? true);
      if (!current() || reading != null && reading.$1 != id) return null;
      if (!await service.hasAutomaticGrant(id)) return null;
      final config = await loadConfig();
      if (!current() || await activeAccount() != id || !current()) {
        return null;
      }
      final result = await service
          .sync(
              config: config,
              accountId: id,
              automatic: true,
              isCurrent: current)
          .timeout(service.timeout);
      if (current() && result.applied > 0) onApplied?.call();
      return result;
    } catch (_) {
      // Offline, locked storage or a changed account: retry on the next trigger.
      return null;
    }
  }

  Future<void> readingEnded(int? accountId) async {
    if (_disposed) return;
    try {
      if (isCurrent?.call(accountId) == false ||
          !await service.hasAutomaticGrant(accountId) ||
          _disposed) {
        return;
      }
      _timer?.cancel();
      _timer = Timer(debounce, () async {
        // A save during PUT needs a fresh snapshot once that request ends.
        await _running;
        if (!_disposed) await syncNow(reading: (accountId,));
      });
    } catch (_) {
      // An unavailable secure store cannot authorize a background request.
    }
  }

  Future<void> timelineSaved(int? accountId) async {
    try {
      if (!_disposed && await service.timelineEnabled(accountId)) {
        await readingEnded(accountId);
      }
    } catch (_) {
      // A locked secure store cannot authorize timeline sync.
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    onApplied = null;
  }
}
