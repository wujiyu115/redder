import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/features/article_detail/narration_queue.dart';
import 'package:reeder/features/article_detail/narration_queue_page.dart';
import 'package:reeder/features/article_detail/speech_voice.dart';
import 'package:reeder/features/source_list/source_list_page.dart';

void main() {
  testWidgets('queue follows order, skips a playing article and returns at end',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed',
        feedUrl: 'https://example.com/feed',
        createdAt: now,
        updatedAt: now));
    for (final title in ['First', 'Second', 'Last']) {
      final id = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feed,
          title: title,
          url: 'https://example.com/$title',
          content: Value('<p>$title</p>'),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now));
      await NarrationQueue.add(null, id);
    }
    await (VoicePreferences(0)..speed = 1.25).save();
    expect(await NarrationQueue.list(null), hasLength(3));
    final spoken = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      if (call.method == 'getVoices') {
        return [
          {'name': 'English', 'locale': 'en-US', 'identifier': 'en'}
        ];
      }
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        if (spoken.length == 2) return Completer<int>().future;
      }
      return 1;
    });
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await tester.pumpAndSettle();
    tester.element(find.byType(SourceListPage)).push('/narration-queue');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.play_fill).first);
    await tester.pumpAndSettle();
    expect(spoken, ['First', 'Second']);
    await tester.tap(find.byIcon(CupertinoIcons.forward_fill));
    await tester.pumpAndSettle();
    expect(spoken, ['First', 'Second', 'Last']);
    expect(find.byType(NarrationQueuePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await NarrationQueue.clear(null);
    expect((await VoicePreferences.load(0)).speed, 1.25);
  });
}
