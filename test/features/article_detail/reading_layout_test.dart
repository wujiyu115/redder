import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/dark_theme.dart';
import 'package:reeder/data/datasources/local/settings_local_ds.dart';
import 'package:reeder/features/article_detail/article_photos.dart';
import 'package:reeder/features/article_detail/reading_layout.dart';

void main() {
  test(
      'legacy settings, independent presets, reset and night mode survive a reload',
      () async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final ds = SettingsLocalDataSource();
    await ds.saveSettings(AppSettingsTableCompanion.insert(
        id: const Value(0),
        maxContentWidth: const Value(760),
        compactMode: const Value(true)));
    var current = ReadingLayout.load(await ds.getSettings());
    expect(
        [current.fontSize, current.lineHeight, current.width], [16, 1.5, 760]);
    current = current
        .change(option: LayoutOption.size, value: 6)
        .change(preset: ReadingPreset.book, paper: ReadingPaper.night);
    expect(current.fontSize, 18);
    expect(current.enabled(LayoutOption.indent), isTrue);
    await ds.saveSettings(current.save());
    final saved = await ds.getSettings();
    expect(saved.compactMode, isTrue);
    current = ReadingLayout.load(saved).change(preset: ReadingPreset.news);
    expect(current.fontSize, 22);
    expect(current.width, 760);
    expect(current.theme(darkTheme).isDark, isTrue);
    expect(current.change(reset: true).fontSize, 16);
    expect(ReadingLayout.load(await ds.resetToDefaults()).preset,
        ReadingPreset.comfort);
  });
  test(
      'photo groups preserve captions, surrounding blocks, links and image order',
      () {
    final images = List.generate(
        48, (i) => '<img width="800" height="1000" src="/$i.jpg">');
    final input = '<p>Intro<br>${images.join('<br>')}</p><p>After</p>';
    final body = html.parseFragment(splitPhotoRuns(input));
    expect(body.querySelectorAll('[data-reeder-photo]'), hasLength(48));
    expect(body.querySelectorAll('img').map((i) => i.attributes['src']),
        List.generate(48, (i) => '/$i.jpg'));
    expect(body.children.first.text, 'Intro');
    expect(body.children.last.text, 'After');
    final icons = input.replaceAll('800', '18');
    expect(splitPhotoRuns(icons), same(icons));
    final linked =
        '<p>${images.map((image) => '<a href="page">$image</a>').join('<br>')}</p>';
    expect(
        html
            .parseFragment(splitPhotoRuns(linked))
            .querySelectorAll('p[data-reeder-photo] a img'),
        hasLength(48));
  });
  test('cover is inserted only after a lead with no duplicate image', () {
    bool show(String raw) => showCoverAfter(
        html.parseFragment(raw).querySelector('p')!,
        'https://example.com/a.jpg',
        'https://example.com/post');
    expect(show('<p>Lead</p><p>Next</p>'), isTrue);
    expect(show('<p>Lead</p><img src="a.jpg">'), isFalse);
    expect(show('<ul><li>Item</li></ul><p>Text</p>'), isFalse);
    expect(show('<p><img src="other.jpg">Text</p>'), isFalse);
  });
}
