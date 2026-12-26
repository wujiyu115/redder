import 'package:flutter/widgets.dart';

/// Local zh/en copy for filter auto actions (l10n ARB files are frozen).
class FilterActionStrings {
  const FilterActionStrings(this.zh);

  final bool zh;

  factory FilterActionStrings.of(BuildContext context) =>
      FilterActionStrings(Localizations.localeOf(context)
          .languageCode
          .toLowerCase()
          .startsWith('zh'));

  String get sectionTitle => zh ? '自动动作' : 'Auto actions';
  String get sectionDescription => zh
      ? '命中筛选的新文章会自动执行以下动作。仅对新文章生效，不会追溯已有文章。公开、共享或自动发布标签不可选。'
      : 'New articles matching this filter run these actions automatically. New articles only; existing articles are not touched. Public, shared and auto-published tags cannot be selected.';
  String get enableLabel => zh ? '启用自动动作' : 'Enable auto actions';
  String get enableDescription => zh ? '仅对新文章生效' : 'New articles only';
  String get laterLabel => zh ? '加入 Later（稍后阅读）' : 'Add to Later';
  String get privateTagsLabel => zh ? '私人标签' : 'Private tags';
  String get noPrivateTags =>
      zh ? '当前账号没有可用于自动动作的私人标签' : 'No private tags available for this account';
  String get previewButton => zh ? '预览匹配文章' : 'Preview matches';
  String get previewLoading => zh ? '正在匹配…' : 'Matching…';
  String get previewError => zh ? '预览失败' : 'Preview failed';
  String previewCount(int count) =>
      zh ? '当前匹配 $count 篇现有文章（仅作预览）' : '$count existing matches (preview only)';
  String get previewSamples => zh ? '样例标题' : 'Sample titles';
  String get noMatches => zh ? '当前没有匹配的现有文章' : 'No existing matches';
  String get saveHint => zh
      ? '保存后只处理之后出现的新文章'
      : 'Only articles arriving after saving are processed';
}
