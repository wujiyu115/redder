import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'excerpts.dart';

class DailyReviewPage extends ConsumerWidget {
  const DailyReviewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final result = ref.watch(dailyReviewProvider(ref.watch(accountSwitchProvider)));
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.dailyReview,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: result.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (_, __) => Center(child: Text(text.error)),
        data: (items) => items.isEmpty
            ? EmptyState(icon: '✦', title: text.dailyReviewEmpty)
            : ListView.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ReederListTile(
                    key: ValueKey(item.id),
                    title: item.title,
                    subtitle: item.note.trim().isEmpty ? item.label : item.note,
                    onTap: () => context.push(
                      '/timeline/all/article/${item.articleId}',
                      extra: {'excerptId': item.id, 'forceReader': item.reader},
                    ),
                  );
                },
              ),
      ),
    );
  }
}
