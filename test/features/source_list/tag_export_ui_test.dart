import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/json_feed_publication_service.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/tag_export_actions.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';
import 'package:reeder/shared/widgets/reeder_text_field.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString('', 201, headers: {
      Headers.contentTypeHeader: ['application/feed+json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Widget _wrap(Widget page, {List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: overrides,
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp(
          home: page,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );

void main() {
  late AppDatabase db;
  late TagRepository tags;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    tags = TagRepository(db: db);
    final now = DateTime(2026);
    final feedId = await db.into(db.feeds).insert(
          FeedsCompanion.insert(
            title: 'Feed',
            feedUrl: 'https://example.test/feed.xml',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final articleId = await db.into(db.feedItems).insert(
          FeedItemsCompanion.insert(
            feedId: feedId,
            title: 'Article',
            url: 'https://example.test/article',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ),
        );
    final tag = await tags.createTag(name: 'Reading List');
    await tags.tagItem(tag.id, articleId);
  });

  tearDown(AppDatabase.shutdown);

  Future<void> open(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _wrap(const SourceListPage(), overrides: overrides),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tag management menu exposes export and explicit WebDAV publish',
      (tester) async {
    await open(tester);

    await tester.longPress(find.text('Reading List'));
    await tester.pumpAndSettle();
    expect(find.text('Export JSON Feed'), findsOneWidget);
    expect(find.text('Publish to WebDAV…'), findsOneWidget);

    await tester.tap(find.text('Publish to WebDAV…'));
    await tester.pumpAndSettle();
    expect(find.text('Publish to WebDAV'), findsOneWidget);

    await tester.enterText(
      find.byType(ReederTextField).first,
      'http://dav.example.test/public/',
    );
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('valid HTTPS WebDAV directory URL'),
      findsOneWidget,
    );
  });

  testWidgets('built-in tags can be exported without rename/delete actions',
      (tester) async {
    await open(tester);
    final l10n =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;

    await tester.longPress(find.text(l10n.later));
    await tester.pumpAndSettle();

    expect(find.text('Export JSON Feed'), findsOneWidget);
    expect(find.text('Publish to WebDAV…'), findsOneWidget);
    expect(find.text(l10n.rename), findsNothing);
    expect(find.text(l10n.deleteTag), findsNothing);
  });

  testWidgets('auto-update is off by default and must be explicitly enabled',
      (tester) async {
    final adapter = _RecordingAdapter();
    await open(
      tester,
      overrides: [
        jsonFeedPublicationServiceProvider.overrideWithValue(
          JsonFeedPublicationService(dio: Dio()..httpClientAdapter = adapter),
        ),
      ],
    );

    await tester.longPress(find.text('Reading List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish to WebDAV…'));
    await tester.pumpAndSettle();

    expect(find.text('Auto-update after publishing'), findsOneWidget);
    final toggle = tester.widget<ReederSwitch>(find.byType(ReederSwitch));
    expect(toggle.value, isFalse);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);

    await tester.enterText(
        find.byType(ReederTextField).at(0), 'https://dav.example.test/public/');
    await tester.enterText(find.byType(ReederTextField).at(1), 'alice');
    await tester.enterText(find.byType(ReederTextField).at(2), 'secret');
    await tester.tap(find.byType(ReederSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();

    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.method, 'PUT');
    final stored = await const FlutterSecureStorage().readAll();
    final configEntries =
        stored.entries.where((entry) => !entry.key.contains('.index.'));
    expect(configEntries, hasLength(1));
    expect(configEntries.single.value, contains('secret'));
    expect(configEntries.single.value, contains('lastPublishedHash'));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('an enabled auto-update target can be disabled and removed',
      (tester) async {
    final adapter = _RecordingAdapter();
    final overrides = [
      jsonFeedPublicationServiceProvider.overrideWithValue(
        JsonFeedPublicationService(dio: Dio()..httpClientAdapter = adapter),
      ),
    ];
    await open(tester, overrides: overrides);

    await tester.longPress(find.text('Reading List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish to WebDAV…'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(ReederTextField).at(0), 'https://dav.example.test/public/');
    await tester.enterText(find.byType(ReederTextField).at(1), 'alice');
    await tester.enterText(find.byType(ReederTextField).at(2), 'secret');
    await tester.tap(find.byType(ReederSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(
      (await const FlutterSecureStorage().readAll())
          .keys
          .where((key) => !key.contains('.index.')),
      hasLength(1),
    );

    await tester.longPress(find.text('Reading List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish to WebDAV…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Auto-update is on:'), findsOneWidget);
    expect(find.text('Disable auto-update'), findsOneWidget);
    await tester.tap(find.text('Disable auto-update'));
    await tester.pumpAndSettle();

    expect(adapter.requests.every((request) => request.method == 'PUT'), isTrue);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
