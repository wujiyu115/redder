import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../article_outline.dart';

Future<void> showArticleOutline(
    BuildContext context, ArticleOutline outline, ValueChanged<String> onSelect,
    {String? currentAnchor}) async {
  final theme = ReederTheme.of(context);
  final t = AppLocalizations.of(context)!;
  await showCupertinoModalPopup<void>(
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
                      child: Text(t.articleOutline,
                          style: theme.typography.navBarTitle))),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(t.close),
              ),
            ]),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: outline.entries.length,
              itemBuilder: (context, index) {
                final entry = outline.entries[index];
                final current = entry.anchor == currentAnchor;
                void select() {
                  Navigator.of(context).pop();
                  onSelect(entry.anchor);
                }

                return Semantics(
                    button: true,
                    selected: current,
                    label: entry.title,
                    onTap: select,
                    child: ExcludeSemantics(
                        child: CupertinoButton(
                      padding: EdgeInsets.only(
                          left: 20.0 + (entry.level - 1).clamp(0, 5) * 16.0,
                          right: 20,
                          top: 10,
                          bottom: 10),
                      alignment: Alignment.centerLeft,
                      onPressed: select,
                      child: Text(entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.body.copyWith(
                              color: current
                                  ? theme.accentColor
                                  : theme.primaryTextColor,
                              fontWeight: current || entry.level <= 2
                                  ? FontWeight.w600
                                  : null)),
                    )));
              },
            ),
          ),
        ]),
      ),
    ),
  );
}
