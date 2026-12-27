import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../data/datasources/local/article_local_ds.dart';
import '../../data/services/excerpt_obsidian.dart';
import '../../data/services/excerpt_review_service.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_switch.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../media/media_launcher.dart';
import '../podcast_player/podcast_controller.dart';
import 'article_selection.dart';
import 'excerpt_share_card.dart';
import 'excerpt_strings.dart';
import 'excerpts.dart';

class ExcerptsPage extends ConsumerStatefulWidget {
  const ExcerptsPage({super.key, this.notesOnly = false});
  final bool notesOnly;
  @override
  ConsumerState<ExcerptsPage> createState() => _ExcerptsPageState();
}

class _ExcerptsPageState extends ConsumerState<ExcerptsPage> {
  String query = '';
  String? tag;
  bool selecting = false;
  bool includeNotes = false;
  final selectedIds = <int>{};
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
      final end = entry.secondEnd;
      if (end != null && end > entry.second!) {
        ref.read(podcastControllerProvider.notifier).playEpisode(
              episode: item,
              feedTitle: entry.source,
              startPosition: Duration(seconds: entry.second!),
              rangeEnd: Duration(seconds: end),
              chapters: chaptersFromEpisode(item.content,
                  summary: item.summary),
            );
        context.pushNamed('podcastPlayer');
        return;
      }
      await launchMedia(context, ref, item,
          timelineId: 'podcasts',
          feedTitle: entry.source,
          startPosition: Duration(seconds: entry.second!));
    } else {
      context.push('/timeline/all/article/${entry.articleId}',
          extra: {'excerptId': entry.id, 'forceReader': entry.reader});
    }
  }

  Future<void> _addReviewCard(Excerpt entry) async {
    final s = ExcerptStrings.of(context);
    if ((ref.read(accountSwitchProvider) ?? 0) != entry.scope) return;
    final added = await addReviewCard(entry);
    if (!mounted || (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
      return;
    }
    ReederToast.show(context, added ? s.addedToReview : s.alreadyInReview);
    ref.invalidate(dueReviewCardsProvider);
  }

  Future<void> _shareCard(Excerpt entry) async {
    final t = AppLocalizations.of(context)!;
    final s = ExcerptStrings.of(context);
    final theme = ReederTheme.of(context);
    final detail =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    var includeNote = false;
    final confirmed = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => StatefulBuilder(
                builder: (_, setDialogState) => ReederDialog(
                      title: s.sharePreviewTitle,
                      content: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(entry.title,
                                style: theme.typography.body
                                    .copyWith(fontWeight: FontWeight.w600)),
                            if (entry.source.isNotEmpty)
                              Text(entry.source, style: detail),
                            const SizedBox(height: 10),
                            Text('“${entry.quote}”',
                                style: theme.typography.body),
                            if (entry.note.trim().isNotEmpty) ...[
                              const SizedBox(height: 14),
                              Row(children: [
                                Expanded(
                                    child:
                                        Text(s.includePrivateNote, style: detail)),
                                ReederSwitch(
                                    value: includeNote,
                                    onChanged: (v) => setDialogState(
                                        () => includeNote = v)),
                              ]),
                              if (includeNote)
                                Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(entry.note, style: detail)),
                            ],
                          ]),
                      actions: [
                        ReederDialogAction(label: t.cancel),
                        ReederDialogAction(
                            label: s.share, value: true, isDefault: true),
                      ],
                    )));
    if (confirmed != true ||
        !mounted ||
        (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
      return;
    }
    Directory? dir;
    try {
      dir = await (await getTemporaryDirectory()).createTemp('excerpt-card-');
      final bytes = await renderExcerptShareCard(
        title: entry.title,
        source: entry.source,
        quote: entry.quote,
        note: includeNote ? entry.note : '',
      );
      final file = File('${dir.path}/excerpt.png');
      await file.writeAsBytes(bytes);
      if (!mounted || (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
        return;
      }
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
    if (entries.isEmpty ||
        (ref.read(accountSwitchProvider) ?? 0) != entries.first.scope) {
      return;
    }
    await _shareMarkdown(excerptsMarkdown(entries),
        widget.notesOnly ? t.privateNotes : t.myExcerpts);
  }

  Future<void> _shareMarkdown(String markdown, String subject) async {
    final t = AppLocalizations.of(context)!;
    Directory? dir;
    try {
      dir = await (await getTemporaryDirectory()).createTemp('excerpts-');
      final file =
          await File('${dir.path}/Reeder.md').writeAsString(markdown);
      if (!mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      await Share.shareXFiles([XFile(file.path, mimeType: 'text/markdown')],
          subject: subject,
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

  String _collectionMarkdown(List<Excerpt> entries) =>
      excerptsMarkdown(entries, includeNotes: includeNotes);

  void _toggleSelected(int id) => setState(() {
        if (!selectedIds.add(id)) selectedIds.remove(id);
      });

  Future<void> _copyCollection(List<Excerpt> entries) async {
    if (entries.isEmpty) return;
    final s = ExcerptStrings.of(context);
    await Clipboard.setData(
        ClipboardData(text: _collectionMarkdown(entries)));
    if (mounted) ReederToast.show(context, s.copied);
  }

  Future<void> _exportCollection(List<Excerpt> entries) async {
    if (entries.isEmpty) return;
    final t = AppLocalizations.of(context)!;
    await _shareMarkdown(_collectionMarkdown(entries), t.myExcerpts);
  }

  Future<void> _previewCollection(List<Excerpt> entries) async {
    if (entries.isEmpty) return;
    final t = AppLocalizations.of(context)!;
    final s = ExcerptStrings.of(context);
    final theme = ReederTheme.of(context);
    final detail =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    final markdown = _collectionMarkdown(entries);
    await ReederDialog.show<void>(
        context: context,
        builder: (dialogContext) => ReederDialog(
              width: 540,
              title: s.collectionPreview,
              content: SizedBox(
                  width: double.maxFinite,
                  height: MediaQuery.sizeOf(dialogContext).height * .55,
                  child: Column(children: [
                    Expanded(
                        child: ListView.builder(
                            itemCount: entries.length,
                            itemBuilder: (_, i) {
                              final entry = entries[i];
                              return CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 6),
                                  alignment: Alignment.centerLeft,
                                  onPressed: () {
                                    Navigator.of(dialogContext).pop();
                                    _open(entry);
                                  },
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                            [entry.source, entry.title]
                                                .where((v) => v.isNotEmpty)
                                                .join(' · '),
                                            style: detail),
                                        Text(entry.label,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.typography.body),
                                      ]));
                            })),
                    Container(height: 1, color: theme.separatorColor),
                    Expanded(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(markdown, style: detail))),
                  ])),
              actions: [
                ReederDialogAction(
                    label: s.copy,
                    dismissOnTap: false,
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: markdown));
                      if (mounted) ReederToast.show(context, s.copied);
                    }),
                ReederDialogAction(
                    label: s.shareExport,
                    dismissOnTap: false,
                    onPressed: () => _shareMarkdown(markdown, t.myExcerpts)),
                ReederDialogAction(label: t.close),
              ],
            ));
  }

  Future<void> _obsidianExport(List<Excerpt> entries) async {
    final s = ExcerptStrings.of(context);
    final account = ref.read(accountSwitchProvider) ?? 0;
    final scoped = entries.where((e) => e.scope == account).toList();
    if (scoped.isEmpty) return;
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null ||
        !mounted ||
        (ref.read(accountSwitchProvider) ?? 0) != account) {
      return;
    }
    try {
      final result = await const ExcerptObsidianExporter().export(
          directoryPath: dir,
          scope: account,
          entries: scoped,
          includeNotes: includeNotes);
      if (!mounted || (ref.read(accountSwitchProvider) ?? 0) != account) {
        return;
      }
      ReederToast.show(
          context,
          result.appended == 0
              ? s.obsidianUpToDate
              : s.obsidianExported(result.appended, result.path));
    } catch (e) {
      if (mounted) {
        ReederToast.show(context, s.obsidianFailed(e.toString()), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final theme = ReederTheme.of(context);
    final s = ExcerptStrings.of(context);
    ref.listen(accountSwitchProvider, (_, __) {
      search.clear();
      setState(() {
        query = '';
        tag = null;
        selecting = false;
        includeNotes = false;
        selectedIds.clear();
      });
    });
    final account = ref.watch(accountSwitchProvider);
    final result = ref.watch(excerptsProvider((account, null)));
    final notesOnly = widget.notesOnly;
    final all = result.asData?.value ?? const <Excerpt>[];
    final entries = all.where((e) => !notesOnly || e.note.trim().isNotEmpty);
    final selected =
        all.where((e) => selectedIds.contains(e.id)).toList(growable: false);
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
              if (selecting)
                ReederButton.text(
                    label: t.cancel,
                    onPressed: () => setState(() {
                          selecting = false;
                          includeNotes = false;
                          selectedIds.clear();
                        }))
              else ...[
                if (!notesOnly)
                  ReederButton.icon(
                      label: s.obsidianExport,
                      icon: const Icon(CupertinoIcons.folder),
                      disabled: visible.isEmpty,
                      onPressed: () => _obsidianExport(visible)),
                if (!notesOnly)
                  ReederButton.icon(
                      label: s.selectExcerpts,
                      icon: const Icon(CupertinoIcons.check_mark_circled),
                      disabled: visible.isEmpty,
                      onPressed: () => setState(() {
                            selecting = true;
                            includeNotes = false;
                            selectedIds.clear();
                          })),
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
              ]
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
          if (selecting)
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(children: [
                  Row(children: [
                    Expanded(
                        child: Text(s.selectedCount(selectedIds.length),
                            style: detail)),
                    Text(s.includePrivateNotes, style: detail),
                    const SizedBox(width: 6),
                    ReederSwitch(
                        value: includeNotes,
                        onChanged: (v) => setState(() => includeNotes = v)),
                  ]),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        ReederButton.text(
                            label: s.preview,
                            disabled: selected.isEmpty,
                            onPressed: () => _previewCollection(selected)),
                        ReederButton.text(
                            label: s.copy,
                            disabled: selected.isEmpty,
                            onPressed: () => _copyCollection(selected)),
                        ReederButton.text(
                            label: s.shareExport,
                            disabled: selected.isEmpty,
                            onPressed: () => _exportCollection(selected)),
                        ReederButton.text(
                            label: s.obsidianExport,
                            disabled: selected.isEmpty,
                            onPressed: () => _obsidianExport(selected)),
                      ]))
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
                            final checked = selectedIds.contains(e.id);
                            return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: selecting
                                    ? () => _toggleSelected(e.id)
                                    : null,
                                child: Container(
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
                                        if (selecting)
                                          Padding(
                                              padding: const EdgeInsets.only(
                                                  right: 8),
                                              child: Icon(
                                                  checked
                                                      ? CupertinoIcons
                                                          .check_mark_circled_solid
                                                      : CupertinoIcons.circle,
                                                  color: checked
                                                      ? theme.accentColor
                                                      : theme
                                                          .tertiaryTextColor)),
                                        Expanded(
                                            child: Text(
                                                [e.source, e.title]
                                                    .where((v) => v.isNotEmpty)
                                                    .join(' · '),
                                                style: detail)),
                                        if (!selecting) ...[
                                          ReederButton.icon(
                                              label: s.addToReview,
                                              icon: const Icon(
                                                  CupertinoIcons.bookmark),
                                              onPressed: () =>
                                                  _addReviewCard(e)),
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
                                        ]
                                      ]),
                                      CupertinoButton(
                                          padding: EdgeInsets.zero,
                                          alignment: Alignment.centerLeft,
                                          onPressed: selecting
                                              ? () => _toggleSelected(e.id)
                                              : () => _open(e),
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
                                    ])));
                          }))),
        ]));
  }
}
