import 'package:drift/drift.dart' show Variable;
import 'package:flutter/cupertino.dart' show CupertinoColors, CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/feed_item.dart';
import '../../data/services/article_retention.dart';
import '../../data/services/episode_downloads.dart';
import '../../data/services/image_cache_manager.dart';
import '../../data/services/speech_cache.dart';
import '../../data/services/storage_cleanup.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../article_detail/reading_store.dart';
import '../article_list/article_list_controller.dart';
import '../history/reading_history.dart';
import '../history/usage_meter.dart';
import '../podcast_player/podcast_controller.dart';
import '../search/search_controller.dart' show searchControllerProvider;
import '../source_list/source_list_controller.dart';
import 'database_cleanup_dialog.dart';
import 'settings_list.dart';

enum StorageKind {
  podcasts,
  images,
  text,
  speech,
  temporary,
  database,
  automatic,
  manual
}

const _scope =
    'article_id IN (SELECT id FROM feed_items WHERE account_id IS ?)';
final storageBytesProvider = FutureProvider.autoDispose
    .family<int, (StorageKind, int?)>((ref, key) async {
  final (kind, account) = key;
  final db = AppDatabase.instance;
  switch (kind) {
    case StorageKind.podcasts:
      return ref.watch(episodeDownloadsProvider).sizeBytes(account);
    case StorageKind.automatic:
    case StorageKind.manual:
      return ref.watch(episodeDownloadsProvider).sizeBytes(account,
          manual: kind == StorageKind.manual,
          playing:
              ref.watch(podcastControllerProvider.select((s) => s.audioUrl)));
    case StorageKind.images:
      return ReederImageCacheManager.sizeBytes();
    case StorageKind.speech:
      return SpeechCache.size(account ?? 0);
    case StorageKind.temporary:
      return exportFiles();
    case StorageKind.text:
      final row = await db.customSelect(
          'SELECT COALESCE(SUM(length(CAST(html AS BLOB))),0) AS bytes FROM article_cache WHERE $_scope',
          variables: [Variable<int>(account)]).getSingle();
      return row.read<int>('bytes');
    case StorageKind.database:
      final pages = await db.customSelect('PRAGMA page_count').getSingle();
      final size = await db.customSelect('PRAGMA page_size').getSingle();
      return pages.read<int>('page_count') * size.read<int>('page_size');
  }
});

final _freeDatabaseBytes =
    FutureProvider.autoDispose.family<int, int?>((ref, account) async {
  await ref.watch(storageBytesProvider((StorageKind.database, account)).future);
  final db = AppDatabase.instance;
  final pages = await db.customSelect('PRAGMA freelist_count').getSingle();
  final size = await db.customSelect('PRAGMA page_size').getSingle();
  return pages.read<int>('freelist_count') * size.read<int>('page_size');
});

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1073741824) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
}

class StorageSection extends ConsumerStatefulWidget {
  const StorageSection({super.key, required this.account});
  final int? account;
  @override
  ConsumerState<StorageSection> createState() => _StorageState();
}

class _StorageState extends ConsumerState<StorageSection> {
  bool busy = false;
  bool get active =>
      mounted && ref.read(accountSwitchProvider) == widget.account;

  Future<bool> _confirm(String title, String message) async {
    final t = AppLocalizations.of(context)!;
    return await ReederDialog.show<bool>(
            context: context,
            builder: (_) =>
                ReederDialog(title: title, message: message, actions: [
                  ReederDialogAction(label: t.cancel),
                  ReederDialogAction(
                      label: t.clear, value: true, isDestructive: true),
                ])) ==
        true;
  }

  Future<void> _manageDatabase() async {
    if (busy || !active) return;
    final t = AppLocalizations.of(context)!;
    final choice =
        await showDatabaseCleanupDialog(context, account: widget.account);
    if (choice == null || !active) return;
    setState(() => busy = true);
    try {
      final outcome = await ref.read(syncEngineProvider).runExclusive(() async {
        if (!active) return (removed: null, compactError: null);
        int? removed;
        if (choice.action == DatabaseCleanupAction.cleanup) {
          final ids = await articlesForCleanup(widget.account, choice.days,
              includeUnread: choice.includeUnread);
          removed = ids.isEmpty
              ? 0
              : await pruneArticles(widget.account, choice.days,
                  includeUnread: choice.includeUnread, confirmed: ids);
        }
        Object? compactError;
        if (choice.compact) {
          try {
            await compactAfterCleanup();
          } catch (error) {
            compactError = error;
          }
        }
        return (removed: removed, compactError: compactError);
      });
      if (!mounted || !active) return;
      if (outcome.removed != null) {
        ref.invalidate(articleListControllerProvider);
        ref.invalidate(sourceListControllerProvider);
        ref.invalidate(searchControllerProvider);
        ref.invalidate(historyProvider);
        ref.invalidate(continueReadingProvider);
        ref.invalidate(usageProvider);
        ref.invalidate(readingReportProvider);
        ReederToast.show(
          context,
          outcome.removed == 0
              ? t.noOldArticles
              : t.prunedCount(outcome.removed!),
        );
      }
      final compactError = outcome.compactError;
      if (compactError != null) {
        ReederToast.show(context, t.errorWithMessage(compactError.toString()),
            isError: true);
      }
    } catch (_) {
      if (mounted) {
        ReederToast.show(context, t.pruneFailed, isError: true);
      }
    } finally {
      if (mounted) {
        ref.invalidate(storageBytesProvider);
        setState(() => busy = false);
      }
    }
  }

  Future<void> _choose() async {
    final t = AppLocalizations.of(context)!;
    final labels = {
      StorageKind.images: t.imageStorage,
      StorageKind.text: t.articleStorage,
      StorageKind.speech: t.speechStorage,
      StorageKind.temporary: t.temporaryExports,
      StorageKind.automatic: t.autoEpisodes,
      StorageKind.manual: t.manualEpisodes
    };
    final selected = {
      StorageKind.images,
      StorageKind.text,
      StorageKind.speech,
      StorageKind.temporary
    };
    final result = await ReederDialog.show<Set<StorageKind>>(
        context: context,
        builder: (_) => StatefulBuilder(
            builder: (context, update) => Consumer(builder: (context, ref, _) {
                  final values = {
                    for (final k in labels.keys)
                      k: ref.watch(storageBytesProvider((k, widget.account)))
                  };
                  final loading = values.values.any((v) => v.isLoading);
                  final choices = {
                    for (final k in labels.keys)
                      if ((values[k]!.valueOrNull ?? 0) > 0) k
                  };
                  final chosen = selected.intersection(choices);
                  final estimate = chosen.fold<int>(
                      0, (sum, k) => sum + values[k]!.requireValue);
                  final theme = ReederTheme.of(context);
                  return ReederDialog(
                      title: t.clearCache,
                      width: 360,
                      content:
                          Column(mainAxisSize: MainAxisSize.min, children: [
                        if (loading)
                          Text(t.loading)
                        else if (choices.isEmpty)
                          Text(t.cacheEmpty),
                        for (final k in choices)
                          Semantics(
                              checked: selected.contains(k),
                              child: ReederOptionTile(
                                label:
                                    '${labels[k]} · ${_size(values[k]!.requireValue)}',
                                isSelected: selected.contains(k),
                                onTap: () => update(() {
                                  if (!selected.remove(k)) selected.add(k);
                                }),
                              )),
                        if (values.values.any((v) => v.hasError))
                          Text(t.cacheUnavailable),
                        if (choices.isNotEmpty) ...[
                          Text(t.cacheEstimate(_size(estimate)),
                              style: theme.typography.summary),
                          const SizedBox(height: 8),
                          Text(t.cacheSelectionHint,
                              style: theme.typography.caption
                                  .copyWith(color: theme.secondaryTextColor)),
                        ],
                      ]),
                      actions: [
                        ReederDialogAction(label: t.cancel),
                        if (chosen.isNotEmpty && !loading)
                          ReederDialogAction(
                              label: t.clear,
                              value: chosen,
                              isDestructive: true),
                      ]);
                })));
    if (result == null || !active) return;
    if (result.contains(StorageKind.manual) &&
        !await _confirm(t.manualEpisodes, t.removeManualEpisodes)) {
      return;
    }
    await _clear(result);
  }

  Future<void> _clear(Set<StorageKind> kinds) async {
    if (!active || busy) return;
    final t = AppLocalizations.of(context)!;
    setState(() => busy = true);
    try {
      final db = AppDatabase.instance;
      for (final kind in kinds) {
        if (!active) return;
        switch (kind) {
          case StorageKind.podcasts:
          case StorageKind.automatic:
          case StorageKind.manual:
            await ref.read(episodeDownloadsProvider).clearDownloads(
                widget.account,
                (url) =>
                    !active ||
                    ref.read(podcastControllerProvider).audioUrl == url,
                manual: kind == StorageKind.manual);
          case StorageKind.speech:
            await SpeechCache.clear(widget.account ?? 0);
          case StorageKind.images:
            await clearImages(ref.read(reederImageCacheManagerProvider));
          case StorageKind.text:
            await db.customStatement(
                'DELETE FROM article_cache WHERE $_scope', [widget.account]);
            if (active) {
              ref.invalidate(
                  articleListControllerProvider(SmartList.offline.timeline));
            }
          case StorageKind.temporary:
            await ref.read(clearExportsProvider)(false);
          case StorageKind.database:
            await compactAfterCleanup();
        }
      }
      if (mounted && active && !kinds.contains(StorageKind.database)) {
        ReederToast.show(context, t.cacheCleared);
      }
    } catch (error) {
      if (mounted) {
        ReederToast.show(context, t.errorWithMessage(error.toString()),
            isError: true);
      }
    } finally {
      if (mounted) {
        ref.invalidate(storageBytesProvider);
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final colors = {
      StorageKind.podcasts: CupertinoColors.systemPurple,
      StorageKind.images: theme.accentColor,
      StorageKind.text: CupertinoColors.systemTeal,
      StorageKind.speech: CupertinoColors.systemIndigo,
      StorageKind.temporary: CupertinoColors.systemOrange,
      StorageKind.database: theme.secondaryTextColor
    };
    final sizes = {
      for (final k in colors.keys)
        k: ref.watch(storageBytesProvider((k, widget.account)))
    };
    final parts = {for (final k in colors.keys) k: sizes[k]!.valueOrNull ?? 0};
    // Preloaded text lives inside the shared database.
    parts[StorageKind.database] =
        (parts[StorageKind.database]! - parts[StorageKind.text]!)
            .clamp(0, parts[StorageKind.database]!);
    final total = parts.values.fold<int>(0, (a, b) => a + b);
    final free = ref.watch(_freeDatabaseBytes(widget.account)).valueOrNull;
    final database = sizes[StorageKind.database]!.valueOrNull ?? 0;
    final compactHint = free == null
        ? null
        : free >= 10 * 1024 * 1024 && free * 5 >= database
            ? t.compactionRecommended(_size(free))
            : t.reusableSpace(_size(free));
    Widget row(StorageKind kind, String title, String? prompt) {
      final size = sizes[kind]!;
      return ReederListTile(
          title: title,
          subtitle: kind == StorageKind.database ? compactHint : null,
          leading:
              Icon(CupertinoIcons.circle_fill, size: 10, color: colors[kind]),
          trailing: Text(size.when(
              data: _size, error: (_, __) => '—', loading: () => '…')),
          disabled:
              busy || (kind != StorageKind.database && size.valueOrNull == 0),
          onTap: kind == StorageKind.database
              ? _manageDatabase
              : prompt == null
                  ? _choose
                  : () async {
                      if (await _confirm(title, prompt)) {
                        await _clear({kind});
                      }
                    });
    }

    return SettingsSection(title: t.storageUsage, children: [
      Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (sizes.values.every((v) => v.hasValue))
              Text(t.storageTotal(_size(total)),
                  style: theme.typography.listTitle),
            if (total > 0) ...[
              const SizedBox(height: 10),
              ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Row(children: [
                    for (final k in colors.keys)
                      if (parts[k]! > 0)
                        Expanded(
                            flex: parts[k]!,
                            child: ColoredBox(
                                color: colors[k]!,
                                child: const SizedBox(height: 10))),
                  ])),
            ],
            const SizedBox(height: 8),
            Text(t.storageScope,
                style: theme.typography.caption
                    .copyWith(color: theme.secondaryTextColor)),
          ])),
      row(StorageKind.podcasts, t.podcasts, t.clearPodcastFiles),
      row(StorageKind.images, t.imageStorage, t.clearImageFiles),
      row(StorageKind.text, t.articleStorage, t.clearArticleFiles),
      row(StorageKind.speech, t.speechStorage, null),
      row(StorageKind.temporary, t.temporaryExports, null),
      row(StorageKind.database, t.databaseStorage, t.compactDatabaseHint),
      ReederListTile(
          title: t.clearCache,
          subtitle: t.clearCacheHint,
          disabled: busy,
          titleColor: theme.accentColor,
          showDisclosure: true,
          showSeparator: false,
          onTap: _choose),
    ]);
  }
}
