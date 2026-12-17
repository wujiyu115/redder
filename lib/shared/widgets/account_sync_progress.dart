import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../providers/sync_provider.dart';

class AccountSyncProgress extends ConsumerWidget {
  const AccountSyncProgress(
      {super.key, required this.accountId, this.afterLogin = false});
  final int accountId;
  final bool afterLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final current = ref.watch(syncProgressProvider);
    final progress = current?.accountId == accountId ? current : null;
    final label = progress == null
        ? (afterLogin ? l10n.loginSuccess : l10n.syncSubscriptions)
        : l10n.syncProcessed(progress.processed, progress.total);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label,
          style:
              theme.typography.smallButton.copyWith(color: theme.accentColor)),
      if (progress != null) ...[
        const SizedBox(height: AppDimensions.spacingS),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: ColoredBox(
            color: theme.accentColor.withValues(alpha: 0.14),
            child: FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor:
                  (progress.processed / progress.total).clamp(0.0, 1.0),
              child: ColoredBox(
                  color: theme.accentColor, child: const SizedBox(height: 4)),
            ),
          ),
        ),
      ],
      if (afterLogin) ...[
        const SizedBox(height: AppDimensions.spacingS),
        Text(l10n.syncCanLeave,
            style: theme.typography.caption
                .copyWith(color: theme.secondaryTextColor)),
      ],
    ]);
  }
}
