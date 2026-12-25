import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/article_retention.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_option_tile.dart';

enum DatabaseCleanupAction { compactOnly, cleanup }

typedef DatabaseCleanupChoice = ({
  DatabaseCleanupAction action,
  int? days,
  bool includeUnread,
  bool compact,
});

Future<DatabaseCleanupChoice?> showDatabaseCleanupDialog(
  BuildContext context, {
  required int? account,
}) {
  return ReederDialog.show<DatabaseCleanupChoice>(
    context: context,
    builder: (_) => _DatabaseCleanupDialog(account: account),
  );
}

class _DatabaseCleanupDialog extends StatefulWidget {
  const _DatabaseCleanupDialog({required this.account});

  final int? account;

  @override
  State<_DatabaseCleanupDialog> createState() => _DatabaseCleanupDialogState();
}

class _DatabaseCleanupDialogState extends State<_DatabaseCleanupDialog> {
  int? _days = 30;
  bool _includeUnread = false;
  bool _compact = true;
  bool _failed = false;
  Set<int>? _eligible;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final token = ++_loadToken;
    try {
      final ids = await articlesForCleanup(widget.account, _days,
          includeUnread: _includeUnread);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _eligible = ids;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _eligible = null;
        _failed = true;
      });
    }
  }

  void _select(int? days) {
    if (_days == days) return;
    setState(() {
      _days = days;
      _eligible = null;
      _failed = false;
    });
    unawaited(_refresh());
  }

  void _toggleUnread() {
    setState(() {
      _includeUnread = !_includeUnread;
      _eligible = null;
      _failed = false;
    });
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final t = AppLocalizations.of(context)!;
    final eligible = _eligible;
    return ReederDialog(
      title: t.databaseStorage,
      width: 360,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t.compactDatabaseHint,
              style: theme.typography.caption
                  .copyWith(color: theme.secondaryTextColor)),
          const SizedBox(height: 12),
          Text(t.historyCleanup, style: theme.typography.listTitle),
          for (final days in [null, ...retentionDays])
            ReederOptionTile(
              label: days == null ? t.allTime : t.dayCount(days),
              isSelected: _days == days,
              onTap: () => _select(days),
            ),
          const SizedBox(height: 8),
          ReederOptionTile(
            label: t.includeUnread,
            isSelected: _includeUnread,
            onTap: _toggleUnread,
          ),
          ReederOptionTile(
            label: t.compactAfterCleanup,
            isSelected: _compact,
            onTap: () => setState(() => _compact = !_compact),
          ),
          const SizedBox(height: 8),
          if (_failed)
            Text(t.pruneFailed, style: theme.typography.summary)
          else if (eligible == null)
            Text(t.loading, style: theme.typography.summary)
          else
            Text(
              eligible.isEmpty
                  ? t.noOldArticles
                  : t.pruneCount(eligible.length),
              style: theme.typography.summary,
            ),
          if (eligible?.isNotEmpty == true) ...[
            const SizedBox(height: 4),
            Text(
              widget.account == null
                  ? t.localRetentionWarning
                  : t.serverRetentionWarning,
              style: theme.typography.caption
                  .copyWith(color: theme.destructiveColor),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            t.historyProtection,
            style: theme.typography.caption
                .copyWith(color: theme.secondaryTextColor),
          ),
        ],
      ),
      actions: [
        ReederDialogAction(label: t.cancel),
        ReederDialogAction(
          label: t.compactDatabase,
          value: (
            action: DatabaseCleanupAction.compactOnly,
            days: _days,
            includeUnread: _includeUnread,
            compact: true,
          ),
        ),
        if (eligible?.isNotEmpty == true)
          ReederDialogAction(
            label: t.cleanupNow,
            value: (
              action: DatabaseCleanupAction.cleanup,
              days: _days,
              includeUnread: _includeUnread,
              compact: _compact,
            ),
            isDestructive: true,
          ),
      ],
    );
  }
}
