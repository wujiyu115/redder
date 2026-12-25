import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/source_list/source_list_controller.dart';
import '../../features/source_list/tag_export_actions.dart';
import '../providers/account_provider.dart';

/// Drives auto-publishing for tags the user explicitly opted in.
///
/// Mount once next to [SyncLifecycleBridge]. It reacts to source-list
/// refreshes (after sync / tag edits) and app resume, coalescing rapid
/// triggers. It deliberately has no periodic timer: disabled/unconfigured
/// users never pay for a background pass. The service itself skips unchanged
/// feeds, debounces failed retries and refuses stale-account uploads.
class JsonFeedAutoPublishBridge extends ConsumerStatefulWidget {
  const JsonFeedAutoPublishBridge({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<JsonFeedAutoPublishBridge> createState() =>
      _JsonFeedAutoPublishBridgeState();
}

class _JsonFeedAutoPublishBridgeState extends ConsumerState<JsonFeedAutoPublishBridge>
    with WidgetsBindingObserver {
  bool _scheduled = false;
  bool _running = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  void _schedule() {
    if (!mounted || _scheduled) return;
    _scheduled = true;
    Future.microtask(() {
      _scheduled = false;
      if (mounted) unawaited(_run());
    });
  }

  Future<void> _run() async {
    if (_running) {
      _dirty = true;
      return;
    }
    _running = true;
    try {
      do {
        _dirty = false;
        await _runOnce();
      } while (_dirty && mounted);
    } finally {
      _running = false;
    }
  }

  Future<void> _runOnce() async {
    try {
      final active = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted) return;
      final sources = ref.read(sourceListControllerProvider).valueOrNull;
      // The source list may still belong to the previous account right after
      // a switch; never upload with that stale scope.
      if (sources == null || sources.accountId != active) return;
      await ref.read(jsonFeedAutoPublishServiceProvider).publishDue(
        accountId: active,
        isStillActive: () {
          if (!mounted) return false;
          if (ref.read(accountSwitchProvider) != active) return false;
          final current = ref.read(sourceListControllerProvider).valueOrNull;
          return current != null && current.accountId == active;
        },
      );
    } catch (_) {
      // Best effort: failed uploads back off inside the service.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sourceListControllerProvider, (_, next) {
      if (next.hasValue) _schedule();
    });
    return widget.child;
  }
}
