import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:reeder/features/image_viewer/image_ocr_page.dart';
import 'package:reeder/features/image_viewer/image_viewer_page.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

class _Cache extends Fake implements ReederImageCacheManager {}

const _channel = MethodChannel('reeder/image_ocr');
const _url = 'https://example.invalid/page.png';

Future<void> _open(WidgetTester tester,
    {FeedItem? article, bool cached = false}) async {
  // Only the blue central rectangle may reach the native recognizer.
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xffff0000), BlendMode.src)
    ..drawRect(const Rect.fromLTWH(50, 25, 100, 50),
        Paint()..color = const Color(0xff0000ff));
  final picture = recorder.endRecording();
  final frame = picture.toImageSync(200, 100);
  picture.dispose();
  imageCache.putIfAbsent(
      cached
          ? const CachedNetworkImageProvider(_url)
          : const NetworkImage(_url),
      () => OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: frame))));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      cacheImagesProvider.overrideWithValue(cached),
      reederImageCacheManagerProvider.overrideWithValue(_Cache())
    ],
    child: CupertinoApp(
        home: ImageViewerPage(imageUrls: const [_url], article: article)),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(CupertinoIcons.doc_text_viewfinder));
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester) async {
  final image = find.descendant(
      of: find.byType(ImageOcrPage), matching: find.byType(RawImage));
  final area = tester.getRect(image);
  await tester.dragFrom(area.bottomRight - area.size.center(Offset.zero) / 2,
      -area.size.center(Offset.zero));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Completer<void> recognized;
  late Completer<void> speech;
  String? response;
  bool offlineVoice = true;

  setUp(() {
    calls.clear();
    speech = Completer<void>();
    response = 'ocr result';
    offlineVoice = true;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'recognize':
          recognized.complete();
          if (response == null) throw PlatformException(code: 'ocr_failed');
          return response;
        case 'speak':
          if (!offlineVoice) {
            throw PlatformException(code: 'offline_voice_unavailable');
          }
          await speech.future;
          break;
        case 'stop':
          speech.complete();
          break;
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    imageCache.clear();
  });

  Future<void> recognize(WidgetTester tester) async {
    await tester.runAsync(() async {
      recognized = Completer<void>();
      await tester.tap(find.text('Recognize selection'));
      await recognized.future.timeout(const Duration(seconds: 4));
    });
    await tester.pumpAndSettle();
  }

  testWidgets(
      'retry waits for a pending viewer image without fetching it again',
      (tester) async {
    const provider = NetworkImage('https://example.invalid/pending.png');
    await tester.pumpWidget(const ProviderScope(
        child: CupertinoApp(home: ImageOcrPage(image: provider))));
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    final pending = Completer<ImageInfo>();
    imageCache.putIfAbsent(
        provider, () => OneFrameImageStreamCompleter(pending.future));
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xff0000ff), BlendMode.src);
    final picture = recorder.endRecording();
    pending.complete(ImageInfo(image: picture.toImageSync(30, 30)));
    picture.dispose();
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('user confirms a reverse drag and only selected pixels reach OCR',
      (tester) async {
    await _open(tester);
    await tester.tap(find.text('Recognize selection'));
    await _select(tester);
    expect(calls, isEmpty);
    await recognize(tester);
    expect(calls.single.method, 'recognize');
    await tester.runAsync(() async {
      final codec =
          await ui.instantiateImageCodec(calls.single.arguments as Uint8List);
      final image = (await codec.getNextFrame()).image;
      expect(image.width, 100);
      expect(image.height, 50);
      final pixels = (await image.toByteData())!;
      expect(
          List.generate(
              image.width * image.height, (i) => pixels.getUint32(4 * i)),
          everyElement(0x0000ffff));
      image.dispose();
      codec.dispose();
    });
    expect(find.text('Save excerpt'), findsNothing);
    expect(find.text('ocr result'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField), '  修正后的文字  ');
    await tester.pump();
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(calls.last.method, 'copy');
    expect(calls.last.arguments, '修正后的文字');
    await tester.tap(find.text('Read offline'));
    await tester.pump();
    expect(calls.last.method, 'speak');
    expect(calls.last.arguments, {'text': '修正后的文字', 'language': 'zh-CN'});
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'stop');
  });

  testWidgets(
      'empty recognition and platform failure allow retry without exporting anything',
      (tester) async {
    response = '  ';
    await _open(tester);
    await _select(tester);
    await recognize(tester);
    expect(find.textContaining('No text found'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    response = null;
    await recognize(tester);
    expect(find.textContaining('recognition failed'), findsOneWidget);
    expect(calls.map((call) => call.method), ['recognize', 'recognize']);
  });

  testWidgets(
      'cached frame works offline and a missing voice leaves the editor available',
      (tester) async {
    offlineVoice = false;
    await _open(tester, cached: true);
    await _select(tester);
    await recognize(tester);
    await tester.tap(find.text('Read offline'));
    await tester.pump();
    expect(calls.last.arguments, {'text': 'ocr result', 'language': 'en-US'});
    await tester.pumpAndSettle();
    expect(find.text('Offline voice unavailable'), findsOneWidget);
    expect(find.text('ocr result'), findsOneWidget);
    await tester.tap(find.text('Reselect'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsNothing);
    await tester.tap(find.text('Recognize selection'));
    await tester.pump();
    expect(calls.map((call) => call.method), ['recognize', 'speak']);
  });

  testWidgets('edited text saves once as a local excerpt of the source article',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Article',
        url: 'https://test/article',
        createdAt: now,
        publishedAt: now,
        fetchedAt: now));
    final item = await db.select(db.feedItems).getSingle();
    await _open(tester, article: item);
    await _select(tester);
    await recognize(tester);
    await tester.enterText(find.byType(CupertinoTextField), '  ');
    await tester.pump();
    await tester.tap(find.text('Save excerpt'));
    await tester.pump();
    expect(await db.customSelect('SELECT * FROM excerpts').get(), isEmpty);
    await tester.enterText(find.byType(CupertinoTextField), 'Corrected');
    await tester.pump();
    await tester.tap(find.text('Save excerpt'));
    await tester.pumpAndSettle();
    expect(find.text('Excerpt saved'), findsOneWidget);
    await tester.tap(find.text('Save excerpt'));
    await tester.pump();
    final row = await db.customSelect('SELECT * FROM excerpts').getSingle();
    expect(row.read<int>('article_id'), item.id);
    expect(row.read<String>('quote'), 'Corrected');
    expect(row.read<String>('url'), item.url);
    expect(calls.single.method, 'recognize');
  });
}
