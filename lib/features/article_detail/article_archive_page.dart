import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/article_archive_service.dart';
import '../../data/services/storage_cleanup.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'narration.dart';

class ArchiveText {
  ArchiveText.of(BuildContext context)
      : zh = Localizations.localeOf(context).languageCode == 'zh';

  final bool zh;
  String get title => zh ? '本机正文归档' : 'Local article archive';
  String get save => zh ? '归档当前正文' : 'Archive current text';
  String get hint => zh
      ? '仅在本机保存当前显示的文字，不含图片。归档不会自动清理，也不参与 WebDAV、系统或其他外部备份。'
      : 'Only the displayed text is saved on this device. Images are omitted. Archives are excluded from automatic cleanup, WebDAV, system and other external backups.';
  String get reset => zh
      ? '所有账号的本机正文归档也将永久删除。'
      : 'Local article archives for all accounts will also be permanently deleted.';
  String get saved => zh
      ? '已保存，请到「数据与存储」查看本机正文归档'
      : 'Snapshot saved. Open Data & Storage to read it.';
  String get exists =>
      zh ? '已归档，保留原快照' : 'Already archived. The original snapshot was kept.';
  String get failed => zh
      ? '无法访问本机归档，请重试'
      : 'Cannot access the local archive. Please try again.';
  String get noText => zh ? '当前正文没有可归档的文字' : 'No text to archive in this view';
  String get empty => zh
      ? '暂无归档。可在文章详情中归档当前正文。'
      : 'No snapshots yet. Archive the current text from an article.';
  String get remove =>
      zh ? '永久删除这份本机快照？' : 'Permanently delete this local snapshot?';
  String get untitled => zh ? '无标题快照' : 'Untitled snapshot';
}

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1048576).toStringAsFixed(1)} MB';
}

String _total(List<ArchivedArticle> entries) =>
    _size(entries.fold<int>(0, (sum, entry) => sum + entry.bytes));

bool _active(WidgetRef ref, int? account) =>
    ref.read(activeAccountIdProvider).asData == AsyncData<int?>(account) &&
    !ref.read(resettingDataProvider);

class ArticleArchiveButton extends ConsumerWidget {
  const ArticleArchiveButton(
      {super.key, required this.item, required this.content, this.source});
  final FeedItem item;
  final String content;
  final String? source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ArchiveText.of(context);
    final account = item.accountId;
    return ReederButton.text(
        label: copy.save,
        onPressed: () async {
          final confirmed = await ReederDialog.show<bool>(
              context: context,
              builder: (_) =>
                  ReederDialog(title: copy.save, message: copy.hint, actions: [
                    ReederDialogAction(
                        label: AppLocalizations.of(context)!.cancel),
                    ReederDialogAction(
                        label: AppLocalizations.of(context)!.save, value: true),
                  ]));
          if (confirmed != true || !context.mounted) return;
          try {
            await ref.read(activeAccountIdProvider.future);
            if (!context.mounted || !_active(ref, account)) return;
            final text = articleParagraphs(content).join('\n\n');
            if (text.isEmpty) {
              ReederToast.show(context, copy.noText, isError: true);
              return;
            }
            final saved = await ref
                .read(articleArchiveServiceProvider)
                .save(account, item, text, source: source);
            if (!context.mounted || !_active(ref, account)) return;
            ref.invalidate(articleArchivesProvider(account));
            ReederToast.show(context, saved ? copy.saved : copy.exists);
          } catch (_) {
            if (context.mounted) {
              ReederToast.show(context, copy.failed, isError: true);
            }
          }
        });
  }
}

void _open(BuildContext context, int? account) {
  Navigator.of(context).push(CupertinoPageRoute<void>(
      builder: (_) => ArticleArchivePage(account: account)));
}

class ArticleArchiveTile extends ConsumerWidget {
  const ArticleArchiveTile({super.key, required this.account});
  final int? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ArchiveText.of(context);
    return ReederListTile(
      title: copy.title,
      subtitle: copy.hint,
      trailing: Text(ref
          .watch(articleArchivesProvider(account))
          .when(data: _total, error: (_, __) => '—', loading: () => '…')),
      showDisclosure: true,
      showSeparator: false,
      onTap: () => _open(context, account),
    );
  }
}

final _bodyProvider = FutureProvider.autoDispose
    .family<List<String>, (int?, ArchivedArticle)>((ref, key) async {
  final text =
      await ref.watch(articleArchiveServiceProvider).read(key.$1, key.$2);
  return text.split('\n\n');
});

class ArticleArchivePage extends ConsumerWidget {
  const ArticleArchivePage({super.key, required this.account, this.entry});
  final int? account;
  final ArchivedArticle? entry;

  Future<void> _delete(
      BuildContext context, WidgetRef ref, ArchivedArticle article) async {
    final copy = ArchiveText.of(context);
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(title: copy.remove, actions: [
              ReederDialogAction(label: l10n.cancel),
              ReederDialogAction(
                  label: l10n.delete, isDestructive: true, value: true),
            ]));
    if (confirmed != true || !context.mounted || !_active(ref, account)) return;
    try {
      await ref.read(articleArchiveServiceProvider).delete(account, article);
      if (context.mounted) ref.invalidate(articleArchivesProvider(account));
    } catch (_) {
      if (context.mounted) {
        ReederToast.show(context, copy.failed, isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ArchiveText.of(context);
    final theme = ReederTheme.of(context);
    final active =
        ref.watch(activeAccountIdProvider).asData == AsyncData<int?>(account) &&
            !ref.watch(resettingDataProvider);
    final selected = active ? entry : null;
    String title(ArchivedArticle item) =>
        item.title.isEmpty ? copy.untitled : item.title;
    Widget loading() => const Center(child: CupertinoActivityIndicator());
    Widget error(Object _, StackTrace __) => Center(child: Text(copy.failed));
    return ReederScaffold(
      navBar: ReederNavBar(
        title: selected == null ? copy.title : title(selected),
        showBackButton: true,
        onBack: () => Navigator.pop(context),
      ),
      body: !active
          ? const SizedBox.shrink()
          : selected != null
              ? ref.watch(_bodyProvider((account, selected))).when(
                  loading: loading,
                  error: error,
                  data: (paragraphs) => ListView.builder(
                        padding: const EdgeInsets.all(20),
                        itemCount: paragraphs.length,
                        itemBuilder: (_, index) => Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Text(paragraphs[index],
                                style: theme.typography.body
                                    .copyWith(height: 1.6))),
                      ))
              : ref.watch(articleArchivesProvider(account)).when(
                  loading: loading,
                  error: error,
                  data: (entries) => ListView.builder(
                        itemCount: entries.length + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                    '${_total(entries)} · ${copy.hint}${entries.isEmpty ? '\n\n${copy.empty}' : ''}',
                                    style: theme.typography.summary));
                          }
                          final item = entries[index - 1];
                          return ReederListTile(
                            title: title(item),
                            subtitle: [
                              if (item.source.isNotEmpty) item.source,
                              item.savedAt.toString().split(' ').first,
                              _size(item.bytes)
                            ].join(' · '),
                            trailing: ReederButton.icon(
                                label: AppLocalizations.of(context)!.delete,
                                icon: const Icon(CupertinoIcons.trash),
                                onPressed: () => _delete(context, ref, item)),
                            onTap: () => Navigator.of(context).push(
                                CupertinoPageRoute<void>(
                                    builder: (_) => ArticleArchivePage(
                                        account: account, entry: item))),
                          );
                        },
                      )),
    );
  }
}
