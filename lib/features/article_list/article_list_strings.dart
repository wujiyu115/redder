import 'package:flutter/widgets.dart';

/// Localized copy for article-list features not yet in the generated l10n
/// catalogs. Both Chinese and English stay next to the feature code.
class ArticleListStrings {
  const ArticleListStrings(this._zh);

  factory ArticleListStrings.of(BuildContext context) => ArticleListStrings(
      Localizations.maybeLocaleOf(context)?.languageCode == 'zh');

  final bool _zh;

  String foldDuplicates(int count) =>
      _zh ? '折叠 $count 篇近似' : 'Fold $count similar';
  String unfoldDuplicates(int count) =>
      _zh ? '展开 $count 篇近似' : 'Show $count similar';
  String get highlightFeed => _zh ? '重点标记栏目' : 'Highlight source';
  String get unhighlightFeed => _zh ? '撤销栏目标记' : 'Unhighlight source';
  String get highlightAuthor => _zh ? '重点标记作者' : 'Highlight author';
  String get unhighlightAuthor => _zh ? '撤销作者标记' : 'Unhighlight author';
  String get highlightFailed => _zh ? '无法保存重点标记' : 'Could not save highlight';
  String get highlighted => _zh ? '重点标记' : 'Highlighted';
}
