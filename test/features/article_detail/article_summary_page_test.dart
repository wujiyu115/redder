import 'dart:io' show Directory;

import 'package:dio/dio.dart' show InterceptorsWrapper, Response;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/features/article_detail/widgets/article_action_bar.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  const quote = 'The observatory opened for visitors today.';
  const extra = 'The museum publishes a free guide for every visitor.';

  Future<void> openArticle(WidgetTester tester, String source) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime.now();
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    final id = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: quote,
          content: Value(source),
          url: 'https://example.com/story',
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
        ));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.read(appRouterProvider).push('/timeline/feed_1/article/$id');
    await tester.pumpAndSettle();
  }

  testWidgets(
      'reading tools use the current view and jump to the selected body hit locally',
      (tester) async {
    final source = '<h2>$quote</h2><p>$extra $quote</p>'
        '${'<p>More background information</p>' * 70}'
        '<p>The <b>observatory</b> opened for visitors today.</p>';
    await openArticle(tester, source);
    final db = AppDatabase.instance;
    final t =
        AppLocalizations.of(tester.element(find.byType(ArticleActionBar)))!;
    const reader = 'The new telescope can detect very faint stars.';
    var requests = 0;
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      requests++;
      handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data: '<article><p>$reader</p><p>$extra</p></article>'));
    });
    DioClient.instance.dio.interceptors.add(interceptor);
    addTearDown(() => DioClient.instance.dio.interceptors.remove(interceptor));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> openSummary() async {
      await tap(find.text(t.readingTools));
      await tap(find.text('Extractive summary'));
    }

    await openSummary();
    await tap(find.text(quote).last);
    expect(
        tester
            .widget<ArticleFindBar>(find.byType(ArticleFindBar))
            .matches
            .index,
        3);
    expect(
        tester
            .widget<ReadingProgress>(find.byType(ReadingProgress))
            .controller
            .offset,
        greaterThan(1000));
    expect(requests, 0);
    await tap(find.bySemanticsLabel(t.cancel));
    await tap(find.bySemanticsLabel(t.readerView));
    final readerRequests = requests;
    await openSummary();
    await tap(find.text(reader).last);
    expect(
        tester
            .widget<ArticleFindBar>(find.byType(ArticleFindBar))
            .matches
            .query,
        reader);
    expect(requests, readerRequests);
    expect((await db.select(db.feedItems).getSingle()).content, source);
  });

  testWidgets(
      'an early summary sentence stays visible after a long article rebuilds',
      (tester) async {
    final source = '<p>$extra</p>${'<p>${'background ' * 18}</p>' * 160}'
        '<p>The collection includes a detailed history of the museum.</p>';
    expect(source.length, greaterThan(20000));
    final messenger = tester.binding.defaultBinaryMessenger;
    final temp = Directory.systemTemp.createTempSync('reeder-summary-');
    addTearDown(() => temp.deleteSync(recursive: true));
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => temp.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (_) async => null);
    await openArticle(tester, source);
    final scroll =
        tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    final sentence = find
        .descendant(
            of: find.byType(ArticleContentView),
            matching: find.textContaining(extra, findRichText: true))
        .hitTestable();

    // Both summary work and the long HTML parse run in real isolates.
    Future<void> settleUntil(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(ready(), isTrue);
    }

    await settleUntil(() => scroll.position.maxScrollExtent > 5000);
    scroll.jumpTo(4500);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(4000));
    expect(sentence, findsNothing);
    final t =
        AppLocalizations.of(tester.element(find.byType(ArticleActionBar)))!;
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extractive summary'));
    await settleUntil(
        () => find.text(extra).hitTestable().evaluate().isNotEmpty);
    final offsets = <double>[];
    scroll.addListener(() => offsets.add(scroll.offset));
    await tester.tap(find.text(extra).hitTestable());
    await settleUntil(() =>
        find.byType(ArticleFindBar).evaluate().isNotEmpty &&
        scroll.position.maxScrollExtent > 5000);
    expect(sentence, findsOneWidget);
    expect(offsets.skipWhile((offset) => offset > 1000),
        everyElement(lessThan(4000)),
        reason:
            'The pre-search position must not interrupt the anchor scroll.');
  });
}
