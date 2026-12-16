import 'package:drift/drift.dart' show Variable;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/models/feed_item.dart';
import '../../data/services/episode_downloads.dart';
import '../../data/services/image_cache_manager.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../article_list/article_list_controller.dart';
import '../podcast_player/podcast_controller.dart';
import 'settings_list.dart';

enum StorageKind { podcasts, images, text, database }

const _scope =
    'article_id IN (SELECT id FROM feed_items WHERE account_id IS ?)';
final storageBytesProvider = FutureProvider.autoDispose
    .family<int, (StorageKind, int?)>((ref, key) async {
  final (kind, account) = key;
  final db = AppDatabase.instance;
  switch (kind) {
    case StorageKind.podcasts:
      return ref.watch(episodeDownloadsProvider).sizeBytes(account);
    case StorageKind.images:
      return ReederImageCacheManager.sizeBytes();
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

  Future<void> _clear(StorageKind kind, String title, String message) async {
    final t = AppLocalizations.of(context)!;
    final compact = kind == StorageKind.database;
    final confirmed = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(title: title, message: message, actions: [
              ReederDialogAction(label: t.cancel),
              ReederDialogAction(
                  label: compact ? t.compactDatabase : t.clear,
                  value: true,
                  isDestructive: !compact),
            ]));
    if (!mounted ||
        confirmed != true ||
        busy ||
        ref.read(accountSwitchProvider) != widget.account) {
      return;
    }
    setState(() => busy = true);
    try {
      final db = AppDatabase.instance;
      switch (kind) {
        case StorageKind.podcasts:
          await ref.read(episodeDownloadsProvider).clearAutomatic(
              widget.account,
              (url) =>
                  !mounted ||
                  ref.read(podcastControllerProvider).audioUrl == url);
        case StorageKind.images:
          await ref.read(reederImageCacheManagerProvider).emptyCache();
          PaintingBinding.instance.imageCache.clear();
        case StorageKind.text:
          await db.customStatement(
              'DELETE FROM article_cache WHERE $_scope', [widget.account]);
          if (mounted) {
            ref.invalidate(
                articleListControllerProvider(SmartList.offline.timeline));
          }
        case StorageKind.database:
          await db.customStatement('VACUUM');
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
    Widget row(StorageKind kind, String title, String prompt) {
      final size = ref.watch(storageBytesProvider((kind, widget.account)));
      return ReederListTile(
          title: title,
          trailing: Text(size.when(
              data: _size, error: (_, __) => '—', loading: () => '…')),
          disabled: busy || size.valueOrNull == 0,
          showSeparator: kind != StorageKind.database,
          onTap: () => _clear(kind, title, prompt));
    }

    return SettingsSection(title: t.storageUsage, children: [
      row(StorageKind.podcasts, t.podcasts, t.clearPodcastFiles),
      row(StorageKind.images, t.imageStorage, t.clearImageFiles),
      row(StorageKind.text, t.articleStorage, t.clearArticleFiles),
      row(StorageKind.database, t.databaseStorage, t.compactDatabaseHint),
    ]);
  }
}
