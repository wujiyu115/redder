import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/date_formatter.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'reading_stats.dart';
import 'reading_report_card.dart';
import 'reading_goal.dart';
import 'usage_meter.dart';

class UsagePage extends ConsumerStatefulWidget {
  const UsagePage({super.key, this.reading = false});
  final bool reading;
  @override
  ConsumerState<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends ConsumerState<UsagePage> {
  late bool overview = widget.reading;
  UsageGroup group = UsageGroup.day;
  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final account = ref.watch(accountSwitchProvider);
    final result =
        ref.watch(usageProvider((account, overview ? UsageGroup.day : group)));
    final report = ref.watch(readingReportProvider(account));
    return ReederScaffold(
        navBar: ReederNavBar(
            title: overview ? t.readingStats : t.usageStats,
            showBackButton: true,
            onBack: () => context.pop(),
            actions: [
              ReederButton.icon(
                  label: overview ? t.usageStats : t.readingStats,
                  icon: Icon(overview
                      ? CupertinoIcons.list_bullet
                      : CupertinoIcons.chart_bar),
                  onPressed: () => setState(() => overview = !overview)),
              if (!overview && result.asData?.value.isNotEmpty == true)
                ReederButton.icon(
                    label: t.clear,
                    icon: const Icon(CupertinoIcons.trash),
                    onPressed: () async {
                      final clear = await ReederDialog.show<bool>(
                          context: context,
                          builder: (_) => ReederDialog(
                                  title: t.usageStats,
                                  message: t.clearUsageHint,
                                  actions: [
                                    ReederDialogAction(label: t.cancel),
                                    ReederDialogAction(
                                        label: t.clear,
                                        value: true,
                                        isDestructive: true)
                                  ]));
                      if (!mounted ||
                          clear != true ||
                          ref.read(accountSwitchProvider) != account) {
                        return;
                      }
                      await ref.read(usageMeterProvider).clear(account);
                      if (mounted) {
                        ref.invalidate(usageProvider);
                        ref.invalidate(readingReportProvider);
                      }
                    }),
            ]),
        body: Column(children: [
          if (!overview)
            Padding(
                padding: const EdgeInsets.all(12),
                child: CupertinoSlidingSegmentedControl<UsageGroup>(
                    groupValue: group,
                    children: {
                      UsageGroup.day: Text(t.byDay),
                      UsageGroup.week: Text(t.byWeek),
                      UsageGroup.feed: Text(t.feeds)
                    },
                    onValueChanged: (v) {
                      if (v != null) setState(() => group = v);
                    })),
          Expanded(
              child: result.when(
                  loading: () =>
                      const Center(child: CupertinoActivityIndicator()),
                  error: (e, _) =>
                      Center(child: Text(t.errorWithMessage(e.toString()))),
                  data: (rows) => overview
                      ? ReadingStats(
                          key: ValueKey(account),
                          today: ref.read(usageMeterProvider).now(),
                          daily: {
                            for (final row in rows)
                              if (row.read > 0)
                                DateTime.parse('${row.label}T00:00:00Z'):
                                    row.read
                          },
                          footer: Column(children: [
                            ref
                                .watch(readingGoalProgressProvider(account))
                                .when(
                                  loading: () => const SizedBox(height: 8),
                                  error: (_, __) => const SizedBox.shrink(),
                                  data: (progress) =>
                                      ReadingGoalCard(progress: progress),
                                ),
                            report.when(
                              loading: () => const SizedBox(height: 8),
                              error: (_, __) => const SizedBox.shrink(),
                              data: (value) => ReadingReportCard(report: value),
                            ),
                          ]),
                        )
                      : rows.isEmpty
                          ? Center(child: Text(t.noResultsFound))
                          : ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (_, i) {
                                final row = rows[i];
                                return ReederListTile(
                                    title: row.label,
                                    subtitle:
                                        '${t.reading} ${DateFormatter.duration(row.read ~/ 1000)} · ${t.listening} ${DateFormatter.duration(row.listen ~/ 1000)}');
                              }))),
        ]));
  }
}
