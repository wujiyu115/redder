import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/models/search_options.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/feed_repository.dart';
import '../../shared/providers/account_provider.dart';
import '../source_list/source_list_controller.dart';

final searchOptionsProvider = StateProvider<SearchOptions>((ref) {
  ref.watch(accountSwitchProvider);
  return const SearchOptions();
});

/// Provider for the search controller.
final searchControllerProvider =
    StateNotifierProvider<SearchController, SearchState>(
  (ref) => SearchController(ref),
);

/// Controller for the search page.
///
/// Manages search query, debounced search execution,
/// and search result state.
class SearchController extends StateNotifier<SearchState> {
  final Ref _ref;
  late final ArticleRepository _articleRepo;
  late final FeedRepository _feedRepo;

  Timer? _debounceTimer;
  int _searchRevision = 0;
  static const _debounceDelay = Duration(milliseconds: 300);

  SearchController(this._ref) : super(const SearchState.initial()) {
    _articleRepo = _ref.read(articleRepositoryProvider);
    _feedRepo = _ref.read(feedRepositoryProvider);
    _ref.listen(accountSwitchProvider, (_, __) => clear());
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  /// Updates the search query with debouncing.
  void updateQuery(String query) {
    _debounceTimer?.cancel();
    final revision = ++_searchRevision;

    if (query.trim().isEmpty) {
      state = const SearchState.initial();
      return;
    }

    state = SearchState(
      query: query,
      results: state.results,
      feedTitles: state.feedTitles,
      feedIcons: state.feedIcons,
      isLoading: true,
      hasSearched: state.hasSearched,
    );

    _debounceTimer = Timer(_debounceDelay, () {
      _performSearch(query.trim(), revision);
    });
  }

  /// Performs the search immediately.
  Future<void> search(String query) async {
    _debounceTimer?.cancel();
    final revision = ++_searchRevision;
    if (query.trim().isEmpty) {
      state = const SearchState.initial();
      return;
    }
    await _performSearch(query.trim(), revision);
  }

  /// Performs the actual search.
  Future<void> _performSearch(String query, int revision) async {
    state = SearchState(
      query: query,
      results: const [],
      feedTitles: const {},
      feedIcons: const {},
      isLoading: true,
      hasSearched: true,
    );

    try {
      // Scope the search to the active account — accountSwitchProvider is
      // async-initialized so await the future instead of reading it sync.
      final accountId = await _ref.read(activeAccountIdProvider.future);
      if (!mounted || revision != _searchRevision) return;
      final results = await _articleRepo.searchArticles(
        query,
        limit: 100,
        accountId: accountId,
        options: _ref.read(searchOptionsProvider),
      );

      if (!mounted || revision != _searchRevision) return;
      final feeds = await _feedRepo.getFeedsByIds(
        results.map((item) => item.feedId).toSet(),
        accountId: accountId,
      );

      if (mounted && revision == _searchRevision) {
        state = SearchState(
          query: query,
          results: results,
          feedTitles: feeds.map((id, feed) => MapEntry(id, feed.title)),
          feedIcons: feeds.map((id, feed) => MapEntry(id, feed.iconUrl)),
          isLoading: false,
          hasSearched: true,
        );
      }
    } catch (e) {
      if (mounted && revision == _searchRevision) {
        state = SearchState(
          query: query,
          results: const [],
          feedTitles: const {},
          feedIcons: const {},
          isLoading: false,
          hasSearched: true,
          error: e.toString(),
        );
      }
    }
  }

  /// Clears the search.
  void clear() {
    _debounceTimer?.cancel();
    _searchRevision++;
    state = const SearchState.initial();
  }
}

/// State for the search page.
class SearchState {
  final String query;
  final List<FeedItem> results;
  final Map<int, String> feedTitles;
  final Map<int, String?> feedIcons;
  final bool isLoading;
  final bool hasSearched;
  final String? error;

  const SearchState({
    required this.query,
    required this.results,
    required this.feedTitles,
    required this.feedIcons,
    required this.isLoading,
    required this.hasSearched,
    this.error,
  });

  const SearchState.initial()
      : query = '',
        results = const [],
        feedTitles = const {},
        feedIcons = const {},
        isLoading = false,
        hasSearched = false,
        error = null;
}
