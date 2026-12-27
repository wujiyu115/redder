import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test('OPML export and source tree follow the local or signed-in account',
      () async {
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final id = await db
        .into(db.syncAccounts)
        .insert(SyncAccountsCompanion.insert(serviceType: 0, createdAt: now));
    for (final account in [null, id]) {
      final label = account == null ? 'local' : 'remote';
      final folder = await db.into(db.folders).insert(FoldersCompanion.insert(
          accountId: Value(account),
          name: '$label folder',
          createdAt: now,
          updatedAt: now));
      for (final parent in [null, folder]) {
        final key = '$label-${parent == null ? 'root' : 'child'}';
        await db.into(db.feeds).insert(FeedsCompanion.insert(
            title: key,
            accountId: Value(account),
            folderId: Value(parent),
            feedUrl: 'https://example.org/$key',
            createdAt: now,
            updatedAt: now));
      }
    }
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Future<void> verify(String label, String other) async {
      final controller = container.read(sourceListControllerProvider.notifier);
      final xml = await controller.exportOpml();
      expect(xml, contains('$label folder'));
      expect(xml, contains('https://example.org/$label-child'));
      expect(xml, contains('https://example.org/$label-root'));
      expect(xml, isNot(contains(other)));
      await controller.reloadData();
      final data = container.read(sourceListControllerProvider).requireValue;
      expect(data.feeds.map((f) => f.title),
          unorderedEquals(['$label-root', '$label-child']));
      expect(data.folders.single.name, '$label folder');
    }

    await verify('local', 'remote');
    await container.read(accountSwitchProvider.notifier).switchAccount(id);
    await verify('remote', 'local');
  });
}
