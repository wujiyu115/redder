import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';

class ReadingReportCard extends StatelessWidget {
  final ({int completed, int words, int activeDays, String? topFeed}) report;

  const ReadingReportCard({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final text = AppLocalizations.of(context)!;
    final items = [
      (text.reportCompleted, '${report.completed}'),
      (text.reportWords, '${report.words}'),
      (text.reportActiveDays, '${report.activeDays}'),
      if (report.topFeed != null) (text.reportTopFeed, report.topFeed!),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.separatorColor, width: .5),
      ),
      child: Wrap(
        spacing: 20,
        runSpacing: 12,
        children: [
          for (final item in items)
            SizedBox(
              width: 130,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.$1,
                      style: theme.typography.caption
                          .copyWith(color: theme.secondaryTextColor)),
                  const SizedBox(height: 3),
                  Text(item.$2, style: theme.typography.listTitle),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
