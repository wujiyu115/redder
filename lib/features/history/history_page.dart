import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/error_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_section_header.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'reading_history.dart';

class HistoryPage extends ConsumerWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    final history = ref.watch(historyProvider);
    return ReederScaffold(
      navBar: ReederNavBar(
          title: text.readingHistory,
          showBackButton: true,
          onBack: () => context.pop(),
          actions: [
            ReederButton.icon(label: text.usageStats, icon: const Icon(CupertinoIcons.chart_bar),
                onPressed: () => context.push('/usage')),
            if (history.asData?.value.$2.isNotEmpty == true)
              ReederButton.icon(
                  label: text.clearReadingHistory,
                  icon: const Icon(CupertinoIcons.trash),
                  onPressed: () async {
                    final account = history.requireValue.$1;
                    final clear = await ReederDialog.show<bool>(
                        context: context,
                        builder: (_) => ReederDialog(
                                title: text.clearReadingHistory,
                                message: text.clearHistoryConfirm,
                                actions: [
                                  ReederDialogAction(
                                      label: text.cancel, isDefault: true),
                                  ReederDialogAction(
                                      label: text.clear,
                                      value: true,
                                      isDestructive: true),
                                ]));
                    if (!context.mounted ||
                        clear != true ||
                        ref.read(historyProvider).asData?.value !=
                            history.requireValue) {
                      return;
                    }
                    try {
                      await clearHistory(account);
                      if (context.mounted) ref.invalidate(historyProvider);
                    } catch (e) {
                      if (context.mounted) {
                        ReederToast.show(
                            context, text.errorWithMessage(e.toString()),
                            isError: true);
                      }
                    }
                  }),
          ]),
      body: history.when(
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (e, _) => ErrorState(
            message: text.failedToLoadArticles,
            details: '$e',
            onRetry: () => ref.invalidate(historyProvider)),
        data: (result) {
          final rows = result.$2;
          if (rows.isEmpty) {
            return EmptyState(icon: '◷', title: text.noReadingHistory);
          }
          return ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                return Column(children: [
                  if (index == 0 || rows[index - 1].day != row.day)
                    ReederSectionHeader(title: row.day),
                  ReederListTile(
                      title: row.title,
                      showDisclosure: true,
                      onTap: () => context.push(
                          '/timeline/feed_${row.feedId}/article/${row.id}')),
                ]);
              });
        },
      ),
    );
  }
}
