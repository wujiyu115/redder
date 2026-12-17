import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

import '../../test_mocks.mocks.dart';

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  Future<({int account, int folder})> seed() async {
    final db = AppDatabase.instance;
    final now = DateTime.now();
    final account =
        await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
              serviceType: SyncServiceType.reader.index,
              isActive: const Value(true),
              createdAt: now,
            ));
    final folder = await db.into(db.folders).insert(FoldersCompanion.insert(
          name: 'News',
          accountId: Value(account),
          createdAt: now,
          updatedAt: now,
        ));
    await db.batch((batch) {
      for (var feed = 1; feed <= 78; feed++) {
        batch.insert(
            db.feeds,
            FeedsCompanion.insert(
              id: Value(feed),
              title: 'Feed $feed',
              feedUrl: 'https://example.org/feed/$feed',
              accountId: Value(account),
              folderId: Value(folder),
              createdAt: now,
              updatedAt: now,
            ));
        for (var n = 1; n <= 50; n++) {
          final id = (feed - 1) * 50 + n;
          batch.insert(
              db.feedItems,
              FeedItemsCompanion.insert(
                id: Value(id),
                feedId: feed,
                accountId: Value(account),
                title: 'Item $id',
                url: 'https://example.org/$id',
                publishedAt: now,
                fetchedAt: now,
                createdAt: now,
              ));
          batch.insert(
              db.remoteIdMappings,
              RemoteIdMappingsCompanion.insert(
                accountId: account,
                localType: 'article',
                localId: id,
                remoteId: '$id',
              ));
        }
      }
    });

    return (account: account, folder: folder);
  }

  test('a queue write failure rolls back all local marks and earlier chunks',
      () async {
    final db = AppDatabase.instance;
    final source = await seed();
    await db.customStatement('''
      CREATE TRIGGER reject_second BEFORE INSERT ON sync_queue_items
      WHEN EXISTS (SELECT 1 FROM sync_queue_items)
      BEGIN SELECT RAISE(ABORT, 'queue full'); END
    ''');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final bridge = container.read(syncBridgeProvider);
    await expectLater(
      bridge.markReadBatch([for (var id = 1; id <= 501; id++) id],
          accountId: source.account),
      throwsA(predicate((error) => error.toString().contains('queue full'))),
    );
    expect(await db.select(db.syncQueueItems).get(), isEmpty);
    expect(
        await (db.select(db.feedItems)
              ..where((item) => item.isRead.equals(true)))
            .get(),
        isEmpty);
  });

  testWidgets('3900 articles update the folder before Reader responds',
      (tester) async {
    final db = AppDatabase.instance;
    final (:account, :folder) = await seed();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['wifi'],
    );
    final registry = MockSyncServiceRegistry();
    final reader = MockSyncService();
    when(registry.activeService).thenReturn(reader);
    when(reader.serviceType).thenReturn(SyncServiceType.reader);
    final response = Completer<void>();
    final uploaded = <String>[];
    var requests = 0;
    when(reader.markAsRead(any)).thenAnswer((call) async {
      requests++;
      await response.future;
      uploaded.addAll(call.positionalArguments.single as List<String>);
    });
    when(reader.markAsUnread(any))
        .thenAnswer((_) async => uploaded.remove('1'));
    final container = ProviderContainer(overrides: [
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
    addTearDown(container.dispose);
    container.listen(sourceListControllerProvider, (_, __) {});
    await tester.pumpAndSettle();
    int unread() => container
        .read(sourceListControllerProvider)
        .requireValue
        .folders
        .single
        .unreadCount;
    expect(unread(), 3900);
    final source = container.read(sourceListControllerProvider.notifier);
    final elapsed = Stopwatch()..start();
    expect(await source.markSourceRead(folderId: folder), isTrue);
    elapsed.stop();
    debugPrint(
        '3900 local marks and folder refresh: ${elapsed.elapsedMilliseconds} ms');
    expect(unread(), 0);
    await tester.pump();
    expect(requests, 2);
    expect(await db.select(db.syncQueueItems).get(), hasLength(8));

    // An immediate undo must be sent after the outstanding reads.
    await container
        .read(syncBridgeProvider)
        .markAsUnreadWithSync([1], accountId: account);
    verifyNever(reader.markAsUnread(any));
    response.complete();
    await container.read(syncEngineProvider).runExclusive(() async {});
    expect(requests, 8);
    expect(
        uploaded, unorderedEquals([for (var id = 2; id <= 3900; id++) '$id']));
    expect(await db.select(db.syncQueueItems).get(), isEmpty);
  });
}
