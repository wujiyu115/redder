import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/date_formatter.dart';
import '../../l10n/app_localizations.dart';
import 'usage_meter.dart';

class ReadingReportCard extends StatelessWidget {
  final ReadingReport report;

  const ReadingReportCard({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final text = AppLocalizations.of(context)!;
    final caption =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    final items = [
      (text.reportCompleted, '${report.completed}'),
      (text.reportCompletionRate, '${(report.completionRate * 100).round()}%'),
      (text.reportWords, '${report.words}'),
      (text.reportActiveDays, '${report.streakDays}'),
    ];
    final peak = report.hourly.fold<int>(0, (a, b) => a > b ? a : b);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.separatorColor, width: .5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 20,
            runSpacing: 12,
            children: [
              for (final item in items)
                SizedBox(
                  width: 130,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.$1, style: caption),
                      const SizedBox(height: 3),
                      Text(item.$2, style: theme.typography.listTitle),
                    ],
                  ),
                ),
            ],
          ),
          if (report.feedRanking.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(text.reportFeedRanking, style: caption),
            const SizedBox(height: 6),
            for (final feed in report.feedRanking)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(
                    child: Text(feed.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.summary),
                  ),
                  const SizedBox(width: 8),
                  Text(DateFormatter.duration(feed.readMs ~/ 1000),
                      style: caption),
                ]),
              ),
          ],
          if (peak > 0) ...[
            const SizedBox(height: 14),
            Text(text.reportByHour, style: caption),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var hour = 0; hour < 24; hour++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Semantics(
                          label: '$hour:00',
                          value: DateFormatter.duration(report.hourly[hour] ~/ 1000),
                          child: Container(
                            height: 4 + 40 * report.hourly[hour] / peak,
                            decoration: BoxDecoration(
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(2)),
                              color: report.hourly[hour] == 0
                                  ? theme.separatorColor.withValues(alpha: .35)
                                  : theme.accentColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final hour in [0, 6, 12, 18, 23])
                  Text('$hour', style: caption),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
