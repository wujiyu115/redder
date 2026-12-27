import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/reading_goal_service.dart';

/// Localized copy for the daily reading goal.
///
/// `lib/l10n` is owned by a parallel change, so the new strings live here and
/// pick a language from the ambient locale.
class ReadingGoalText {
  const ReadingGoalText(this.zh);

  final bool zh;

  factory ReadingGoalText.of(BuildContext context) =>
      ReadingGoalText(Localizations.localeOf(context).languageCode == 'zh');

  String get sectionTitle => zh ? '每日阅读目标' : 'Daily reading goal';
  String get goal => zh ? '每日目标' : 'Daily goal';
  String minutes(int value) => zh ? '$value 分钟' : '$value min';
  String get reminder => zh ? '目标完成提醒' : 'Goal reminder';
  String get reminderDesc => zh
      ? '达到每日目标后发送通知（默认关闭）'
      : 'Notify when you reach your daily goal (off by default)';
  String get dailyReminder => zh ? '每日阅读提醒' : 'Daily reading reminder';
  String get reminderTime => zh ? '提醒时间（本地时间）' : 'Reminder time (local)';
  String get denied =>
      zh ? '请在系统设置中允许通知。' : 'Allow notifications in system settings.';
  String get progressTitle => zh ? '今日阅读进度' : 'Today’s reading progress';
  String progressValue(int read, int goal) =>
      zh ? '已读 $read / $goal 分钟' : '$read of $goal min read';
  String get completed => zh ? '今日目标已完成' : 'Daily goal completed';
  String remaining(int value) => zh ? '还差 $value 分钟' : '$value min to go';
  String get notificationTitle =>
      zh ? '每日阅读目标已完成' : 'Daily reading goal completed';
  String notificationBody(int goal) => zh
      ? '今天已阅读 $goal 分钟，达到每日目标。'
      : 'You read $goal minutes today and reached your daily goal.';
}

class ReadingGoalCard extends StatelessWidget {
  const ReadingGoalCard({super.key, required this.progress});

  final ReadingGoalProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final text = ReadingGoalText.of(context);
    final done = progress.completed;
    final caption =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    return Semantics(
      label: text.progressTitle,
      value: done
          ? text.completed
          : text.progressValue(progress.readMinutes, progress.goalMinutes),
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.cardBackgroundColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.separatorColor, width: .5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child:
                    Text(text.progressTitle, style: theme.typography.listTitle),
              ),
              Text(
                done
                    ? text.completed
                    : text.remaining(progress.remainingMinutes),
                style: theme.typography.summary.copyWith(
                  color: done ? theme.accentColor : theme.secondaryTextColor,
                ),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              text.progressValue(progress.readMinutes, progress.goalMinutes),
              style: caption,
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 6,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: ColoredBox(
                  color: theme.separatorColor.withValues(alpha: .35),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress.fraction,
                    child: ColoredBox(color: theme.accentColor),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
