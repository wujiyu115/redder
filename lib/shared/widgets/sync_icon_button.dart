import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/theme/app_theme.dart';
import '../providers/sync_provider.dart';
import 'reeder_toast.dart';

/// A refresh button that shows progress during a tap or automatic sync.
class SyncIconButton extends StatefulWidget {
  /// The async action to run when tapped (a sync or local refresh).
  final Future<void> Function() onSync;

  /// Glyph size.
  final double fontSize;

  /// Icon color. Defaults to the theme accent color.
  final Color? color;

  /// Tap target size (square).
  final double size;

  /// Whether another refresh, such as startup sync, is in progress.
  final bool externalActive;

  final int? importAccountId;

  /// Toast shown when a tap-driven sync succeeds. No toast if null.
  final String? successMessage;

  /// Toast shown when a tap-driven sync throws. No toast if null.
  final String? errorMessage;
  final String? label;

  const SyncIconButton({
    super.key,
    required this.onSync,
    this.fontSize = 20,
    this.color,
    this.size = 44,
    this.externalActive = false,
    this.importAccountId,
    this.successMessage,
    this.errorMessage,
    this.label,
  });

  @override
  State<SyncIconButton> createState() => _SyncIconButtonState();
}

class _SyncIconButtonState extends State<SyncIconButton> {
  // A quick local-network sync can otherwise finish before the label is legible.
  static const _minimumFeedback = Duration(milliseconds: 500);

  bool _running = false;
  Timer? _externalFeedback;

  bool get _showProgress =>
      _running || widget.externalActive || _externalFeedback != null;

  @override
  void initState() {
    super.initState();
    if (widget.externalActive) _holdExternalFeedback();
  }

  @override
  void didUpdateWidget(SyncIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.externalActive && !oldWidget.externalActive && !_running) {
      _holdExternalFeedback();
    }
  }

  void _holdExternalFeedback() {
    _externalFeedback?.cancel();
    _externalFeedback = Timer(_minimumFeedback, () {
      setState(() => _externalFeedback = null);
    });
  }

  @override
  void dispose() {
    _externalFeedback?.cancel();
    super.dispose();
  }

  Future<void> _onTap() async {
    if (_showProgress) return;
    setState(() => _running = true);
    final minimumFeedback = Future<void>.delayed(_minimumFeedback);
    Object? error;
    try {
      await widget.onSync();
    } catch (e) {
      error = e;
    }
    await minimumFeedback;
    if (!mounted) return;
    setState(() => _running = false);
    if (error != null) {
      if (widget.errorMessage != null) {
        ReederToast.show(context, widget.errorMessage!, isError: true);
      }
    } else if (widget.successMessage != null) {
      ReederToast.show(context, widget.successMessage!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final color = widget.color ?? theme.accentColor;
    final busy = _showProgress;
    return Semantics(
      button: true,
      enabled: !busy,
      liveRegion: busy,
      label: busy ? l10n.syncing : widget.label ?? l10n.sync,
      child: GestureDetector(
        onTap: busy ? null : _onTap,
        behavior: HitTestBehavior.opaque,
        child: ExcludeSemantics(
          child: busy
              ? SizedBox(
                  height: widget.size,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.importAccountId == null)
                        CupertinoActivityIndicator(radius: 7, color: color)
                      else
                        Consumer(builder: (context, ref, _) {
                          final p = ref.watch(syncProgressProvider);
                          if (p == null || p.accountId != widget.importAccountId) {
                            return const SizedBox.shrink();
                          }
                          return Text('${(p.processed * 100 ~/ p.total).clamp(0, 100)}%',
                              style: theme.typography.caption.copyWith(color: color));
                        }),
                      const SizedBox(width: 4),
                      Text(l10n.syncing,
                          style:
                              theme.typography.caption.copyWith(color: color)),
                    ],
                  ),
                )
              : SizedBox.square(
                  dimension: widget.size,
                  child: Center(
                    child: Text('↻',
                        style:
                            TextStyle(fontSize: widget.fontSize, color: color)),
                  ),
                ),
        ),
      ),
    );
  }
}
