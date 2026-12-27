import 'package:flutter/widgets.dart';

/// Localized copy for chapter selection, kept next to the player until the
/// shared l10n catalogs are regenerated.
class PodcastChapterStrings {
  const PodcastChapterStrings(this._zh);

  factory PodcastChapterStrings.of(BuildContext context) =>
      PodcastChapterStrings(
          Localizations.localeOf(context).languageCode == 'zh');

  final bool _zh;

  String playSelected(int count) =>
      _zh ? '播放所选章节 ($count)' : 'Play selected chapters ($count)';
  String selectChapterNamed(String title) =>
      _zh ? '选择章节：$title' : 'Select chapter: $title';
}
