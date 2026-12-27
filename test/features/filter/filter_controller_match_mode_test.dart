import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/filter_matcher.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/features/filter/filter_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await db.delete(db.filters).go();
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  test('invalid saved searches cannot become plain filters or match all',
      () async {
    final valid = const SavedSearch('Flutter', SearchOptions()).encode();
    for (final value in [
      '{',
      '[]',
      '{}',
      valid.replaceFirst('all', 'unknown'),
      valid.replaceFirst('Flutter', ' '),
      valid.replaceFirst('false', '0'),
      valid.replaceFirst('"days":0', '"days":-2')
    ]) {
      expect(
          () => SavedSearch.decode(value), throwsA(isA<InvalidSavedSearch>()));
    }
    final notifier = container.read(filtersProvider.notifier);
    final created = await notifier.createFilter(name: 'Original');
    await db
        .update(db.filters)
        .write(const FiltersCompanion(savedSearch: Value('{')));
    await expectLater(notifier.updateFilter(created.id, name: 'Bad'),
        throwsA(isA<InvalidSavedSearch>()));
    expect((await db.select(db.filters).getSingle()).name, 'Original');
    final timeline = filterTimelineProvider(created.id);
    await container.read(timeline.notifier).refresh();
    expect(container.read(timeline).error, isA<InvalidSavedSearch>());
    await notifier.updateFilter(created.id,
        name: 'Fixed', search: SavedSearch.decode(valid));
    expect((await db.select(db.filters).getSingle()).savedSearch, valid);
  });

  test('local filters never list, edit, delete or match another account',
      () async {
    final notifier = container.read(filtersProvider.notifier);
    final local = await notifier.createFilter(name: 'Local');
    final now = DateTime(2026);
    final remote = await db.into(db.filters).insert(FiltersCompanion.insert(
        name: 'Remote',
        accountId: const Value(8),
        createdAt: now,
        updatedAt: now));
    await notifier.reload();
    expect(container.read(filtersProvider).requireValue.single.id, local.id);
    expect(await container.read(filterByIdProvider(remote).future), isNull);
    await expectLater(
        notifier.updateFilter(remote, name: 'Wrong'), throwsStateError);
    await notifier.deleteFilter(remote);
    expect((await db.select(db.filters).get()).map((row) => row.name),
        contains('Remote'));
    for (final account in [null, 8]) {
      final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Feed',
          feedUrl: 'https://example.test/$account',
          accountId: Value(account),
          createdAt: now,
          updatedAt: now));
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feed,
          title: 'Article',
          url: 'https://example.test/article/$account',
          accountId: Value(account),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now));
    }
    final timeline = filterTimelineProvider(local.id);
    await container.read(timeline.notifier).refresh();
    expect(
        container.read(timeline).requireValue.items.single.accountId, isNull);
  });

  test('createFilter persists match-all and updateFilter restores legacy any',
      () async {
    final notifier = container.read(filtersProvider.notifier);
    final created = await notifier.createFilter(
      name: 'Flutter Dart',
      includeKeywords: ['flutter', 'dart'],
      matchMode: FilterMatchMode.all,
    );

    expect(created.matchMode, FilterMatchMode.all);
    expect(created.includeKeywordsList, ['flutter', 'dart']);
    expect(created.includeKeywords, contains('"mode":"all"'));

    await notifier.updateFilter(
      created.id,
      name: 'Flutter Dart',
      includeKeywords: ['flutter', 'dart'],
      matchMode: FilterMatchMode.any,
    );
    final updated = await container.read(filterByIdProvider(created.id).future);
    expect(updated!.matchMode, FilterMatchMode.any);
    expect(updated.includeKeywordsList, ['flutter', 'dart']);
    // Any mode keeps the legacy plain-list encoding.
    expect(updated.includeKeywords, '["flutter","dart"]');
  });
}
