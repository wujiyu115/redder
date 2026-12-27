import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../shared/providers/account_provider.dart';
import '../article_detail/narration_queue.dart';
import 'episode_queue.dart';

enum MixedKind { article, episode }

typedef MixedItem = ({MixedKind kind, int id});

typedef MixedQueueData = ({
  int? account,
  List<MixedItem> items,
  List<MixedItem> available,
  Map<int, String> titles,
});

final mixedQueueProvider = FutureProvider.autoDispose((ref) async {
  ref.watch(accountSwitchProvider);
  final account = await ref.read(accountSwitchProvider.notifier).resolve();
  return MixedQueue(account).load();
});

class MixedQueue {
  MixedQueue(this.account);
  final int? account;
  final db = AppDatabase.instance;
  static const _prefix = 'mixed:';

  Expression<bool> _scope($HomeEntriesTable row) =>
      row.scope.equals(account ?? 0) & row.name.like('$_prefix%');

  Future<MixedQueueData> load() async {
    final rows = await (db.select(db.homeEntries)
          ..where(_scope)
          ..orderBy([(row) => OrderingTerm.asc(row.id)]))
        .get();
    final saved = <MixedItem>[];
    for (final row in rows) {
      if (row.name.split(':') case [_, final name, final value]) {
        final id = int.tryParse(value);
        final kind = MixedKind.values.asNameMap()[name];
        if (id != null && kind != null) saved.add((kind: kind, id: id));
      }
    }
    final sources = [
      for (final id in await NarrationQueue.list(account))
        (kind: MixedKind.article, id: id),
      for (final entry in await EpisodeQueue(account).entries())
        (kind: MixedKind.episode, id: entry.id),
    ];
    final ids = {...saved, ...sources}.map((e) => e.id).toSet();
    final a = db.feedItems;
    final titles = <int, String>{};
    if (ids.isNotEmpty) {
      final articles = await (db.selectOnly(a)
            ..addColumns([a.id, a.title])
            ..where(a.id.isIn(ids))
            ..where(account == null
                ? a.accountId.isNull()
                : a.accountId.equals(account!)))
          .get();
      for (final row in articles) {
        titles[row.read(a.id)!] = row.read(a.title)!;
      }
    }
    final items = saved.where((e) => titles.containsKey(e.id)).toList();
    final available = sources.toSet()..removeAll(items);
    return (
      account: account,
      items: items,
      available: available.where((e) => titles.containsKey(e.id)).toList(),
      titles: titles,
    );
  }

  // Only copy references. Playing or editing the mix never consumes either source.
  Future<void> save(List<MixedItem> items) => db.transaction(() async {
        final current = await load();
        final allowed = {...current.items, ...current.available};
        if (!items.every(allowed.remove)) {
          throw StateError('Invalid mixed queue');
        }
        await (db.delete(db.homeEntries)..where(_scope)).go();
        await db.batch((batch) {
          for (final item in items) {
            batch.insert(
                db.homeEntries,
                HomeEntriesCompanion.insert(
                  scope: account ?? 0,
                  name: '$_prefix${item.kind.name}:${item.id}',
                ));
          }
        });
      });
}
