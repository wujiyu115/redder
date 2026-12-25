import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:reeder/features/article_detail/narration_document.dart';

void main() {
  const channel = MethodChannel('flutter_tts');
  const voices = [
    {'name': 'English', 'locale': 'en-US', 'identifier': 'en'},
    {'name': 'Cantonese', 'locale': 'zh-HK'},
    {'name': 'Network', 'locale': 'zh-CN', 'network_required': '1'},
    {'name': 'Mandarin', 'locale': 'zh-CN', 'identifier': 'cn'},
  ];

  test('locates selected or visible text in sentence offsets', () {
    final document = NarrationDocument('<p>第一句。第二句，带<strong>重点</strong>。</p>');
    expect(document.indexOfText('第二句，带重点。'), 1);
    expect(document.indexOfText('第一句。第二句，带重点。'), 0);
    expect(document.indexOfText('句。第二句'), 0);
    expect(document.indexOfText('code only'), isNull);
    final repeated = NarrationDocument('<p>初次。相同。</p><p>后来。相同。</p>');
    expect(repeated.indexOfText('相同', paragraph: '后来。相同。'), 3);
    expect(repeated.indexOfText('相同', progress: 0.9), 3);
    expect(repeated.indexOfText('缺失的句子。相同。'), isNull);
    expect(document.indexOfText('  '), isNull);
  });
  test('markup matches sentence offsets across inline tags and long runs', () {
    final source =
        '<p>今天<strong>天气好</strong>。第二句！</p><p hidden>private</p><p>${'🌤' * 1300}</p>';
    final document = NarrationDocument(source);
    final lines = document.sentences;
    expect(lines.first.text, '今天天气好。');
    expect(lines[1].text, '第二句！');
    expect(lines[1].paragraph, lines.first.paragraph);
    expect(lines[2].paragraph, isNot(lines.first.paragraph));
    expect(lines.skip(2).map((s) => s.text).join(), '🌤' * 1300);
    expect(document.markup, contains('<strong>'));
    expect(document.markup, contains('id="reeder-speech-1"'));
  });

  test('skips code while preserving surrounding speech markup', () {
    final document = NarrationDocument(
        '<p>Read this</p><pre><code>secret()</code></pre><p>Then this</p>');
    expect(document.sentences.map((s) => s.text), ['Read this', 'Then this']);
    expect(document.markup, contains('<code>secret()</code>'));
  });
  test('skips standalone URLs and repeated copyright blocks', () {
    final source =
        '<p>Read this</p><p><a href="https://example.com">https://example.com</a></p>'
        '<p>Copyright 2026 Example. All rights reserved.</p>'
        '<p>Copyright 2026 Example. All rights reserved.</p>';
    final document = NarrationDocument(source);
    final text = document.sentences.map((s) => s.text).join(' ');
    expect(text, 'Read this');
    expect(document.markup, contains('https://example.com'));
  });
  test('skips long plain-text URLs and keeps anchors and markup', () {
    final longUrl = 'https://example.com/${'segment/' * 12}?ref=reeder';
    final document =
        NarrationDocument('<p>Read this.</p><p>$longUrl</p><p>Then this.</p>');
    expect(document.sentences.map((s) => s.text), ['Read this.', 'Then this.']);
    expect(document.markup, contains(longUrl));
    expect(document.markup, contains('id="reeder-speech-1"'));
    expect(document.indexOfText('Then this.'), 1);
  });
  test('skips copyright blocks whose lines are separated by br', () {
    final document = NarrationDocument('<p>Keep this.</p>'
        '<p>Copyright 2026 Example.<br>All rights reserved.</p>');
    expect(document.sentences.map((s) => s.text), ['Keep this.']);
  });
  test('keeps body text around copyright blocks nested in divs', () {
    final document = NarrationDocument('<div><p>Keep first.</p>'
        '<div><p>Copyright 2026 Example. All rights reserved.</p></div>'
        '<p>Keep last.</p></div>');
    expect(
        document.sentences.map((s) => s.text), ['Keep first.', 'Keep last.']);
    expect(document.markup, contains('Copyright 2026 Example.'));
    expect(document.markup, contains('id="reeder-speech-1"'));
    expect(document.indexOfText('Keep last.'), 1);
  });
  testWidgets('starts narration at the requested sentence', (tester) async {
    final spoken = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      switch (call.method) {
        case 'getVoices':
          return voices;
        case 'setLanguage':
        case 'setVoice':
          return 1;
        case 'speak':
          spoken.add('${call.arguments}');
      }
      return 1;
    });
    final player = Narration();
    addTearDown(player.dispose);
    var completed = 0;
    expect(
        await player.read(1, '<p>one</p><p>two</p><p>three</p>', () async {},
            startIndex: 2, onCompleted: () => completed++),
        isTrue);
    expect(spoken.single, contains('three'));
    expect(completed, 1);
  });
  testWidgets(
      'uses Mandarin after four English sections, switching back for English',
      (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      switch (call.method) {
        case 'getVoices':
          return voices;
        case 'setLanguage':
          calls.add('language ${call.arguments}');
        case 'setVoice':
          calls.add('voice ${call.arguments['identifier']}');
        case 'speak':
          calls.add('${call.arguments}');
      }
      return 1;
    });
    final player = Narration();
    addTearDown(player.dispose);
    expect(
        await player.read(
            1,
            '<p>One</p><p>Two</p><p>Three</p><p>Four</p><p>Flutter 中文。早上好！Hello.</p>',
            () async {}),
        isTrue);
    expect(calls, [
      'language en-US',
      'voice en',
      'One',
      'Two',
      'Three',
      'Four',
      'language zh-CN',
      'voice cn',
      'Flutter 中文。',
      '早上好！',
      'language en-US',
      'voice en',
      'Hello.'
    ]);
  });

  testWidgets(
      'without Mandarin, do not use English, Cantonese or network-only voices',
      (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'getVoices') return voices.take(3).toList();
      fail('Unexpected ${call.method}');
    });
    final player = Narration();
    addTearDown(player.dispose);
    expect(
        await player.read(1, '<p>中文正文。</p>',
            () async => fail('must keep the podcast playing')),
        isFalse);
    expect(player.missingMandarin, isTrue);
  });

  testWidgets(
      'backgrounding does not stop speech and a native error ends playback',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'getVoices') return [voices.last];
      if (call.method == 'speak') return Completer<int>().future;
      return 1;
    });
    final player = Narration();
    addTearDown(player.dispose);
    final reading = player.read(1, '<p>2026</p><p>普通话</p>', () async {});
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(calls, containsAllInOrder(['setLanguage', 'setVoice', 'speak']));
    expect(calls, isNot(contains('stop')));
    await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
            const MethodCall('speak.onError', 'voice unavailable')),
        null);
    expect(await reading, isFalse);
  });

  testWidgets(
      'pause resumes at reported word and stopping also resolves a cancelled iOS utterance',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final spoken = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') return voices;
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        return Completer<int>().future;
      }
      return 1;
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final player = container.read(narrationProvider.notifier);
    var completed = false;
    final read = player.read(1, '<p>今天是晴天。</p>', () async {},
        onCompleted: () => completed = true);
    await tester.pump();
    expect(spoken, ['今天是晴天。']);
    await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('speak.onProgress',
            {'text': '今天是晴天。', 'word': '晴天', 'start': '3', 'end': '5'})),
        null);
    player.togglePause();
    await tester.pump();
    expect(container.read(narrationProvider)?.paused, isTrue);
    expect(spoken, hasLength(1));
    player.togglePause();
    await tester.pump();
    expect(spoken.last, '晴天。');
    await player.stop();
    expect(await read, isTrue);
    expect(completed, isFalse);
    expect(container.read(narrationProvider), isNull);
  });
}
