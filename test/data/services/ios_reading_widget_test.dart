import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/incoming_share.dart';
import 'package:xml/xml.dart';

void main() {
  String read(String path) => File('ios/$path').readAsStringSync();
  String plistValue(String path, String key) {
    final node = XmlDocument.parse(read(path))
        .findAllElements('key')
        .singleWhere((e) => e.innerText == key);
    return node.nextElementSibling!.innerText;
  }

  final project = read('Runner.xcodeproj/project.pbxproj');
  final delegate = read('Runner/AppDelegate.swift');
  final data = read('ReadingWidget/ReadingWidgetData.swift');
  final widget = read('ReadingWidget/ReadingWidget.swift');

  test('Runner embeds both extensions and compiles the shared widget data', () {
    expect(plistValue('ReadingWidget/Info.plist', 'NSExtensionPointIdentifier'),
        'com.apple.widgetkit-extension');
    for (final name in ['ReadingWidget', 'ShareExtension']) {
      expect(project, contains('$name.appex in Embed App Extensions */,'));
      expect('INFOPLIST_FILE = $name/Info.plist;'.allMatches(project),
          hasLength(3));
      expect(
          'CODE_SIGN_ENTITLEMENTS = $name/$name.entitlements;'
              .allMatches(project),
          hasLength(3));
    }
    expect('ReadingWidgetData.swift in Sources */,'.allMatches(project),
        hasLength(2));
    expect(project, contains('ReadingWidget.swift in Sources */,'));
  });

  test('all three widget links use the Flutter cold and warm shortcut channel',
      () {
    final schemes = plistValue('Runner/Info.plist', 'CFBundleURLSchemes');
    expect(
        schemes.trim().split(RegExp(r'\s+')), containsAll(['reeder', 'reed']));
    expect(data, contains(r'reeder://widget/\(rawValue)'));
    for (final kind in [
      IncomingShareService.openUnread,
      IncomingShareService.openContinueReading,
      IncomingShareService.openLater
    ]) {
      expect(widget, contains('Link(destination: ReadingAction.$kind.url)'));
    }
    expect(delegate, contains('connectionOptions.urlContexts'));
    expect(delegate, contains('openURLContexts contexts:'));
    expect(delegate, contains(r'$0.url == url'));
    expect(delegate, contains('"${IncomingShareService.channel.name}"'));
    expect(delegate, contains('if incomingShareReady, let channel'));
    expect(delegate, contains('result(self.takePendingAction())'));
    expect(delegate, contains('reeder://incoming-share'));
    expect(delegate, contains('pendingIncomingShare'));
  });

  test('widget reads the App Group count and distinguishes missing from zero',
      () {
    const key = 'com.apple.security.application-groups';
    final group = plistValue('Runner/Runner.entitlements', key).trim();
    for (final name in ['ReadingWidget', 'ShareExtension']) {
      expect(plistValue('$name/$name.entitlements', key).trim(), group);
    }
    expect(data, contains('UserDefaults(suiteName: "$group")'));
    expect(data, contains('object(forKey: countKey) as? Int'));
    expect(delegate,
        contains('set(unreadCount, forKey: ReadingWidgetData.countKey)'));
    expect(
        delegate, contains('reloadTimelines(ofKind: ReadingWidgetData.kind)'));
    expect(
        widget, contains('StaticConfiguration(kind: ReadingWidgetData.kind'));
    expect(widget, contains('unreadCount: ReadingWidgetData.unreadCount'));
    expect(widget, contains(r'entry.unreadCount.map { String($0) } ?? "—"'));
  });
}
