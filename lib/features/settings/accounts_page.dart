import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/sync/sync_models.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../../shared/widgets/account_sync_progress.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../shared/widgets/sync_icon_button.dart';
import 'settings_list.dart';

class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    return ReederScaffold(
      navBar: ReederNavBar(
          title: l10n.syncAccounts,
          showBackButton: true,
          onBack: () => context.pop()),
      body: ref.watch(syncAccountsProvider).when(
            data: (accounts) => SettingsList(children: [
              if (accounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppDimensions.spacingXL),
                  child: Text(l10n.noSyncAccounts,
                      textAlign: TextAlign.center,
                      style: theme.typography.summary),
                ),
              for (final active in [true, false])
                for (final account in accounts)
                  if (account.isActive == active)
                    _AccountTile(key: ValueKey(account.id), account: account),
              Padding(
                padding: const EdgeInsets.symmetric(
                    vertical: AppDimensions.spacingL),
                child: ReederButton.filled(
                  label: l10n.addAccount,
                  onPressed: () => context.push('/settings/accounts/add'),
                ),
              ),
            ]),
            loading: () => Center(child: Text(l10n.loading)),
            error: (e, _) => Center(
                child: Text(l10n.errorWithMessage(e.toString()),
                    style: theme.typography.summary)),
          ),
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({super.key, required this.account});
  final SyncAccountInfo account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final name = account.serviceType.displayName;
    final identity = [account.username, account.serverUrl]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(' · ');
    final lastSync = account.lastSyncAt;
    final status = ref.watch(syncStatusProvider).valueOrNull;
    final owner = ref.read(syncEngineProvider).statusAccountId;
    final current = owner == account.id || (owner == null && account.isActive);
    final syncing = current && status == SyncStatus.syncing;
    final failed = current && status == SyncStatus.error;
    final first = lastSync == null;
    final syncLabel = first
        ? l10n.neverSynced
        : l10n.lastSynced(
            DateFormat('yyyy-MM-dd HH:mm').format(lastSync.toLocal()));

    Widget action(String label, IconData icon, VoidCallback onTap,
            {Color? color}) =>
        Semantics(
          label: label,
          button: true,
          enabled: !syncing,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: syncing ? null : onTap,
            child: SizedBox.square(
                dimension: 44,
                child: Icon(icon,
                    size: 20,
                    color: syncing
                        ? theme.secondaryTextColor
                        : color ?? theme.accentColor)),
          ),
        );

    return SettingsSection(children: [
      ReederListTile(
        title: name,
        subtitle: syncing || (first && failed)
            ? (identity.isEmpty ? null : identity)
            : identity.isEmpty
                ? syncLabel
                : '$identity\n$syncLabel',
        trailing: account.isActive
            ? Text(l10n.active, style: theme.typography.smallButton)
            : null,
        onTap: () async {
          if (!account.isActive) {
            await ref
                .read(syncAccountsProvider.notifier)
                .setActiveAccount(account.id);
            if (!context.mounted || ref.read(syncAccountsProvider).hasError) {
              return;
            }
          }
          if (context.mounted) context.go('/');
        },
      ),
      if (syncing || failed)
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.spacing,
              vertical: AppDimensions.spacingS),
          child: failed
              ? Semantics(
                  liveRegion: true,
                  child: Text(
                      first && account.isActive
                          ? l10n.firstSyncFailed
                          : l10n.refreshFailed,
                      style: theme.typography.summary
                          .copyWith(color: theme.destructiveColor)),
                )
              : AccountSyncProgress(accountId: account.id, afterLogin: first),
        ),
      Wrap(
          key: const ValueKey('account-actions'),
          alignment: WrapAlignment.spaceEvenly,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            action(l10n.editAccount, CupertinoIcons.pencil,
                () => context.push('/settings/accounts/edit/${account.id}')),
            if (account.isActive) ...[
              SyncIconButton(
                importAccountId: syncing && first ? ref.watch(initialImportProvider) : null,
                label: l10n.syncNow,
                externalActive: syncing,
                successMessage: l10n.refreshComplete,
                errorMessage: l10n.refreshFailed,
                onSync: () async {
                  await ref.read(syncBridgeProvider).refreshAccount(account.id);
                },
              ),
              action(l10n.logout, CupertinoIcons.power,
                  () => _confirm(context, ref, logout: true)),
            ],
            action(l10n.deleteAccount, CupertinoIcons.trash,
                () => _confirm(context, ref, logout: false),
                color: theme.destructiveColor),
          ]),
    ]);
  }

  Future<void> _confirm(BuildContext context, WidgetRef ref,
      {required bool logout}) async {
    final l10n = AppLocalizations.of(context)!;
    final name = account.serviceType.displayName;
    final detail = account.username ?? account.serverUrl ?? 'ID ${account.id}';
    final confirmed = await ReederDialog.show<bool>(
      context: context,
      builder: (_) => ReederDialog(
        title: logout ? l10n.logout : l10n.deleteAccount,
        message: logout
            ? l10n.logoutConfirm(name)
            : '${l10n.deleteAccountConfirm(name, detail)}\n\n'
                '${Localizations.localeOf(context).languageCode == 'zh' ? '此账号的本机正文归档也会被删除。' : 'This also deletes this account’s local article archive.'}',
        actions: [
          ReederDialogAction(label: l10n.cancel, isDefault: true),
          ReederDialogAction(
              label: logout ? l10n.logout : l10n.delete,
              isDestructive: true,
              value: true),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final accounts = ref.read(syncAccountsProvider.notifier);
    if (!logout) {
      await accounts.removeAccount(account.id);
      return;
    }
    try {
      final registry = ref.read(syncServiceRegistryProvider);
      final switcher = ref.read(accountSwitchProvider.notifier);
      if (await switcher.resolve() != account.id) return;
      await registry.activeService?.logout();
      registry.clearActiveService();
      await switcher.clearActiveAccount();
      await accounts.refreshAccounts();
      if (context.mounted) context.go('/');
    } catch (e) {
      if (context.mounted) {
        ReederToast.show(context, l10n.errorWithMessage(e.toString()),
            isError: true);
      }
    }
  }
}
