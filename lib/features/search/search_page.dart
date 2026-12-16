import 'package:flutter/cupertino.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../source_list/source_list_controller.dart';
import '../../data/models/search_options.dart';
import 'search_options_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../core/extensions/string_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/shimmer_loading.dart';
import 'search_controller.dart' as sc;

/// Full-text search page.
///
/// Provides a search input field with debounced search,
/// displays results with keyword highlighting in titles.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    // Auto-focus the search field
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final searchState = ref.watch(sc.searchControllerProvider);
    final options = ref.watch(sc.searchOptionsProvider);
    ref.listen(accountSwitchProvider, (_, __) => _searchController.clear());
    final l10n = AppLocalizations.of(context)!;

    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.search,
        actions: [
          if (searchState.query.trim().isNotEmpty)
            ReederButton.icon(
                label: l10n.saveSearch,
                icon: const Icon(CupertinoIcons.bookmark),
                onPressed: () => context.pushNamed('filterNew',
                    extra: SavedSearch(searchState.query.trim(), options))),
          ReederButton.icon(
              label: l10n.searchFilters,
              icon: Icon(options.active
                  ? CupertinoIcons.line_horizontal_3_decrease_circle_fill
                  : CupertinoIcons.line_horizontal_3_decrease_circle),
              onPressed: () async {
                _focusNode.unfocus();
                final account = ref.read(accountSwitchProvider);
                final sources =
                    ref.read(sourceListControllerProvider).valueOrNull;
                final selected = await chooseSearchOptions(context, options,
                    sources?.accountId == account ? sources : null);
                if (!mounted ||
                    selected == null ||
                    ref.read(accountSwitchProvider) != account) {
                  return;
                }
                ref.read(sc.searchOptionsProvider.notifier).state = selected;
                await ref
                    .read(sc.searchControllerProvider.notifier)
                    .search(_searchController.text);
              })
        ],
        showBackButton: true,
        onBack: () {
          ref.read(sc.searchControllerProvider.notifier).clear();
          context.pop();
        },
      ),
      body: Column(
        children: [
          // Search input
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
              vertical: AppDimensions.spacingS,
            ),
            child: ReederTextField(
              controller: _searchController,
              focusNode: _focusNode,
              placeholder: l10n.searchArticles,
              onChanged: (value) {
                ref
                    .read(sc.searchControllerProvider.notifier)
                    .updateQuery(value);
              },
              onSubmitted: (value) {
                ref.read(sc.searchControllerProvider.notifier).search(value);
              },
            ),
          ),

          // Separator
          Container(
            height: AppDimensions.separatorThickness,
            color: theme.separatorColor,
          ),

          // Results
          Expanded(
            child: _buildResults(searchState, theme, l10n),
          ),
        ],
      ),
    );
  }

  Widget _buildResults(sc.SearchState searchState, ReederThemeData theme,
      AppLocalizations l10n) {
    if (searchState.isLoading) {
      return const ShimmerLoading(itemCount: 6);
    }

    if (searchState.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppDimensions.spacing),
          child: Text(
            l10n.searchError(searchState.error!),
            style: theme.typography.body.copyWith(
              color: theme.destructiveColor,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (!searchState.hasSearched) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppDimensions.spacingXXL),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '🔍',
                style: TextStyle(fontSize: 48),
              ),
              const SizedBox(height: AppDimensions.spacing),
              Text(
                l10n.searchYourArticles,
                style: theme.typography.listTitle.copyWith(
                  color: theme.secondaryTextColor,
                ),
              ),
              const SizedBox(height: AppDimensions.spacingS),
              Text(
                l10n.searchByTitleContentAuthor,
                style: theme.typography.caption.copyWith(
                  color: theme.tertiaryTextColor,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (searchState.results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppDimensions.spacingXXL),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '🔍',
                style: TextStyle(fontSize: 48),
              ),
              const SizedBox(height: AppDimensions.spacing),
              Text(
                l10n.noResultsFound,
                style: theme.typography.listTitle.copyWith(
                  color: theme.secondaryTextColor,
                ),
              ),
              const SizedBox(height: AppDimensions.spacingS),
              Text(
                l10n.tryDifferentKeywords,
                style: theme.typography.caption.copyWith(
                  color: theme.tertiaryTextColor,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: searchState.results.length,
      itemBuilder: (context, index) {
        final item = searchState.results[index];
        return _HighlightedArticleItem(
          item: item,
          query: searchState.query,
          feedTitle: searchState.feedTitles[item.feedId],
          feedIconUrl: searchState.feedIcons[item.feedId],
          onTap: () => context.push('/timeline/all/article/${item.id}',
              extra: {'findText': searchState.query.trim()}),
          theme: theme,
        );
      },
    );
  }
}

/// Article list item with keyword highlighting in the title.
class _HighlightedArticleItem extends StatelessWidget {
  final FeedItem item;
  final String query;
  final String? feedTitle;
  final String? feedIconUrl;
  final VoidCallback? onTap;
  final ReederThemeData theme;

  const _HighlightedArticleItem({
    required this.item,
    required this.query,
    this.feedTitle,
    this.feedIconUrl,
    this.onTap,
    required this.theme,
  });

  String get _summary => item.summary?.plainText ?? '';

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimensions.listItemPaddingH,
          vertical: AppDimensions.spacingM,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Feed info
            if (feedTitle != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  feedTitle!,
                  style: theme.typography.caption.copyWith(
                    color: theme.secondaryTextColor,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),

            // Highlighted title
            _highlight(
                item.title,
                theme.typography.listTitle
                    .copyWith(color: theme.primaryTextColor)),

            // Summary — feed HTML would otherwise leak tags and entities.
            if (_summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: _highlight(
                    _summary,
                    theme.typography.summary
                        .copyWith(color: theme.secondaryTextColor)),
              ),

            // Separator
            Padding(
              padding: const EdgeInsets.only(top: AppDimensions.spacingM),
              child: Container(
                height: AppDimensions.separatorThickness,
                color: theme.separatorColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _highlight(String value, TextStyle style) {
    final spans = <TextSpan>[];
    int offset = 0;
    if (query.isNotEmpty) {
      for (final match in RegExp(RegExp.escape(query), caseSensitive: false)
          .allMatches(value)) {
        spans.add(TextSpan(text: value.substring(offset, match.start)));
        spans.add(TextSpan(
            text: match.group(0),
            style: TextStyle(
                color: theme.accentColor, fontWeight: FontWeight.w700)));
        offset = match.end;
      }
    }
    spans.add(TextSpan(text: value.substring(offset)));
    return Text.rich(TextSpan(children: spans),
        style: style, maxLines: 2, overflow: TextOverflow.ellipsis);
  }
}
