import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show MaterialApp;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/services/filter_action_service.dart';
import 'package:reeder/features/filter/filter_action_providers.dart';
import 'package:reeder/features/filter/filter_editor_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/widgets/reeder_button.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';
import 'package:reeder/shared/widgets/shimmer_loading.dart';

class _SwitchNotifier extends AccountSwitchNotifier {
  _SwitchNotifier(super.ref);

  void switchTo(int id) => state = id;
}

class _ManualPreviewService extends FilterActionService {
  final requests = <Completer<FilterActionPreview>>[];

  @override
  Future<FilterActionPreview> previewMatches({
    required int? accountId,
    required Filter criteria,
    int sampleLimit = 5,
  }) {
    final completer = Completer<FilterActionPreview>();
    requests.add(completer);
    return completer.future;
  }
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
  late FilterActionService service;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    service = FilterActionService(
      db: db,
      autoPublishChecker: (_, __) async => false,
    );
    final now = DateTime(2026);
    final feedId = await db.into(db.feeds).insert(
          FeedsCompanion.insert(
            title: 'Feed',
            feedUrl: 'https://example.test/feed.xml',
            createdAt: now,
            updatedAt: now,
          ),
        );
    Future<void> article(String title, String url) =>
        db.into(db.feedItems).insert(
              FeedItemsCompanion.insert(
                feedId: feedId,
                title: title,
                url: url,
                publishedAt: now,
                fetchedAt: now,
                createdAt: now,
              ),
            );
    await article('Flutter Dart', 'https://example.test/1');
    await article('Flutter only', 'https://example.test/2');
    await article('Dart only', 'https://example.test/3');
  });

  tearDown(AppDatabase.shutdown);

  Future<int> insertFilter({String? savedSearch, int? accountId}) =>
      db.into(db.filters).insert(FiltersCompanion.insert(
            name: 'Stored rule',
            accountId: Value(accountId),
            savedSearch: Value(savedSearch),
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ));

  testWidgets('damaged saved search stays blocked until repaired as a search',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 4000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final id = await insertFilter(savedSearch: '{');
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const SizedBox()),
      GoRoute(
          path: '/edit', builder: (_, __) => FilterEditorPage(filterId: id)),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [filterActionServiceProvider.overrideWithValue(service)],
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    ));
    router.push('/edit');
    await tester.pumpAndSettle();
    expect(find.textContaining('saved search is invalid'), findsOneWidget);
    expect(find.textContaining('existing matches'), findsNothing);
    expect(find.text('Match any'), findsNothing);
    final query = find.byType(CupertinoTextField).at(1);
    await tester.tap(find.byType(ReederSwitch).first);
    await tester.tap(find.byType(ReederSwitch).last);
    await tester.enterText(query, '   ');
    await tester.pumpAndSettle();
    for (final label in ['Save', 'Preview matches']) {
      final button =
          tester.widget<ReederButton>(find.widgetWithText(ReederButton, label));
      expect(button.disabled, isTrue);
      button.onPressed?.call();
    }
    await tester.pumpAndSettle();
    expect((await db.select(db.filters).getSingle()).savedSearch, '{');
    expect(await db.select(db.homeEntries).get(), isEmpty);
    expect(find.textContaining('existing matches'), findsNothing);
    await tester.enterText(query, 'Flutter');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview matches'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 existing matches'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(FilterEditorPage), findsNothing);
    final saved = await db.select(db.filters).getSingle();
    expect(SavedSearch.decode(saved.savedSearch!).query, 'Flutter');
    final config = await service.loadConfig(accountId: null, filterId: id);
    expect(config.enabled, isTrue);
    expect(config.addToLater, isTrue);
  });

  for (final missing in [true, false]) {
    testWidgets(
        'unavailable filter leaves loading and blocks edits (missing=$missing)',
        (tester) async {
      final id = missing ? 999 : await insertFilter(accountId: 2);
      final manual = _ManualPreviewService();
      await tester.pumpWidget(_wrap(FilterEditorPage(filterId: id), overrides: [
        filterActionServiceProvider.overrideWithValue(manual),
      ]));
      await tester.pumpAndSettle();
      expect(find.byType(ShimmerLoading), findsNothing);
      expect(find.textContaining('unavailable for the current account'),
          findsOneWidget);
      expect(find.text('Stored rule'), findsNothing);
      expect(manual.requests, isEmpty);
      expect(
          tester
              .widget<ReederButton>(find.widgetWithText(ReederButton, 'Save'))
              .disabled,
          isTrue);
    });
  }

  testWidgets('switching accounts invalidates a pending edit and preview',
      (tester) async {
    final id = await insertFilter();
    final manual = _ManualPreviewService();
    late _SwitchNotifier accounts;
    await tester.pumpWidget(_wrap(FilterEditorPage(filterId: id), overrides: [
      accountSwitchProvider
          .overrideWith((ref) => accounts = _SwitchNotifier(ref)),
      filterActionServiceProvider.overrideWithValue(manual),
    ]));
    await tester.pumpAndSettle();
    expect(manual.requests, hasLength(1));
    final save =
        tester.widget<ReederButton>(find.widgetWithText(ReederButton, 'Save'));
    accounts.switchTo(2);
    save.onPressed?.call();
    manual.requests.single.complete(
        const FilterActionPreview(matchCount: 5, sampleTitles: ['Stale']));
    await tester.pumpAndSettle();
    expect(find.textContaining('unavailable for the current account'),
        findsOneWidget);
    expect(find.text('Stored rule'), findsNothing);
    expect(find.textContaining('Stale'), findsNothing);
    expect(await db.select(db.homeEntries).get(), isEmpty);
  });

  Future<void> addKeyword(
      WidgetTester tester, int fieldIndex, String text) async {
    await tester.enterText(
        find.byType(CupertinoTextField).at(fieldIndex), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  testWidgets(
      'editor previews match-all draft count and samples without saving',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 4000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(
        const FilterEditorPage(),
        overrides: [
          filterActionServiceProvider.overrideWithValue(service),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await addKeyword(tester, 1, 'flutter');
    await addKeyword(tester, 1, 'dart');
    await tester.tap(find.text('Match all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview matches'));
    await tester.pumpAndSettle();

    expect(find.textContaining('1 existing matches'), findsOneWidget);
    expect(find.text('• Flutter Dart'), findsOneWidget);
    expect(find.textContaining('current account'), findsOneWidget);

    // Changing the rule drops the stale preview; nothing was saved either.
    await tester.tap(find.text('Match any'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('existing matches (preview only)'), findsNothing);
    expect(await db.select(db.filters).get(), isEmpty);
    expect(await db.select(db.homeEntries).get(), isEmpty);
    expect(await db.select(db.taggedItems).get(), isEmpty);
  });

  testWidgets('stale preview results are dropped and scans do not overlap',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 4000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final service = _ManualPreviewService();
    await tester.pumpWidget(
      _wrap(
        const FilterEditorPage(),
        overrides: [
          filterActionServiceProvider.overrideWithValue(service),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await addKeyword(tester, 1, 'flutter');
    await tester.tap(find.text('Preview matches'));
    await tester.pumpAndSettle();
    expect(service.requests, hasLength(1));

    // Changing the draft invalidates the in-flight result; tapping again
    // cannot start a concurrent scan while the first one is still running.
    await addKeyword(tester, 1, 'rust');
    await tester.tap(find.text('Preview matches'));
    await tester.pump();
    expect(service.requests, hasLength(1));

    service.requests.first.complete(
      const FilterActionPreview(matchCount: 99, sampleTitles: ['Stale']),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('99 existing matches'), findsNothing);
    expect(
        find.textContaining('existing matches (preview only)'), findsNothing);

    await tester.tap(find.text('Preview matches'));
    await tester.pumpAndSettle();
    expect(service.requests, hasLength(2));
    service.requests.last.complete(
      const FilterActionPreview(matchCount: 2, sampleTitles: ['Fresh']),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2 existing matches'), findsOneWidget);
    expect(find.text('• Fresh'), findsOneWidget);
  });
}
