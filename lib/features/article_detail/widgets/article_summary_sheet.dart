import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../article_summary.dart';
import 'article_find.dart';
import 'reading_shortcuts.dart';

Future<ArticleMatches?> showArticleSummary(
    BuildContext context, String title, String source) {
  final theme = ReederTheme.of(context);
  final t = AppLocalizations.of(context)!;
  late final sentences = ArticleSummarySentence.extract(title, source);
  var locating = false;
  var missed = false;

  String message(BuildContext context, bool failed, bool empty) {
    if (missed) return t.noArticleHit;
    if (failed) {
      return readingText(context, '暂时无法提取原句。', 'Could not extract sentences.');
    }
    if (empty) {
      return readingText(context, '正文中没有足够的完整句子可供摘录。',
          'There are too few complete sentences to summarize.');
    }
    return readingText(context, '仅在本机摘录。轻点原句，在正文中核对。',
        'Selected on this device. Tap a sentence to see it in context.');
  }

  Future<void> select(BuildContext sheet, StateSetter setState,
      ArticleSummarySentence line) async {
    if (locating) return;
    setState(() => locating = true);
    final matches = await line.locate(title, source).onError((_, __) => null);
    if (!sheet.mounted || ModalRoute.of(sheet)?.isCurrent != true) return;
    if (matches != null) {
      Navigator.of(sheet).pop(matches);
    } else {
      setState(() {
        locating = false;
        missed = true;
      });
    }
  }

  return showCupertinoModalPopup<ArticleMatches>(
    context: context,
    builder: (context) => Container(
      constraints: const BoxConstraints(maxHeight: 560),
      decoration: BoxDecoration(
        color: theme.cardBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
            child: Row(children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                      readingText(context, '摘录式摘要', 'Extractive summary'),
                      style: theme.typography.navBarTitle),
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(t.close),
              ),
            ]),
          ),
          Flexible(
            child: FutureBuilder(
              future: sentences,
              builder: (context, snapshot) => StatefulBuilder(
                builder: (context, setState) {
                  if (locating ||
                      snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: CupertinoActivityIndicator(),
                    );
                  }
                  final lines = snapshot.data ?? const [];
                  return ListView(shrinkWrap: true, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      child: Text(
                        message(context, snapshot.hasError, lines.isEmpty),
                        style: theme.typography.caption
                            .copyWith(color: theme.secondaryTextColor),
                      ),
                    ),
                    for (final line in lines)
                      CupertinoButton(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 12),
                        onPressed: () => select(context, setState, line),
                        child: Text(line.text,
                            style: theme.typography.body
                                .copyWith(color: theme.primaryTextColor)),
                      ),
                  ]);
                },
              ),
            ),
          ),
        ]),
      ),
    ),
  );
}
