import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/article_archive_service.dart';
import '../../data/services/podcast_chapter_service.dart';
import '../../data/services/episode_downloads.dart';
import '../../data/services/image_cache_manager.dart';
import '../../data/services/speech_cache.dart';
import '../../data/services/storage_cleanup.dart';
import '../../data/services/article_retention.dart';
import '../../data/services/article_prefetch.dart';
import '../../data/services/sync/account_repair.dart';
import '../../data/services/sync/sync_models.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../article_detail/article_archive_page.dart';
import '../article_detail/article_detail_controller.dart';
import '../article_detail/narration.dart';
import '../article_list/article_list_controller.dart';
import '../podcast_player/podcast_controller.dart';
import '../filter/filter_controller.dart';
import '../mutes/mute_ui.dart';
import '../search/search_controller.dart' show searchControllerProvider;
import '../source_list/source_list_controller.dart';
import 'local_opml_preview_page.dart';
import 'remote_opml_page.dart';
import 'settings_list.dart';
import 'storage_section.dart';

class DataSettingsPage extends ConsumerWidget {
  const DataSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final accountInfo = ref.watch(activeAccountInfoProvider).valueOrNull;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final rebuilding =
        ref.watch(syncStatusProvider).valueOrNull == SyncStatus.syncing;
    final notifier = ref.read(settingsProvider.notifier);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.dataAndStorage,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: ref.watch(settingsProvider).when(
            loading: () => Center(child: Text(l10n.loading)),
            error: (_, __) => Center(child: Text(l10n.failedToLoadSettings)),
            data: (s) => SettingsList(children: [
              if (ref.watch(activeAccountIdProvider)
                  case AsyncData(value: final account)) ...[
                StorageSection(key: ValueKey(account), account: account),
                SettingsSection(
                    children: [ArticleArchiveTile(account: account)]),
              ],
              SettingsSection(title: l10n.refresh, children: [
                SettingsPicker<int>(
                  title: l10n.autoRefresh,
                  value: s.autoRefreshIntervalMinutes,
                  options: const [0, 15, 30, 60, 120, 360],
                  label: (v) => v == 0
                      ? l10n.manual
                      : v % 60 == 0
                          ? l10n.refreshIntervalHour(v ~/ 60)
                          : l10n.refreshIntervalMin(v),
                  onChanged: notifier.setAutoRefreshInterval,
                ),
                SettingsToggle(
                  title: l10n.notifications,
                  subtitle: l10n.notificationsDesc,
                  value: s.notificationsEnabled,
                  onChanged: notifier.setNotificationsEnabled,
                  last: true,
                ),
              ]),
              SettingsSection(title: l10n.content, children: [
                SettingsPicker<int>(
                  title: l10n.contentExpiry,
                  subtitle: l10n.contentExpiryHint,
                  value: s.contentExpiryDays,
                  options: const [0, 7, 14, 30, 90, 180, 365],
                  label: (v) => switch (v) {
                    0 => l10n.never,
                    7 => l10n.oneWeek,
                    14 => l10n.twoWeeks,
                    30 => l10n.oneMonth,
                    90 => l10n.threeMonths,
                    180 => l10n.sixMonths,
                    365 => l10n.yearCount(1),
                    _ => l10n.dayCount(v),
                  },
                  onChanged: notifier.setContentExpiryDays,
                ),
                if (ref.watch(activeAccountIdProvider)
                    case AsyncData(value: final account))
                  SettingsPicker<int>(
                    title: l10n.wifiPrefetch,
                    subtitle: l10n.wifiPrefetchHint,
                    value: ref
                            .watch(prefetchLimitProvider(account))
                            .asData
                            ?.value ??
                        0,
                    options: const [0, 10, 25, 50],
                    label: (n) => n == 0 ? l10n.never : l10n.prefetchCount(n),
                    onChanged: (n) async {
                      await setPrefetchLimit(account, n);
                      if (context.mounted) {
                        ref.invalidate(prefetchLimitProvider(account));
                      }
                    },
                  ),
                SettingsToggle(
                  title: l10n.cacheImages,
                  subtitle: l10n.cacheImagesDesc,
                  value: s.cacheImages,
                  onChanged: (_) => notifier.toggleCacheImages(),
                ),
                SettingsPicker<int>(
                  title: l10n.cacheLimit,
                  subtitle: l10n.cacheLimitDesc,
                  value: s.maxCacheSizeMB,
                  options: const [100, 250, 500, 1000, 2000],
                  label: (v) => '$v MB',
                  onChanged: notifier.setMaxCacheSizeMB,
                  last: true,
                ),
              ]),
              if (ref.watch(activeAccountIdProvider)
                  case AsyncData(value: final account))
                SettingsSection(title: l10n.historyCleanup, children: [
                  SettingsPicker<int>(
                      title: l10n.autoRetention,
                      subtitle: l10n.retentionHint,
                      value:
                          ref.watch(retentionProvider(account)).valueOrNull ??
                              0,
                      options: const [0, ...retentionDays],
                      last: true,
                      label: (days) =>
                          days == 0 ? l10n.keepForever : l10n.dayCount(days),
                      onChanged: (days) =>
                          _retentionAuto(context, ref, account, days)),
                ]),
              if (ref.watch(activeAccountIdProvider)
                  case AsyncData(value: final account))
                SettingsSection(
                    title: MuteText.of(context).manageTitle,
                    children: [
                      ReederListTile(
                        title: MuteText.of(context).manage,
                        showDisclosure: true,
                        showSeparator: false,
                        onTap: () async {
                          final changed = await showMuteManager(context,
                              accountId: account);
                          if (!changed || !context.mounted) return;
                          ref.invalidate(articleListControllerProvider);
                          await ref
                              .read(sourceListControllerProvider.notifier)
                              .reload();
                        },
                      ),
                    ]),
              if (accountInfo != null &&
                  accountInfo.serviceType == SyncServiceType.reader)
                SettingsSection(title: l10n.syncMaintenance, children: [
                  ReederListTile(
                      title: l10n.rebuildReader,
                      subtitle:
                          rebuilding ? l10n.syncing : l10n.rebuildReaderHint,
                      disabled: rebuilding || ref.watch(resettingDataProvider),
                      showSeparator: false,
                      onTap: () => _rebuild(context, ref, accountInfo.id)),
                ]),
              if (accountInfo != null &&
                  accountInfo.serviceType.supportsAccountRepair)
                SettingsSection(title: l10n.syncMaintenance, children: [
                  ReederListTile(
                    title: zh ? '修复账号数据' : 'Repair Account Data',
                    subtitle: rebuilding
                        ? l10n.syncing
                        : zh
                            ? '重新统计本地数量，可选补拉近期内容。无法恢复全部历史。'
                            : 'Recount local items and optionally fetch recent items. Full history is unavailable.',
                    disabled: rebuilding || ref.watch(resettingDataProvider),
                    showSeparator: false,
                    onTap: () => _repair(context, ref, accountInfo, zh),
                  ),
                ]),
              SettingsSection(title: l10n.importExport, children: [
                ReederListTile(
                  title: l10n.importOpml,
                  subtitle: l10n.importOpmlDesc,
                  showDisclosure: true,
                  disabled: ref.watch(resettingDataProvider),
                  onTap: () => _importOpml(context, ref),
                ),
                const RemoteOpmlTile(),
                ReederListTile(
                  title: l10n.webDavBackup,
                  subtitle: l10n.webDavBackupDesc,
                  showDisclosure: true,
                  onTap: () => context.pushNamed('webDavBackup'),
                ),
                ReederListTile(
                  title: l10n.exportOpml,
                  subtitle: l10n.exportOpmlDesc,
                  showDisclosure: true,
                  showSeparator: false,
                  onTap: () => _exportOpml(context, ref),
                ),
              ]),
              SettingsSection(title: l10n.dangerZone, children: [
                ReederListTile(
                  title: l10n.clearAllData,
                  disabled: ref.watch(resettingDataProvider),
                  titleColor: theme.destructiveColor,
                  subtitle: l10n.clearAllDataDesc,
                  onTap: () => _confirmClear(context, ref),
                  showSeparator: false,
                ),
              ]),
            ]),
          ),
    );
  }

  Future<void> _retentionAuto(
      BuildContext context, WidgetRef ref, int? account, int days) async {
    final t = AppLocalizations.of(context)!;
    try {
      if (days > 0) {
        final ok = await ReederDialog.show<bool>(
            context: context,
            builder: (_) => ReederDialog(
                    title: t.autoRetention,
                    message:
                        '${t.retentionConfirm(days)}\n\n${account == null ? t.localRetentionWarning : t.serverRetentionWarning}',
                    actions: [
                      ReederDialogAction(label: t.cancel),
                      ReederDialogAction(
                          label: t.save, isDestructive: true, value: true)
                    ]));
        if (ok != true ||
            !context.mounted ||
            ref.read(accountSwitchProvider) != account) {
          return;
        }
      }
      await setRetention(account, days);
      if (context.mounted) ref.invalidate(retentionProvider(account));
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, t.pruneFailed, isError: true);
      }
    }
  }

  Future<void> _repair(BuildContext context, WidgetRef ref,
      SyncAccountInfo account, bool zh) async {
    final id = account.id;
    final t = AppLocalizations.of(context)!;
    final unreadOnly = account.serviceType == SyncServiceType.inoreader;
    try {
      final owner = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!context.mounted || owner != id) return;
      final pending =
          (await ref.read(syncLocalDataSourceProvider).getAllQueueItems(id))
              .isNotEmpty;
      if (!context.mounted || ref.read(accountSwitchProvider) != id) return;
      final scope = pending
          ? (zh
              ? '有待同步操作，仅可本地修复。'
              : 'Pending changes limit repair to this device.')
          : (zh
              ? '联网还能补齐分组、订阅及最近最多 $repairPageSize 条${unreadOnly ? '未读' : ''}文章，不含完整历史。'
              : 'Online repair also fills gaps in folders, feeds and up to $repairPageSize recent ${unreadOnly ? 'unread ' : ''}items. Full history is unavailable.');
      final summary = zh
          ? '重新统计文章和未读数。保留已有记录、笔记和队列，不发送本地操作。'
          : 'Recount items and unread totals. Keep records, notes and queues without sending changes.';
      final fetchRecent = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(
          title: zh ? '修复账号数据' : 'Repair Account Data',
          message: '${account.displayLabel}\n$summary\n$scope',
          actions: [
            ReederDialogAction(label: t.cancel),
            ReederDialogAction(
                label: zh ? '仅本地修复' : 'Repair Locally', value: false),
            if (!pending)
              ReederDialogAction(
                  label: zh ? '修复并联网补拉' : 'Repair and Fetch Recent Items',
                  value: true),
          ],
        ),
      );
      if (!context.mounted ||
          fetchRecent == null ||
          ref.read(accountSwitchProvider) != id ||
          ref.read(resettingDataProvider)) {
        return;
      }
      final added = await ref
          .read(syncEngineProvider)
          .repairAccount(id, fetchRecent: fetchRecent);
      if (!context.mounted || ref.read(accountSwitchProvider) != id) return;
      ref.invalidate(storageBytesProvider);
      ref.invalidate(articleListControllerProvider);
      ref.invalidate(sourceListControllerProvider);
      ReederToast.show(
          context,
          fetchRecent
              ? (zh
                  ? '已重新统计，新增 $added 条文章'
                  : 'Counts repaired. Added $added items.')
              : (zh ? '本地统计已修复' : 'Local counts repaired'));
    } catch (_) {
      if (context.mounted && ref.read(accountSwitchProvider) == id) {
        ReederToast.show(
            context,
            zh
                ? '修复失败，未保存更改。请检查连接、登录状态及待同步操作。'
                : 'Repair failed. No changes saved. Check your connection, sign-in and pending changes.',
            isError: true);
      }
    }
  }

  Future<void> _rebuild(BuildContext context, WidgetRef ref, int id) async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(
                title: t.rebuildReader,
                message: t.rebuildReaderHint,
                actions: [
                  ReederDialogAction(label: t.cancel),
                  ReederDialogAction(label: t.rebuildReader, value: true)
                ]));
    if (!context.mounted ||
        confirmed != true ||
        ref.read(accountSwitchProvider) != id) {
      return;
    }
    try {
      await ref.read(syncEngineProvider).rebuildReader(id);
      if (!context.mounted || ref.read(accountSwitchProvider) != id) return;
      ref.invalidate(storageBytesProvider);
      ref.invalidate(articleListControllerProvider);
      ref.invalidate(sourceListControllerProvider);
      ReederToast.show(context, t.rebuildDone);
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, t.rebuildFailed, isError: true);
      }
    }
  }

  Future<void> _importOpml(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final account = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!context.mounted || ref.read(accountSwitchProvider) != account) {
        return;
      }
      final importer = ref.read(localOpmlImportProvider);
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['opml', 'xml'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final content = picked.bytes != null
          ? utf8.decode(picked.bytes!)
          : await File(picked.path!).readAsString();
      if (!context.mounted || ref.read(localOpmlImportProvider) != importer) {
        return;
      }
      final preview = await importer.previewOpml(content);
      if (!context.mounted || ref.read(localOpmlImportProvider) != importer) {
        return;
      }
      final imported = await Navigator.of(context).push(
        CupertinoPageRoute<OpmlImportResult>(
          builder: (_) => LocalOpmlPreviewPage(preview: preview),
        ),
      );
      if (imported == null ||
          !context.mounted ||
          ref.read(localOpmlImportProvider) != importer) {
        return;
      }
      if (imported.count == 0) {
        ReederToast.show(context, l10n.opmlImportFailed, isError: true);
        return;
      }
      ref.invalidate(articleListControllerProvider);
      final zh = Localizations.localeOf(context).languageCode == 'zh';
      final message = imported.count == imported.total
          ? l10n.opmlImportSuccess(imported.count)
          : zh
              ? '已导入 ${imported.count} / ${imported.total} 个源'
              : 'Imported ${imported.count} of ${imported.total} feeds';
      ReederToast.show(context, message);
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, l10n.opmlImportFailed, isError: true);
      }
    }
  }

  Future<void> _exportOpml(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final account = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!context.mounted || ref.read(accountSwitchProvider) != account) {
        return;
      }
      final opml =
          await ref.read(sourceListControllerProvider.notifier).exportOpml();
      final dir = await (await getTemporaryDirectory()).createTemp('opml-');
      try {
        final file = File('${dir.path}/reeder_subscriptions.opml');
        await file.writeAsString(opml, flush: true);
        if (!context.mounted || ref.read(accountSwitchProvider) != account) {
          return;
        }
        final box = context.findRenderObject() as RenderBox;
        await Share.shareXFiles([XFile(file.path)],
            subject: l10n.exportOpml,
            sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size);
      } finally {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, l10n.opmlExportFailed, isError: true);
      }
    }
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await ReederDialog.show<bool>(
      context: context,
      builder: (_) => ReederDialog(
        title: l10n.clearAllDataConfirmTitle,
        message:
            '${l10n.clearAllDataConfirmMessage}\n${ArchiveText.of(context).reset}',
        actions: [
          ReederDialogAction(label: l10n.cancel, isDefault: true),
          ReederDialogAction(
              label: l10n.clearAll, isDestructive: true, value: true),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    if (ref.read(syncEngineProvider).currentStatus == SyncStatus.syncing) {
      ReederToast.show(context, l10n.syncing);
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    if (container.read(resettingDataProvider)) return;
    container.read(resettingDataProvider.notifier).state = true;
    try {
      await container.read(syncEngineProvider).runExclusive(() async {
        if (container.exists(podcastControllerProvider)) {
          await container.read(podcastControllerProvider.notifier).stop();
        }
        if (container.exists(narrationProvider)) {
          await container.read(narrationProvider.notifier).stop();
        }
        await SpeechCache.clearAll();
        await container.read(episodeDownloadsProvider).clear();
        await clearImages(container.read(reederImageCacheManagerProvider));
        await container.read(clearExportsProvider)(true);
        await container.read(podcastChapterServiceProvider).clearAll();
        await container.read(articleArchiveServiceProvider).clearAll();
        container.invalidate(articleArchivesProvider);
        await AppDatabase.instance.clearAll();
        container.invalidate(storageBytesProvider);
        container.invalidate(prefetchLimitProvider);
        container.invalidate(retentionProvider);
        container.read(syncServiceRegistryProvider).clearActiveService();
        container.invalidate(syncAccountsProvider);
        container.invalidate(activeSyncAccountProvider);
        container.invalidate(accountSwitchProvider);
        container.invalidate(articleListControllerProvider);
        container.invalidate(articleDetailControllerProvider);
        container.invalidate(searchControllerProvider);
        container.invalidate(filtersProvider);
        container.invalidate(filterByIdProvider);
        container.invalidate(sourceListControllerProvider);
        await container.read(settingsProvider.notifier).resetToDefaults();
        await container.read(authServiceProvider).deleteAllCredentials();
      });
      if (context.mounted) ReederToast.show(context, l10n.dataCleared);
    } catch (e) {
      if (context.mounted) {
        ReederToast.show(context, l10n.errorWithMessage(e.toString()),
            isError: true);
      }
    } finally {
      container.read(resettingDataProvider.notifier).state = false;
    }
  }
}
