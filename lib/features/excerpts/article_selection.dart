import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'excerpts.dart';

/// Match the saved paragraph first. Only fall back to a unique quote.
(String, String?) markedArticle(
    String source, List<Excerpt> entries, int? target) {
  if (entries.isEmpty) return (source, null);
  final root = dom.Element.tag('div')
    ..nodes.addAll(html.parseFragment(source).nodes.toList());
  final nodes = <dom.Text>[];
  void visit(dom.Node node) {
    if (node is dom.Text) nodes.add(node);
    if (node is! dom.Element ||
        const {'script', 'style', 'noscript', 'template'}
            .contains(node.localName) ||
        node.attributes.containsKey('hidden')) {
      return;
    }
    for (final child in node.nodes) {
      visit(child);
    }
  }

  visit(root);
  final raw = nodes.map((n) => n.data).join();
  final spaces = RegExp(r'\s+');
  String normalize(String value) => value.replaceAll(spaces, '');
  final text = normalize(raw);
  final offsets = RegExp(r'\S').allMatches(raw).map((m) => m.start).toList();
  final ranges = <(int, int)>[];
  int? focus;
  for (final entry in entries) {
    final quote = normalize(entry.quote);
    if (quote.isEmpty) continue;
    final paragraph = normalize(entry.context);
    final base = text.indexOf(paragraph);
    final within = paragraph.indexOf(quote);
    final uniqueContext = base >= 0 &&
        within >= 0 &&
        text.indexOf(paragraph, base + 1) < 0 &&
        paragraph.indexOf(quote, within + 1) < 0;
    final start = uniqueContext ? base + within : text.indexOf(quote);
    if (start < 0 || (!uniqueContext && text.indexOf(quote, start + 1) >= 0)) {
      continue;
    }
    final range = (offsets[start], offsets[start + quote.length - 1] + 1);
    ranges.add(range);
    if (entry.id == target) focus = range.$1;
  }
  if (ranges.isEmpty) return (source, null);
  final anchor = focus == null ? null : 'reeder-highlight-$target';
  var offset = 0;
  for (final node in nodes) {
    final value = node.data;
    final end = offset + value.length;
    final cuts = <int>{offset, end};
    for (final (a, b) in ranges) {
      if (a > offset && a < end) cuts.add(a);
      if (b > offset && b < end) cuts.add(b);
    }
    final sorted = cuts.toList()..sort();
    var from = 0;
    for (var i = 0; i < sorted.length - 1; i++) {
      final start = sorted[i];
      if (!ranges.any((r) => r.$1 <= start && start < r.$2)) continue;
      final left = start - offset;
      final right = sorted[i + 1] - offset;
      final parent = node.parentNode!;
      if (left > from) {
        parent.insertBefore(dom.Text(value.substring(from, left)), node);
      }
      final span = dom.Element.tag('span')
        ..text = value.substring(left, right)
        ..attributes['style'] =
            'text-decoration:underline;background-color:#ffe8a1;color:#252525';
      if (start == focus && anchor != null) span.id = anchor;
      parent.insertBefore(span, node);
      from = right;
    }
    if (from > 0) node.data = value.substring(from);
    offset = end;
  }
  return (root.innerHtml, anchor);
}

Future<String?> editNote(BuildContext context, String quote,
    {String initial = ''}) {
  final text = AppLocalizations.of(context)!;
  var note = initial;
  return ReederDialog.show<String>(
      context: context,
      builder: (dialog) => ReederDialog(
              title: text.privateNote,
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(quote, maxLines: 4, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                CupertinoTextFormFieldRow(
                    initialValue: initial,
                    padding: EdgeInsets.zero,
                    placeholder: text.privateNote,
                    autofocus: true,
                    minLines: 2,
                    maxLines: 6,
                    onChanged: (value) => note = value)
              ]),
              actions: [
                ReederDialogAction(label: text.cancel),
                ReederDialogAction(
                    label: text.save,
                    dismissOnTap: false,
                    onPressed: () => Navigator.pop(dialog, note.trim()))
              ]));
}

Future<bool> confirmRemoveExcerpt(
    BuildContext context, WidgetRef ref, Excerpt entry,
    {bool noteOnly = false}) async {
  final t = AppLocalizations.of(context)!;
  final yes = await ReederDialog.show<bool>(
      context: context,
      builder: (_) => ReederDialog(
              title: noteOnly ? t.privateNotes : t.myExcerpts,
              message: noteOnly ? t.removePrivateNote : t.removeExcerpt,
              actions: [
                ReederDialogAction(label: t.cancel),
                ReederDialogAction(
                    label: t.delete, value: true, isDestructive: true)
              ]));
  if (yes != true ||
      !context.mounted ||
      (ref.read(accountSwitchProvider) ?? 0) != entry.scope) {
    return false;
  }
  if (noteOnly) {
    await updateNote(entry, '');
  } else {
    await deleteExcerpt(entry);
  }
  if (context.mounted) ref.invalidate(excerptsProvider);
  return true;
}

Future<Excerpt?> chooseHighlight(
    BuildContext context, WidgetRef ref, List<Excerpt> entries) {
  final t = AppLocalizations.of(context)!;
  final theme = ReederTheme.of(context);
  return ReederDialog.show<Excerpt>(
      context: context,
      builder: (dialog) => ReederDialog(
          title: t.myExcerpts,
          content: SizedBox(
              height: MediaQuery.sizeOf(dialog).height * .45,
              width: double.maxFinite,
              child: ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    return Row(children: [
                      Expanded(
                          child: CupertinoButton(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              alignment: Alignment.centerLeft,
                              onPressed: () => Navigator.pop(dialog, e),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(e.label,
                                        style: theme.typography.body.copyWith(
                                            color: theme.primaryTextColor)),
                                    if (e.note.isNotEmpty)
                                      Text(e.note,
                                          style: theme.typography.caption
                                              .copyWith(
                                                  color:
                                                      theme.secondaryTextColor))
                                  ]))),
                      ReederButton.icon(
                          label: t.delete,
                          icon: const Icon(CupertinoIcons.trash),
                          onPressed: () async {
                            if (await confirmRemoveExcerpt(dialog, ref, e) &&
                                dialog.mounted) {
                              Navigator.pop(dialog);
                            }
                          })
                    ]);
                  })),
          actions: [ReederDialogAction(label: t.cancel)]));
}

class ArticleSelection extends ConsumerStatefulWidget {
  const ArticleSelection(
      {super.key,
      required this.item,
      required this.reader,
      required this.bodyKey,
      required this.child,
      this.onReadFromSelection});
  final FeedItem item;
  final bool reader;
  final GlobalKey bodyKey;
  final Widget child;
  final void Function(String quote, String paragraph)? onReadFromSelection;
  @override
  ConsumerState<ArticleSelection> createState() => _ArticleSelectionState();
}

class _ArticleSelectionState extends ConsumerState<ArticleSelection> {
  String selection = '';
  String _paragraph(String quote, Offset anchor) {
    var nearest = double.infinity;
    var paragraph = '';
    void visit(RenderObject node) {
      if (node is RenderParagraph && node.hasSize) {
        final value = node.text.toPlainText(includePlaceholders: false);
        final distance = (node.localToGlobal(Offset.zero).dy - anchor.dy).abs();
        if (value.contains(quote) && distance < nearest) {
          nearest = distance;
          paragraph = value;
        }
      } else {
        node.visitChildren(visit);
      }
    }

    widget.bodyKey.currentContext?.findRenderObject()?.visitChildren(visit);
    return paragraph;
  }

  Future<void> save(SelectableRegionState region, bool withNote) async {
    final quote = selection.replaceAll('\uFFFC', '').trim();
    final item = widget.item;
    final reader = widget.reader;
    if (quote.isEmpty) return;
    final paragraph =
        _paragraph(quote, region.contextMenuAnchors.primaryAnchor);
    region.clearSelection();
    final note = withNote ? await editNote(context, quote) : '';
    if (!mounted ||
        note == null ||
        ref.read(accountSwitchProvider) != item.accountId) {
      return;
    }
    try {
      await saveHighlight(item, quote, paragraph, note, reader);
      if (mounted) ref.invalidate(excerptsProvider);
    } catch (e) {
      if (mounted) {
        ReederToast.show(context,
            AppLocalizations.of(context)!.errorWithMessage(e.toString()),
            isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return SelectableRegion(
        selectionControls: cupertinoTextSelectionHandleControls,
        onSelectionChanged: (value) => selection = value?.plainText ?? '',
        contextMenuBuilder: (_, region) =>
            CupertinoAdaptiveTextSelectionToolbar.buttonItems(
                anchors: region.contextMenuAnchors,
                buttonItems: [
                  if (widget.onReadFromSelection != null)
                    ContextMenuButtonItem(
                        label: t.readFromHere,
                        onPressed: () {
                          final quote =
                              selection.replaceAll('\uFFFC', '').trim();
                          if (quote.isEmpty) return;
                          final paragraph = _paragraph(
                              quote, region.contextMenuAnchors.primaryAnchor);
                          region.clearSelection();
                          widget.onReadFromSelection!(quote, paragraph);
                        }),
                  ContextMenuButtonItem(
                      label: t.highlightText,
                      onPressed: () => save(region, false)),
                  ContextMenuButtonItem(
                      label: t.privateNote,
                      onPressed: () => save(region, true)),
                  ...region.contextMenuButtonItems,
                ]),
        child: widget.child);
  }
}
