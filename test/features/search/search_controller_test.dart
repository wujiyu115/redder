import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/features/search/search_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';

class _DelayedArticleRepository extends ArticleRepository {
  final started = Completer<void>();
  final response = Completer<List<FeedItem>>();

  @override
  Future<List<FeedItem>> searchArticles(String query,
      {int limit = 50, int? accountId, SearchOptions options = const SearchOptions()}) {
    started.complete();
    return response.future;
  }
}

void main() {
  test('clearing a search discards a response already in flight', () async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final articles = _DelayedArticleRepository();
    final container = ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) => null),
      articleRepositoryProvider.overrideWithValue(articles),
    ]);
    addTearDown(container.dispose);
    final controller = container.read(searchControllerProvider.notifier);

    final search = controller.search('old query');
    await articles.started.future;
    controller.clear();
    articles.response.complete([]);
    await search;

    final state = container.read(searchControllerProvider);
    expect(state.query, isEmpty);
    expect(state.hasSearched, isFalse);
  });
}
