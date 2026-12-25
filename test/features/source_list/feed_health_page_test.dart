import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/source_list/feed_health.dart';
import 'package:reeder/features/source_list/feed_health_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  final now = DateTime(2026, 12, 20, 12);

  Future<void> pumpPage(
    WidgetTester tester,
    List<FeedHealth> feeds, {
    Locale locale = const Locale('zh'),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [feedHealthProvider.overrideWith((ref) async => feeds)],
      child: ReederTheme(
        data: lightTheme,
        child: CupertinoApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const FeedHealthPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  FeedHealth feed({
    required int id,
    required String title,
    int? fetchDurationMs,
  }) =>
      FeedHealth(
        id: id,
        title: title,
        lastFetched: now,
        latestArticle: now,
        articleCount: 1,
        fetchDurationMs: fetchDurationMs,
      );

  testWidgets('shows per-feed refresh duration and slow marker in Chinese',
      (tester) async {
    await pumpPage(tester, [
      feed(
          id: 1,
          title: 'Slow Feed',
          fetchDurationMs: FeedHealth.slowFetchThresholdMs),
      feed(id: 2, title: 'Fast Feed', fetchDurationMs: 320),
    ]);

    expect(find.textContaining('慢源 · 耗时 5.0s'), findsOneWidget);
    expect(find.textContaining('耗时 320ms'), findsOneWidget);
  });

  testWidgets('shows per-feed refresh duration and slow marker in English',
      (tester) async {
    await pumpPage(
      tester,
      [
        feed(id: 1, title: 'Slow Feed', fetchDurationMs: 6500),
      ],
      locale: const Locale('en'),
    );

    expect(find.textContaining('Slow · Fetch time 6.5s'), findsOneWidget);
  });
}
