import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../data/datasources/local/article_local_ds.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../media/media_launcher.dart';
import 'article_selection.dart';
import 'excerpts.dart';
import 'excerpt_share_card.dart';

class ExcerptsPage extends ConsumerStatefulWidget {
  const ExcerptsPage({super.key, this.notesOnly = false});
  final bool notesOnly;
  @override
  ConsumerState<ExcerptsPage> createState() => _ExcerptsPageState();
}

class _ExcerptsPageState extends ConsumerState<ExcerptsPage> {
  String query = '';
  String? tag;
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _open(Excerpt entry) async {
    final item = await ArticleLocalDataSource().getById(entry.articleId);
    if (!mounted || (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
      return;
    }
    if (item == null ||
        (item.accountId ?? 0) != entry.scope ||
        item.url != entry.url ||
        (entry.second != null && resolveMediaKind(item) != MediaKind.audio)) {
      ReederToast.show(
          context, AppLocalizations.of(context)!.excerptUnavailable);
      return;
    }
    if (entry.second != null) {
      await launchMedia(context, ref, item,
          timelineId: 'podcasts',
          feedTitle: entry.source,
          startPosition: Duration(seconds: entry.second!));
    } else {
      context.push('/timeline/all/article/${entry.articleId}',
          extra: {'excerptId': entry.id, 'forceReader': entry.reader});
    }
  }

  Future<void> _shareCard(Excerpt entry) async {
    final t = AppLocalizations.of(context)!;
    Directory? dir;
    try {
      dir = await (await getTemporaryDirectory()).createTemp('excerpt-card-');
      final bytes = await renderExcerptShareCard(
        title: entry.title,
        source: entry.source,
        quote: entry.quote,
        note: entry.note,
      );
      final file = File('${dir.path}/excerpt.png');
      await file.writeAsBytes(bytes);
      if (!mounted || (ref.read(accountSwitchProvider) ?? 0) != entry.scope)
        return;
      final box = context.findRenderObject()! as RenderBox;
      await Share.shareXFiles([XFile(file.path, mimeType: 'image/png')],
          subject: entry.title,
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size);
    } catch (e) {
      if (mounted) {
        ReederToast.show(context, t.errorWithMessage(e.toString()),
            isError: true);
      }
    } finally {
      await dir?.delete(recursive: true);
    }
  }

  Future<void> _edit(Excerpt entry) async {
    final t = AppLocalizations.of(context)!;
    var note = entry.note;
    var labels = entry.tags.join(', ');
    final ok = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(
                title: widget.notesOnly ? t.editPrivateNote : t.editExcerpt,
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(entry.label),
                  CupertinoTextFormFieldRow(
                      initialValue: note,
                      placeholder: t.privateNote,
                      minLines: 2,
                      maxLines: 6,
                      onChanged: (s) => note = s),
                  CupertinoTextFormFieldRow(
                      initialValue: labels,
                      placeholder: t.excerptLabels,
                      onChanged: (s) => labels = s),
                ]),
                actions: [
                  ReederDialogAction(label: t.cancel),
                  ReederDialogAction(
                      label: t.save, value: true, isDefault: true)
                ]));
    if (!mounted ||
        ok != true ||
        (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
      return;
    }
    if (widget.notesOnly && note.trim().isEmpty) {
      await confirmRemoveExcerpt(context, ref, entry, noteOnly: true);
      return;
    }
    await updateNote(entry, note, tags: labels);
    if (mounted) ref.invalidate(excerptsProvider);
  }

  Future<void> _export(List<Excerpt> entries) async {
    final t = AppLocalizations.of(context)!;
    Directory? dir;
    try {
      dir = await (await getTemporaryDirectory()).createTemp('excerpts-');
      final file = await File('${dir.path}/Reeder.md')
          .writeAsString(excerptsMarkdown(entries));
      if (!mounted ||
          (ref.read(accountSwitchProvider) ?? 0) != entries.first.scope) {
        return;
      }
      final box = context.findRenderObject()! as RenderBox;
      await Share.shareXFiles([XFile(file.path, mimeType: 'text/markdown')],
          subject: widget.notesOnly ? t.privateNotes : t.myExcerpts,
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size);
    } catch (e) {
      if (mounted) {
        ReederToast.show(context, t.errorWithMessage(e.toString()),
            isError: true);
      }
    } finally {
      await dir?.delete(recursive: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    ref.listen(accountSwitchProvider, (_, __) {
      search.clear();
      setState(() {
        query = '';
        tag = null;
      });
    });
    final account = ref.watch(accountSwitchProvider);
    final result = ref.watch(excerptsProvider((account, null)));
    final notesOnly = widget.notesOnly;
    final entries = (result.asData?.value ?? const <Excerpt>[])
        .where((e) => !notesOnly || e.note.trim().isNotEmpty);
    final tags = entries.expand((e) => e.tags).toSet();
    // Keep an empty filter selectable after editing its last note. Export must
    // never silently expand from one tag to the entire account.
    if (tag != null) tags.add(tag!);
    final visible = entries
        .where((e) =>
            (tag == null || e.tags.contains(tag)) &&
            [e.title, e.source, e.note, e.label, ...e.tags]
                .any((s) => s.toLowerCase().contains(query)))
        .toList();
    final detail =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    return ReederScaffold(
        navBar: ReederNavBar(
            title: notesOnly ? t.privateNotes : t.myExcerpts,
            showBackButton: true,
            onBack: () => context.pop(),
            actions: [
              if (notesOnly)
                ReederButton.text(
                    label: t.exportNotes(visible.length),
                    disabled: visible.isEmpty,
                    onPressed: () => _export(visible))
              else
                ReederButton.icon(
                    label: t.exportMarkdown,
                    icon: const Icon(CupertinoIcons.share),
                    disabled: visible.isEmpty,
                    onPressed: () => _export(visible))
            ]),
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: CupertinoSearchTextField(
                  controller: search,
                  placeholder: t.search,
                  onChanged: (s) =>
                      setState(() => query = s.trim().toLowerCase()))),
          if (tags.isNotEmpty)
            SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final label in tags)
                    ReederButton.text(
                        label: tag == label ? '✓ $label' : '#$label',
                        onPressed: () =>
                            setState(() => tag = tag == label ? null : label))
                ])),
          Expanded(
              child: result.when(
                  loading: () =>
                      const Center(child: CupertinoActivityIndicator()),
                  error: (e, _) =>
                      Center(child: Text(t.errorWithMessage(e.toString()))),
                  data: (_) => visible.isEmpty
                      ? Center(
                          child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                  notesOnly &&
                                          entries.isEmpty &&
                                          tag == null &&
                                          query.isEmpty
                                      ? t.noPrivateNotes
                                      : t.noResultsFound,
                                  textAlign: TextAlign.center,
                                  style: detail)))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (_, i) {
                            final e = visible[i];
                            return Container(
                                key: ValueKey(e.id),
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 12, 12),
                                decoration: BoxDecoration(
                                    border: Border(
                                        bottom: BorderSide(
                                            color: theme.separatorColor,
                                            width: .5))),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        Expanded(
                                            child: Text(
                                                [e.source, e.title]
                                                    .where((s) => s.isNotEmpty)
                                                    .join(' · '),
                                                style: detail)),
                                        ReederButton.icon(
                                            label: t.shareExcerptCard,
                                            icon: const Icon(
                                                CupertinoIcons.photo),
                                            onPressed: () => _shareCard(e)),
                                        ReederButton.icon(
                                            label: notesOnly
                                                ? t.editPrivateNote
                                                : t.editExcerpt,
                                            icon: const Icon(
                                                CupertinoIcons.pencil),
                                            onPressed: () => _edit(e)),
                                        ReederButton.icon(
                                            label: t.delete,
                                            icon: const Icon(
                                                CupertinoIcons.trash),
                                            onPressed: () =>
                                                confirmRemoveExcerpt(
                                                    context, ref, e,
                                                    noteOnly: notesOnly))
                                      ]),
                                      CupertinoButton(
                                          padding: EdgeInsets.zero,
                                          alignment: Alignment.centerLeft,
                                          onPressed: () => _open(e),
                                          child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                    notesOnly
                                                        ? e.note
                                                        : e.label,
                                                    style: theme.typography.body
                                                        .copyWith(
                                                            color: theme
                                                                .primaryTextColor)),
                                                if (e.note.isNotEmpty)
                                                  Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              top: 6),
                                                      child: Text(
                                                          notesOnly
                                                              ? e.label
                                                              : e.note,
                                                          style: detail)),
                                                if (e.tags.isNotEmpty)
                                                  Text(
                                                      e.tags
                                                          .map((s) => '#$s')
                                                          .join('  '),
                                                      style: detail.copyWith(
                                                          color: theme
                                                              .accentColor))
                                              ])),
                                    ]));
                          }))),
        ]));
  }
}
