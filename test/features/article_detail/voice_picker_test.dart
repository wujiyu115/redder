import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/speech_cache.dart';
import 'package:reeder/features/article_detail/edge_speech.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:reeder/features/article_detail/speech_voice.dart';
import 'package:reeder/features/article_detail/widgets/voice_picker.dart';
import 'package:reeder/l10n/app_localizations.dart';

class FakeEdge extends EdgeSpeech {
  final requests = <String>[];
  final played = <int>[];
  final speeds = <double>[];
  bool fail = false;
  Completer<Uint8List>? pending;
  Completer<bool>? playing;
  @override
  Future<Uint8List> synthesize(String text, SpeechVoice voice) async {
    requests.add('${voice.displayName} $text');
    if (pending != null) return pending!.future;
    if (fail) throw TimeoutException('network');
    return Uint8List.fromList([requests.length]);
  }

  @override
  Future<bool> play(Uint8List bytes, double speed) async {
    played.add(bytes.single);
    speeds.add(speed);
    return playing?.future ?? Future.value(true);
  }

  @override
  Future<void> stop({bool keepPosition = false}) async {
    if (played.isNotEmpty && playing?.isCompleted == false) {
      playing!.complete(false);
    }
    await super.stop(keepPosition: keepPosition);
  }
}

void main() {
  const channel = MethodChannel('flutter_tts');
  const yunxi = SpeechVoice('zh-CN-YunxiNeural', 'zh-CN', 'male');
  const local = [
    {
      'name': 'Tingting',
      'locale': 'zh-CN',
      'identifier': 'cn',
      'gender': 'Female'
    },
    {'name': 'Li', 'locale': 'zh-CN', 'identifier': 'li', 'gender': 'Male'},
    {'name': 'English', 'locale': 'en-US', 'identifier': 'us'},
  ];
  late FakeEdge edge;
  late Narration player;
  final spoken = <String>[];
  final voices = <String>[];
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  void prepare() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => null);
    spoken.clear();
    voices.clear();
    edge = FakeEdge();
    player = Narration(edge: edge);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') return local;
      if (call.method == 'setVoice') {
        voices.add(call.arguments['identifier'] as String);
      }
      if (call.method == 'speak') spoken.add(call.arguments as String);
      return 1;
    });
    addTearDown(player.dispose);
  }

  testWidgets(
      'speech is offline by default and the online choice is isolated by account',
      (tester) async {
    prepare();
    final prefs = VoicePreferences(7)
      ..online = true
      ..speed = 1.25
      ..select(yunxi);
    await prefs.save();
    expect(await player.read(1, '中文。Hello.', () async {}), isTrue);
    expect(edge.requests, isEmpty);
    expect(voices, ['cn', 'us']);
    expect(
        await player.read(
            1,
            '<p>中文。Hello.</p><p hidden>Hidden</p><script>secret</script>'
            '<span style="display: none !important">Private</span>',
            () async {},
            scope: 7),
        isTrue);
    expect(edge.requests, ['云希 中文。', 'Jenny Hello.']);
    expect(edge.played, [1, 2]);
    expect(edge.speeds, [1.25, 1.25]);
    expect(spoken, ['中文。', 'Hello.']);
    prefs.online = false;
    await prefs.save();
    await player.read(1, '另一段。', () async {}, scope: 7);
    expect(edge.requests, hasLength(2));
    expect(spoken.last, '另一段。');
  });

  testWidgets(
      'stopping during synthesis ignores late audio and never pauses the podcast',
      (tester) async {
    prepare();
    await (VoicePreferences(0)..online = true).save();
    edge.pending = Completer<Uint8List>();
    final reading =
        player.read(3, '还在加载。', () async => fail('unexpected pause'));
    await tester.pump();
    expect(edge.requests, hasLength(1));
    await player.stop();
    expect(await reading, isTrue);
    edge.pending!.complete(Uint8List.fromList([1]));
    await tester.pump();
    expect(edge.played, isEmpty);
    expect(spoken, isEmpty);
  });

  testWidgets(
      'an unavailable selected system voice uses authorized Edge, then a working system voice',
      (tester) async {
    prepare();
    final prefs = VoicePreferences(7)
      ..online = true
      ..select(SpeechVoice.fromSystem(local).first);
    await prefs.save();
    var catalogues = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'getVoices') {
        catalogues++;
        return local;
      }
      if (call.method == 'setVoice') {
        voices.add(call.arguments['name'] as String);
        return voices.last == 'Tingting' ? 0 : 1;
      }
      if (call.method == 'speak') spoken.add(call.arguments as String);
      return 1;
    });
    edge.fail = true;
    expect(await player.read(1, '开头。', () async {}, scope: 7), isTrue);
    expect(edge.requests, ['晓晓 开头。']);
    expect(voices, ['Tingting', 'Li']);
    expect(spoken, ['开头。']);
    expect(catalogues, 1);
    edge.fail = false;
    await (prefs..select(yunxi)).save();
    expect(await player.read(1, '开头。', () async {}, scope: 7), isTrue);
    expect(catalogues, 1,
        reason:
            'the first Edge sentence does not wait for the system voice list');
    expect(edge.requests.last, '云希 开头。');
  });

  testWidgets('slow Edge switches within four seconds and ignores late bytes',
      (tester) async {
    prepare();
    await (VoicePreferences(0)..online = true).save();
    edge.pending = Completer<Uint8List>();
    final reading = player.read(5, '现在。下一句。', () async {});
    await tester.pump();
    expect(edge.requests, ['晓晓 现在。']);
    await tester.pump(const Duration(seconds: 4));
    expect(await reading, isTrue);
    edge.pending!.complete(Uint8List.fromList([1]));
    await tester.pump();
    expect(edge.played, isEmpty);
    expect(spoken, ['现在。', '下一句。']);
  });

  testWidgets('adaptive prefetch keeps two requests in flight at most',
      (tester) async {
    prepare();
    expect(
        [100, 500, 1200, 1800, 4000]
            .map((ms) => EdgeSpeech.windowFor(Duration(milliseconds: ms))),
        [2, 3, 4, 5, 5]);
    edge.pending = Completer<Uint8List>();
    for (var i = 1; i <= 5; i++) {
      unawaited(edge.preload(i, '$i', yunxi));
    }
    await tester.pump();
    expect(edge.requests, ['云希 1', '云希 2']);
    await edge.stop();
    edge.pending!.complete(Uint8List.fromList([1]));
    await tester.pump();
    expect(edge.requests, hasLength(2));
  });

  testWidgets(
      'cache replays played audio only, isolates scope, voice and text and clears on reset',
      (tester) async {
    prepare();
    final root = await tester
        .runAsync(() => Directory.systemTemp.createTemp('redder-speech-test-'));
    addTearDown(() => root!.delete(recursive: true));
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => root!.path);
    await tester.runAsync(() async {
      Future<int> play(
          int scope, int article, SpeechVoice voice, String text) async {
        edge.openArticle(scope, article);
        final bytes = (await edge.prepare(0, text, voice))!;
        await edge.playedSentence(0, bytes, true);
        await edge.stop();
        edge.closeArticle();
        return bytes.single;
      }

      expect(await play(7, 1, yunxi, '第一句'), 1);
      expect(await play(7, 1, yunxi, '第一句'), 1);
      expect(await play(7, 1, yunxi, '有改动'), 2);
      expect(await play(7, 1, SpeechVoice.xiaoxiao, '第一句'), 3);
      expect(await play(7, 2, yunxi, '第一句'), 4);
      expect(await play(8, 1, yunxi, '第一句'), 5);
      expect(await SpeechCache.size(7), 4);
      expect(await SpeechCache.size(8), 1);
      final old = SpeechCache(7, 1);
      final stale = (await old.file(yunxi.id, '过期'))!;
      await SpeechCache.clear(7);
      await old.write(stale, Uint8List(1));
      expect(await SpeechCache.size(7), 0);
      expect(await SpeechCache.size(8), 1);
      final fresh = SpeechCache(7, 1);
      await fresh.write((await fresh.file(yunxi.id, '淘汰'))!, Uint8List(2));
      await fresh.trim(limit: 1);
      expect(await SpeechCache.size(7), 0);
      await SpeechCache.clearAll();
      expect(await SpeechCache.size(8), 0);
    });
  });

  testWidgets('preloads two sentences and discards old audio on voice change',
      (tester) async {
    prepare();
    final prefs = VoicePreferences(0)..online = true;
    await prefs.save();
    edge.playing = Completer<bool>();
    final reading = player.read(2, '第一句。第二句。第三句。第四句。', () async {});
    await tester.pump();
    expect(edge.requests, ['晓晓 第一句。', '晓晓 第二句。', '晓晓 第三句。']);
    expect(edge.played, [1]);
    player.togglePause();
    await tester.pump();
    player.changeVoice(prefs..select(yunxi));
    edge.playing = null;
    player.togglePause();
    expect(await reading, isTrue);
    expect(edge.played, [1, 4, 5, 6, 7]);
    expect(edge.requests.last, '云希 第四句。');
  });

  testWidgets(
      'if synthesis fails, retry the same sentence locally and stay offline for this article',
      (tester) async {
    prepare();
    final prefs = VoicePreferences(0)..online = true;
    await prefs.save();
    edge.fail = true;
    var pauses = 0, fallbacks = 0;
    expect(
        await player.read(1, '今天。Tomorrow.', () async {
          pauses++;
        }, onFallback: () => fallbacks++),
        isTrue);
    expect(pauses, 1);
    expect(fallbacks, 1);
    expect(edge.requests, ['晓晓 今天。']);
    expect(spoken, ['今天。', 'Tomorrow.']);
    expect((await VoicePreferences.load(0)).online, isTrue);
  });

  testWidgets(
      'picker requires consent, previews, filters and remembers individual voices',
      (tester) async {
    prepare();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var requests = 0;
    await tester.pumpWidget(ProviderScope(
        overrides: [
          onlineVoicesProvider.overrideWith((ref) async {
            requests++;
            return [SpeechVoice.xiaoxiao, yunxi, SpeechVoice.jenny];
          }),
        ],
        child: ReederTheme(
            data: lightTheme,
            child: CupertinoApp(
              locale: const Locale('zh'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: Consumer(
                  builder: (context, ref, _) => CupertinoButton(
                      onPressed: () => showVoices(context, ref),
                      child: const Text('open'))),
            ))));
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('open'));
    expect(find.text('Tingting'), findsOneWidget);
    await tap(find.bySemanticsLabel('试听 Tingting'));
    expect(spoken.single, contains('朗读功能'));
    await tap(find.byType(CupertinoSwitch));
    await tap(find.text('仅使用系统语音'));
    expect(requests, 0);
    await tap(find.byType(CupertinoSwitch));
    await tap(find.text('启用在线语音'));
    expect(requests, 1);
    await tap(find.text('男声'));
    expect(find.text('晓晓'), findsNothing);
    await tap(find.bySemanticsLabel('收藏 云希'));
    await tap(find.text('收藏'));
    expect(find.text('Li'), findsNothing);
    await tester.enterText(find.byType(EditableText), 'yunxi');
    await tester.pumpAndSettle();
    await tap(find.text('云希'));
    final saved = await VoicePreferences.load(0);
    expect(saved.online, isTrue);
    expect(saved.favorites, contains(yunxi.id));
    expect(saved.resolve(true, [])?.id, yunxi.id);
    expect(saved.resolve(false, [])?.id, SpeechVoice.jenny.id);
    await tap(find.text('open'));
    await tap(find.byType(CupertinoSwitch));
    expect(find.text('云希'), findsNothing);
    await tap(find.text('Li'));
    final offline = await VoicePreferences.load(0);
    expect(offline.online, isFalse);
    expect(offline.resolve(true, SpeechVoice.fromSystem(local))?.name, 'Li');
  });
}
