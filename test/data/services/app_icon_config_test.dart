import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/app_icon_service.dart';
import 'package:xml/xml.dart';

void main() {
  final ids = AppIcon.values.map((icon) => icon.id).toList();
  final alternateIds = ids.where((id) => id != 'default').toList();

  test('Android aliases and icon resources cover every option', () {
    final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync());
    final app = manifest.findAllElements('application').single;
    final activity = app.findElements('activity').single;
    // flutter_tools' AndroidApk.fromAndroidProject only looks for a
    // MAIN/LAUNCHER filter on `<activity>` elements, never on aliases.
    final toolingLaunchFilters = activity
        .findElements('intent-filter')
        .where(_isLauncherFilter)
        .toList();
    expect(toolingLaunchFilters, isNotEmpty,
        reason: 'Flutter tooling needs a launch filter on MainActivity');
    // A data scheme keeps these filters from matching launcher intents, so
    // MainActivity never adds a second icon next to the enabled alias.
    for (final filter in toolingLaunchFilters) {
      expect(filter.findElements('data'), isNotEmpty,
          reason: 'MainActivity launch filter must be restricted from launchers');
    }

    final shortcutMetadata = app.findAllElements('meta-data').where(
        (data) => data.getAttribute('android:name') == 'android.app.shortcuts');
    expect(shortcutMetadata, hasLength(ids.length));
    expect(
      activity.findElements('meta-data').where((data) =>
          data.getAttribute('android:name') == 'android.app.shortcuts'),
      isEmpty,
    );

    final aliases = app.findElements('activity-alias').toList();
    expect(aliases, hasLength(ids.length));
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      final alias = aliases[i];
      final suffix = id == 'default' ? '' : '_$id';
      expect(alias.getAttribute('android:name'),
          '.MainActivity${suffix.isEmpty ? 'Default' : _cap(id)}');
      expect(alias.getAttribute('android:targetActivity'), '.MainActivity');
      expect(alias.getAttribute('android:icon'), '@mipmap/ic_launcher$suffix');
      expect(alias.getAttribute('android:enabled'),
          id == 'default' ? 'true' : 'false');
      expect(
        alias.findElements('meta-data').any((data) =>
            data.getAttribute('android:name') == 'android.app.shortcuts' &&
            data.getAttribute('android:resource') == '@xml/shortcuts'),
        isTrue,
      );
      expect(
        alias.findElements('intent-filter').any((filter) => filter
            .findElements('action')
            .any((action) =>
                action.getAttribute('android:name') ==
                'android.intent.action.MAIN')),
        isTrue,
      );
    }

    final launcherVisible = [
      ...app.findElements('activity').where(_isLauncherVisible),
      ...aliases.where(_isLauncherVisible),
    ];
    expect(launcherVisible, hasLength(ids.length));
    expect(
      launcherVisible.where((component) =>
          component.getAttribute('android:enabled') != 'false'),
      hasLength(1),
      reason: 'Only the active alias may show a launcher icon',
    );

    final colors =
        File('android/app/src/main/res/values/colors.xml').readAsStringSync();
    for (final id in alternateIds) {
      expect(colors, contains('ic_launcher_${id}_background'));
      for (final density in [
        'mdpi',
        'hdpi',
        'xhdpi',
        'xxhdpi',
        'xxxhdpi',
      ]) {
        expect(
          File('android/app/src/main/res/mipmap-$density/ic_launcher_$id.png')
              .existsSync(),
          isTrue,
          reason: '$density $id icon',
        );
      }
      expect(
        File('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_$id.xml')
            .existsSync(),
        isTrue,
      );
    }

    final shortcuts =
        File('android/app/src/main/res/xml/shortcuts.xml').readAsStringSync();
    expect(shortcuts, contains('targetPackage="com.reeder.reeder"'));
  });

  test('iOS alternate icon sets and Info.plist entries cover every option', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    const assets = 'ios/Runner/Assets.xcassets';
    for (final id in alternateIds) {
      final name = 'AppIcon${_cap(id)}';
      expect(plist, contains('<key>$name</key>'));
      final dir = '$assets/$name.appiconset';
      final contents =
          jsonDecode(File('$dir/Contents.json').readAsStringSync());
      final filenames = (contents['images'] as List)
          .map((image) => image['filename'] as String)
          .toSet();
      expect(filenames, isNotEmpty);
      for (final filename in filenames) {
        expect(File('$dir/$filename').existsSync(), isTrue,
            reason: '$name/$filename');
      }
    }
    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
        'ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES;'
            .allMatches(project)
            .length,
        3);
  });

  test('native channels match the Dart channel and icon ids', () {
    const channelName = 'reeder/app_icon';
    final kotlin =
        File('android/app/src/main/kotlin/com/reeder/reeder/MainActivity.kt')
            .readAsStringSync();
    final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(kotlin, contains('"$channelName"'));
    expect(kotlin, contains('setActivity('));
    expect(swift, contains('"$channelName"'));
    for (final id in alternateIds) {
      expect(kotlin, contains('"$id"'));
      expect(swift, contains('"$id"'));
    }
  });
}

String _cap(String id) => '${id[0].toUpperCase()}${id.substring(1)}';

bool _isLauncherFilter(XmlElement filter) =>
    filter.findElements('action').any((action) =>
        action.getAttribute('android:name') == 'android.intent.action.MAIN') &&
    filter.findElements('category').any((category) =>
        category.getAttribute('android:name') ==
        'android.intent.category.LAUNCHER');

bool _isLauncherVisible(XmlElement component) =>
    component.findElements('intent-filter').any((filter) =>
        _isLauncherFilter(filter) && filter.findElements('data').isEmpty);
