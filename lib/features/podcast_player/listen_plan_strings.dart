import 'package:flutter/widgets.dart';

/// Localized copy for generated listening plans.
///
/// `lib/l10n` is owned by a parallel change, so these strings pick a language
/// from the ambient locale instead of editing the generated catalogs.
class ListenPlanText {
  const ListenPlanText(this.zh);

  factory ListenPlanText.of(BuildContext context) =>
      ListenPlanText(Localizations.localeOf(context).languageCode == 'zh');

  final bool zh;

  String get open => zh ? '生成听单' : 'Listening mix';
  String get title => zh ? '按时间生成听单' : 'Listening mix';
  String get minutesHint => zh ? '可用时间（分钟）' : 'Available minutes';
  String get generate => zh ? '生成' : 'Generate';
  String get priority => zh ? '节目优先级' : 'Show priority';
  String get priorityHint => zh
      ? '优先节目会先进入听单，设置按账号保存'
      : 'Priority shows are picked first; saved per account';
  String get save => zh ? '保存' : 'Save';
  String get saveAs => zh ? '保存方案' : 'Save as';
  String get planName => zh ? '方案名称' : 'Mix name';
  String get dailyTime => zh ? '每日时间 HH:mm（可选）' : 'Daily HH:mm (optional)';
  String get scheduleHint => zh
      ? '按本地时间生成草案，错过时下次打开补生成。编辑过的草案会保留，删除草案可恢复每日生成。'
      : 'Drafts use local time and catch up on next open. Editing a draft pauses updates until you delete the draft.';
  String get invalidName => zh ? '请填写未使用的名称' : 'Enter a unique name';
  String get invalidTime => zh ? '时间格式如 07:30' : 'Use a time like 07:30';
  String get noSaved => zh ? '暂无已保存的方案' : 'No saved mixes yet';
  String get saved => zh ? '我的方案' : 'Saved mixes';
  String get draft => zh ? '定时草案' : 'Daily draft';
  String get protected => zh ? '已编辑，暂停更新' : 'Edited, updates paused';
  String get delete => zh ? '删除' : 'Delete';
  String get deleteMix =>
      zh ? '删除方案及其定时草案？' : 'Delete this mix and its daily draft?';
  String get deleteDraft =>
      zh ? '删除此草案并恢复定时生成？' : 'Delete this draft and resume daily updates?';
  String get mixChanged => zh
      ? '听单已更新，本次操作未保存。请在“我的方案”中查看最新版本。'
      : 'Mix changed. Your action was skipped. Check Saved mixes for the latest version.';
  String get saveFailed => zh ? '无法保存听单更改' : 'Could not save mix changes';
  String mixDetails(int minutes, int? time) {
    final duration = zh ? '$minutes 分钟' : '$minutes min';
    if (time == null) return duration;
    final clock =
        '${(time ~/ 60).toString().padLeft(2, '0')}:${(time % 60).toString().padLeft(2, '0')}';
    return zh ? '$duration · 每日 $clock' : '$duration · Daily $clock';
  }

  String get cancel => zh ? '取消' : 'Cancel';
  String get retry => zh ? '重试' : 'Try again';
  String get loadFailed => zh ? '无法生成听单' : 'Could not build the mix';
  String get appendFailed => zh ? '追加到队列失败' : 'Could not append to the queue';
  String get invalidMinutes =>
      zh ? '请输入 1 到 1440 之间的分钟数' : 'Enter minutes between 1 and 1440';
  String get remove => zh ? '移除' : 'Remove';
  String get reorder => zh ? '调整顺序' : 'Reorder';
  String get emptyCandidates =>
      zh ? '通勤列表暂无可用单集' : 'No commute episodes available';
  String noFit(int minutes) =>
      zh ? '没有单集能在 $minutes 分钟内听完' : 'No episodes fit in $minutes min';
  String get noFitHint =>
      zh ? '增加可用时间或调高播放倍速' : 'Add time or raise the playback speed';
  String get emptyDraft => zh ? '听单为空' : 'The mix is empty';
  String confirm(int count) =>
      zh ? '追加到队列（$count）' : 'Append to queue ($count)';
  String summary(int count, int listenSeconds, int minutes) => zh
      ? '已选 $count 集 · 约 ${duration(listenSeconds)} / 可用 $minutes 分钟'
      : '$count selected · about ${duration(listenSeconds)} of $minutes min';

  String episodeMeta(String feedTitle, int remainingSeconds, double speed,
      int listenSeconds, bool priority) {
    final parts = <String>[
      if (priority) zh ? '优先' : 'Priority',
      feedTitle,
      zh
          ? '剩余 ${duration(remainingSeconds)}'
          : '${duration(remainingSeconds)} left',
      speedLabel(speed),
      zh
          ? '约 ${duration(listenSeconds)}'
          : '${duration(listenSeconds)} at speed',
    ];
    return parts.join(' · ');
  }

  String duration(int seconds) {
    if (seconds < 60) return zh ? '$seconds 秒' : '$seconds sec';
    final minutes = (seconds / 60).ceil();
    return zh ? '$minutes 分钟' : '$minutes min';
  }

  String speedLabel(double speed) {
    final value = speed
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '$value×';
  }
}
