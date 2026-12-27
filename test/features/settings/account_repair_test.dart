import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';
import 'package:reeder/features/settings/data_settings_page.dart';
import 'package:reeder/features/settings/storage_section.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  testWidgets(
      'Inoreader explains limits and requires explicit confirmation before local repair',
      (tester) async {
    final local = SyncLocalDataSource();
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.inoreader.index,
        username: const Value('alice'),
        createdAt: now));
    await local.setActiveAccount(id);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed',
        feedUrl: 'https://e.org/rss',
        accountId: Value(id),
        unreadCount: const Value(9),
        createdAt: now,
        updatedAt: now));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        for (final kind in StorageKind.values)
          storageBytesProvider((kind, id)).overrideWith((_) async => 0),
      ],
      child: ReederTheme(
          data: lightTheme,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: DataSettingsPage(),
          )),
    ));
    await tester.pumpAndSettle();
    final repair = find.text('Repair Account Data');
    await tester.scrollUntilVisible(repair, 300);
    await tester.ensureVisible(repair);
    await tester.pumpAndSettle();
    await tester.tap(repair);
    await tester.pumpAndSettle();
    expect(find.textContaining('alice (Inoreader)'), findsOneWidget);
    expect(find.textContaining('100 recent unread items'), findsOneWidget);
    expect(find.text('Repair and Fetch Recent Items'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await db.select(db.feeds).getSingle()).unreadCount, 9);
    await SyncQueue(local).enqueue(id, SyncQueueAction.star, ['1']);
    await tester.tap(repair);
    await tester.pumpAndSettle();
    expect(find.text('Repair and Fetch Recent Items'), findsNothing);
    await tester.tap(find.text('Repair Locally'));
    await tester.pumpAndSettle();
    expect((await db.select(db.feeds).getSingle()).unreadCount, 0);
    expect(await local.getAllQueueItems(id), hasLength(1));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });
}
