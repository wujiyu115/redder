import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import 'custom_font.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/dark_theme.dart';
import '../../core/theme/light_theme.dart';
import '../../core/theme/oled_theme.dart';
import '../../data/models/app_settings_helpers.dart';
import '../../shared/providers/settings_provider.dart';

enum ReadingPreset { news, comfort, book }

enum ReadingProgressMode { hidden, bar, time }

enum ReadingPaper { automatic, white, warm, green, gray, night, oled }

enum LayoutOption {
  size(0, 6, 3, 4, 4),
  height(0, 4, 2, 3, 4),
  gap(0, 32, 10, 14, 6),
  margin(8, 48, 16, 20, 24),
  width(280, 1600, 680, 680, 680),
  bold(0, 1, 0, 0, 0),
  spacing(0, 8, 0, 0, 0),
  indent(0, 1, 0, 0, 1),
  justify(0, 1, 0, 0, 1),
  serif(0, 1, 0, 0, 1),
  cover(0, 1, 0, 1, 0);

  const LayoutOption(this.min, this.max, this.news, this.comfort, this.book);
  final int min, max, news, comfort, book;
  int initial(ReadingPreset preset) => switch (preset) {
        ReadingPreset.news => news,
        ReadingPreset.comfort => comfort,
        ReadingPreset.book => book,
      };
}

final readingLayoutProvider = Provider(
    (ref) => ReadingLayout.load(ref.watch(settingsProvider).valueOrNull));

final _lightPaper = lightTheme.copyWith(
    secondaryTextColor: const Color(0xff555960),
    accentColor: const Color(0xff005ab5));
final _papers = <ReadingPaper, ReederThemeData>{
  ReadingPaper.white: _lightPaper,
  ReadingPaper.warm:
      _lightPaper.copyWith(backgroundColor: const Color(0xfff6efde)),
  ReadingPaper.green:
      _lightPaper.copyWith(backgroundColor: const Color(0xffe5f0e6)),
  ReadingPaper.gray:
      _lightPaper.copyWith(backgroundColor: const Color(0xffeaeaea)),
  ReadingPaper.night: darkTheme,
  ReadingPaper.oled: oledTheme,
};

class ReadingLayout {
  const ReadingLayout(
      {this.preset = ReadingPreset.comfort,
      this.paper = ReadingPaper.automatic,
      this.progress = ReadingProgressMode.bar,
      Map<ReadingPreset, Map<LayoutOption, int>> profiles = const {},
      this.customFontPath})
      : _profiles = profiles;
  final ReadingPreset preset;
  final ReadingPaper paper;
  final ReadingProgressMode progress;
  final String? customFontPath;
  final Map<ReadingPreset, Map<LayoutOption, int>> _profiles;

  factory ReadingLayout.load(AppSettingsTableData? row) {
    if (row == null) return const ReadingLayout();
    Map data = const {};
    try {
      final decoded = jsonDecode(row.readingLayout ?? '{}');
      if (decoded is Map) data = decoded;
    } on FormatException {/* Keep the original scalar settings. */}
    T read<T extends Enum>(List<T> values, String key, T fallback) =>
        values.asNameMap()[data[key]] ?? fallback;
    final active = read(ReadingPreset.values, 'preset',
        row.readingLayout == null ? ReadingPreset.news : ReadingPreset.comfort);
    final profiles = <ReadingPreset, Map<LayoutOption, int>>{};
    for (final preset in ReadingPreset.values) {
      final raw = data[preset.name];
      if (raw is Map) {
        profiles[preset] = {
          for (final key in LayoutOption.values)
            if (raw[key.name] case final int v) key: v
        };
      }
    }
    // Settings → Reading also edits these fields directly.
    profiles[active] = {
      ...?profiles[active],
      LayoutOption.size: row.fontSizeLevel,
      LayoutOption.height: row.lineHeightLevel,
      LayoutOption.width: row.maxContentWidth.round()
    };
    return ReadingLayout(
        preset: active,
        profiles: profiles,
        paper: read(ReadingPaper.values, 'paper', ReadingPaper.automatic),
        progress: read(
            ReadingProgressMode.values, 'progress', ReadingProgressMode.bar),
        customFontPath: data['customFontPath'] as String?);
  }

  int operator [](LayoutOption key) =>
      (_profiles[preset]?[key] ?? key.initial(preset)).clamp(key.min, key.max);
  bool enabled(LayoutOption key) => this[key] == 1;
  double get fontSize => AppSettingsHelpers.sizes[this[LayoutOption.size]];
  double get lineHeight =>
      AppSettingsHelpers.heights[this[LayoutOption.height]];
  double get titleSize => switch (preset) {
        ReadingPreset.news => 22,
        ReadingPreset.comfort => 24,
        ReadingPreset.book => 25
      };
  double get width => this[LayoutOption.width].toDouble();
  double get margin => this[LayoutOption.margin].toDouble();
  TextStyle get textStyle => TextStyle(
      fontSize: fontSize,
      height: lineHeight,
      fontFamily: CustomFontRegistry.loaded
          ? CustomFontRegistry.family
          : enabled(LayoutOption.serif)
              ? switch (defaultTargetPlatform) {
                  TargetPlatform.iOS || TargetPlatform.macOS => 'Songti SC',
                  TargetPlatform.windows => 'SimSun',
                  _ => 'serif',
                }
              : null,
      fontFamilyFallback: enabled(LayoutOption.serif)
          ? const ['Noto Serif CJK SC', 'serif']
          : null,
      fontWeight:
          enabled(LayoutOption.bold) ? FontWeight.w600 : FontWeight.w400,
      letterSpacing: this[LayoutOption.spacing] / 4);

  ReederThemeData theme(ReederThemeData app) {
    if (paper != ReadingPaper.automatic) return _papers[paper]!;
    if (app.mode == ReederThemeMode.darkLight) app = lightTheme;
    if (app.isDark) return app;
    return _papers[
        preset == ReadingPreset.book ? ReadingPaper.warm : ReadingPaper.white]!;
  }

  ReadingLayout withCustomFont(String? path) => ReadingLayout(
        preset: preset,
        paper: paper,
        progress: progress,
        customFontPath: path,
        profiles: _profiles,
      );
  ReadingLayout change(
          {ReadingPreset? preset,
          ReadingPaper? paper,
          ReadingProgressMode? progress,
          LayoutOption? option,
          int? value,
          bool reset = false}) =>
      ReadingLayout(
          preset: preset ?? this.preset,
          paper: paper ?? this.paper,
          progress: progress ?? this.progress,
          customFontPath: customFontPath,
          profiles: {
            ..._profiles,
            if (reset) this.preset: {},
            if (option != null)
              this.preset: {...?_profiles[this.preset], option: value!}
          });

  AppSettingsTableCompanion save() => AppSettingsTableCompanion(
      id: const Value(0),
      fontSizeLevel: Value(this[LayoutOption.size]),
      lineHeightLevel: Value(this[LayoutOption.height]),
      maxContentWidth: Value(width),
      readingLayout: Value(jsonEncode({
        'preset': preset.name,
        'paper': paper.name,
        'progress': progress.name,
        if (customFontPath != null) 'customFontPath': customFontPath,
        for (final entry in _profiles.entries)
          entry.key.name: {
            for (final v in entry.value.entries) v.key.name: v.value
          },
      })));
}
