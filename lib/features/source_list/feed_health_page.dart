import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'feed_health.dart';

class FeedHealthPage extends ConsumerWidget {
  const FeedHealthPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final health = ref.watch(feedHealthProvider);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.feedHealth,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: health.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (_, __) => Center(child: Text(text.error)),
        data: (feeds) => feeds.isEmpty
            ? EmptyState(icon: '✓', title: text.noResultsFound)
            : ListView.builder(
                itemCount: feeds.length,
                itemBuilder: (context, index) {
                  final feed = feeds[index];
                  final status = switch (feed.status) {
                    FeedHealthStatus.healthy => text.feedHealthHealthy,
                    FeedHealthStatus.stale => text.feedHealthStale,
                    FeedHealthStatus.lowReading => text.feedHealthLowReading,
                    FeedHealthStatus.fetchFailed => text.feedHealthFailing,
                    FeedHealthStatus.noData => text.feedHealthNoData,
                  };
                  final detail = [
                    status,
                    if (feed.isSlow) isZh ? '慢源' : 'Slow',
                    if (feed.consecutiveFailures > 0)
                      text.feedHealthFailureCount(feed.consecutiveFailures),
                    if (feed.fetchDurationMs != null)
                      '${isZh ? '耗时' : 'Fetch time'} ${formatFetchDuration(feed.fetchDurationMs!)}',
                    if (feed.lastFetched != null)
                      '${text.feedHealthFetched} ${feed.lastFetched!.toLocal()}',
                    '${feed.articleCount} ${text.articles}',
                    if (feed.status == FeedHealthStatus.lowReading)
                      text.feedHealthReadRate((feed.readRatio * 100).round()),
                  ].join(' · ');
                  return ReederListTile(
                    key: ValueKey(feed.id),
                    title: feed.title,
                    subtitle: detail,
                    leading: Icon(
                      feed.status == FeedHealthStatus.healthy && !feed.isSlow
                          ? CupertinoIcons.check_mark_circled
                          : CupertinoIcons.exclamationmark_triangle,
                    ),
                  );
                },
              ),
      ),
    );
  }
}
