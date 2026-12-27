import 'package:flutter/widgets.dart';

/// Local zh/en copy for filter rule combination and match preview
/// (l10n ARB files are frozen).
class FilterEditorStrings {
  const FilterEditorStrings(this.zh);

  final bool zh;

  factory FilterEditorStrings.of(BuildContext context) =>
      FilterEditorStrings(Localizations.localeOf(context)
          .languageCode
          .toLowerCase()
          .startsWith('zh'));

  String get invalidSearch => zh
      ? '保存的搜索规则已损坏。请重新输入搜索词并检查搜索条件，修复前无法预览或保存。'
      : 'This saved search is invalid. Enter a new query and check the search filters before previewing or saving.';
  String get unavailable => zh
      ? '此筛选在当前账号下不可用。请返回筛选列表。'
      : 'This filter is unavailable for the current account. Return to the filter list.';
  String get invalidTimeline => zh
      ? '保存的搜索规则已损坏，请编辑筛选以修复。'
      : 'This saved search is invalid. Edit the filter to repair it.';

  String get matchModeTitle => zh ? '关键词组合' : 'Keyword combination';
  String get matchModeDescription => zh
      ? '满足任一：包含任意关键词即命中；满足全部：需同时包含所有关键词。排除关键词始终排除。'
      : 'Any: one keyword is enough. All: every keyword is required. Exclude keywords always veto.';
  String get matchAnyLabel => zh ? '满足任一' : 'Match any';
  String get matchAllLabel => zh ? '满足全部' : 'Match all';

  String get previewSectionTitle => zh ? '匹配预览' : 'Match preview';
  String get previewDescription => zh
      ? '统计当前账号的全部现有文章（不受时间线静音、过期范围或已读显示影响），不会写入或修改数据。'
      : 'Counts all existing articles in the current account (timeline mutes, expiry and read display are not applied). Nothing is written.';
  String get previewButton => zh ? '预览匹配文章' : 'Preview matches';
  String get previewLoading => zh ? '正在匹配…' : 'Matching…';
  String get previewError => zh ? '预览失败' : 'Preview failed';
  String previewCount(int count) =>
      zh ? '当前匹配 $count 篇现有文章（仅作预览）' : '$count existing matches (preview only)';
  String get previewSamples => zh ? '样例标题' : 'Sample titles';
  String get noMatches => zh ? '当前没有匹配的现有文章' : 'No existing matches';
}
