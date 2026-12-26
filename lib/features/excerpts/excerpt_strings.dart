import 'package:flutter/widgets.dart';

/// Localized copy for excerpt features that is not in the generated l10n
/// catalogs yet. Both Chinese and English are kept next to the feature code.
class ExcerptStrings {
  const ExcerptStrings(this._zh);

  factory ExcerptStrings.of(BuildContext context) =>
      ExcerptStrings(Localizations.localeOf(context).languageCode == 'zh');

  final bool _zh;

  String get collection => _zh ? '合成合辑' : 'Collection';
  String get collectionPreview => _zh ? '合辑预览' : 'Collection preview';
  String get selectExcerpts => _zh ? '选择摘录' : 'Select excerpts';
  String selectedCount(int count) =>
      _zh ? '已选 $count 条' : '$count selected';
  String get preview => _zh ? '预览' : 'Preview';
  String get copy => _zh ? '复制' : 'Copy';
  String get copied => _zh ? '已复制 Markdown' : 'Markdown copied';
  String get shareExport => _zh ? '分享导出' : 'Share export';
  String get includePrivateNotes =>
      _zh ? '包含私人笔记' : 'Include private notes';
  String get sharePreviewTitle => _zh ? '分享前确认' : 'Review before sharing';
  String get includePrivateNote =>
      _zh ? '附带私人笔记（默认不包含）' : 'Attach private note (off by default)';
  String get share => _zh ? '分享' : 'Share';
  String get obsidianExport => _zh ? 'Obsidian 导出' : 'Export to Obsidian';
  String obsidianExported(int count, String path) => _zh
      ? '已追加 $count 条到 ${path.split('/').last}'
      : 'Appended $count to ${path.split('/').last}';
  String get obsidianUpToDate => _zh ? '没有新的摘录可导出' : 'No new excerpts';
  String obsidianFailed(String error) =>
      _zh ? '导出失败：$error' : 'Export failed: $error';
  String get selectRange => _zh ? '选择区间' : 'Select range';
  String get rangeHint =>
      _zh ? '点选起始句，再点结束句' : 'Tap the first sentence, then the last';
  String get rangePickEnd =>
      _zh ? '已选起始句，再点结束句' : 'Start picked — tap the last sentence';
  String get saveRange => _zh ? '保存区间摘录' : 'Save range excerpt';
  String get rangeSaved => _zh ? '已保存区间摘录' : 'Range excerpt saved';
  String get rangeUnavailable =>
      _zh ? '这段逐字稿没有时间轴' : 'This transcript has no timestamps';
}
