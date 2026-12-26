import 'package:flutter/cupertino.dart';
import 'package:flutter/widgets.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/article_mutes.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_popup_menu.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_toast.dart';

/// Localized copy for the mute UI.
///
/// `lib/l10n` is owned by a parallel change, so the new strings live here and
/// pick a language from the ambient locale.
class MuteText {
  final bool zh;

  const MuteText(this.zh);

  factory MuteText.of(BuildContext context) =>
      MuteText(Localizations.localeOf(context).languageCode == 'zh');

  String get mute => zh ? '限时静音' : 'Mute for now';
  String get muteSource => zh ? '静音此来源' : 'Mute this source';
  String get muteKeyword => zh ? '静音关键词' : 'Mute keyword';
  String get keywordHint =>
      zh ? '关键词（匹配标题、摘要与作者）' : 'Keyword (title, summary, author)';
  String get unmute => zh ? '取消静音' : 'Unmute';
  String get manage => zh ? '管理静音' : 'Manage mutes';
  String get manageTitle => zh ? '限时静音' : 'Timed mutes';
  String get close => zh ? '完成' : 'Done';
  String get noMutes => zh ? '暂无静音' : 'No active mutes';
  String get add => zh ? '添加' : 'Add';
  String get day1 => zh ? '1 天' : '1 day';
  String get day7 => zh ? '7 天' : '7 days';

  String muteSourceFor(int days) =>
      zh ? '静音来源 $days 天' : 'Mute source for $days day(s)';
  String sourceLabel(String title) => zh ? '来源：$title' : 'Source: $title';
  String keywordLabel(String keyword) =>
      zh ? '关键词：$keyword' : 'Keyword: $keyword';
  String remaining(int hours) => zh ? '剩余 $hours 小时' : '$hours h left';
  String mutedToast(int days) =>
      zh ? '已静音，$days 天后自动恢复' : 'Muted, auto-resumes in $days day(s)';
  String get unmutedToast => zh ? '已取消静音' : 'Mute cancelled';
}

/// Long-press menu for a feed: mute 1 or 7 days, unmute, or open the manager.
///
/// Returns true when a mute was added or removed.
Future<bool> showSourceMuteMenu(
  BuildContext context,
  Offset position, {
  required int? accountId,
  required int feedId,
}) async {
  final t = MuteText.of(context);
  final active = await ArticleMuteStore.list(accountId);
  final existing =
      active.where((mute) => mute.feedId == feedId).toList(growable: false);
  if (!context.mounted) return false;
  final selected = await ReederPopupMenu.show(
    context: context,
    position: position,
    items: [
      ReederPopupMenuItem(id: 'mute1', label: t.muteSourceFor(1)),
      ReederPopupMenuItem(id: 'mute7', label: t.muteSourceFor(7)),
      if (existing.isNotEmpty)
        ReederPopupMenuItem(id: 'unmute', label: t.unmute),
      ReederPopupMenuItem(id: 'manage', label: t.manage),
    ],
  );
  if (selected == null || !context.mounted) return false;
  switch (selected) {
    case 'mute1':
      return _muteSource(context, accountId, feedId, 1);
    case 'mute7':
      return _muteSource(context, accountId, feedId, 7);
    case 'unmute':
      for (final mute in existing) {
        await ArticleMuteStore.unmute(accountId, mute);
      }
      if (context.mounted) ReederToast.show(context, t.unmutedToast);
      return true;
    case 'manage':
      return showMuteManager(context, accountId: accountId);
  }
  return false;
}

/// Long-press menu for an article: mute its source, a keyword, or manage.
///
/// Returns true when a mute was added or removed.
Future<bool> showArticleMuteMenu(
  BuildContext context,
  Offset position, {
  required int? accountId,
  required FeedItem item,
}) async {
  final t = MuteText.of(context);
  final selected = await ReederPopupMenu.show(
    context: context,
    position: position,
    items: [
      ReederPopupMenuItem(id: 'src1', label: t.muteSourceFor(1)),
      ReederPopupMenuItem(id: 'src7', label: t.muteSourceFor(7)),
      ReederPopupMenuItem(id: 'keyword', label: t.muteKeyword),
      ReederPopupMenuItem(id: 'manage', label: t.manage),
    ],
  );
  if (selected == null || !context.mounted) return false;
  switch (selected) {
    case 'src1':
      return _muteSource(context, accountId, item.feedId, 1);
    case 'src7':
      return _muteSource(context, accountId, item.feedId, 7);
    case 'keyword':
      return _promptKeywordMute(context, accountId);
    case 'manage':
      return showMuteManager(context, accountId: accountId);
  }
  return false;
}

Future<bool> _muteSource(
    BuildContext context, int? accountId, int feedId, int days) async {
  await ArticleMuteStore.muteSource(accountId, feedId, Duration(days: days));
  if (context.mounted) {
    ReederToast.show(context, MuteText.of(context).mutedToast(days));
  }
  return true;
}

Future<bool> _promptKeywordMute(BuildContext context, int? accountId) async {
  final t = MuteText.of(context);
  var keyword = '';
  final days = await ReederDialog.show<int>(
    context: context,
    builder: (_) => ReederDialog(
      title: t.muteKeyword,
      content: _KeywordField(
        hint: t.keywordHint,
        onChanged: (value) => keyword = value,
      ),
      actions: [
        ReederDialogAction(label: t.day1, value: 1),
        ReederDialogAction(label: t.day7, value: 7, isDefault: true),
      ],
    ),
  );
  if (days == null || keyword.trim().isEmpty) return false;
  await ArticleMuteStore.muteKeyword(accountId, keyword, Duration(days: days));
  if (context.mounted) ReederToast.show(context, t.mutedToast(days));
  return true;
}

/// Opens the active-mute list with per-row cancel and an add-keyword field.
///
/// Returns true when a mute was added or removed.
Future<bool> showMuteManager(BuildContext context,
    {required int? accountId}) async {
  final changed = await ReederDialog.show<bool>(
    context: context,
    builder: (_) => _MuteManagerDialog(accountId: accountId),
  );
  return changed ?? false;
}

class _KeywordField extends StatefulWidget {
  final String hint;
  final ValueChanged<String> onChanged;

  const _KeywordField({required this.hint, required this.onChanged});

  @override
  State<_KeywordField> createState() => _KeywordFieldState();
}

class _KeywordFieldState extends State<_KeywordField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReederTextField(
        controller: _controller,
        placeholder: widget.hint,
        autofocus: true,
        showClearButton: true,
        onChanged: widget.onChanged,
      );
}

class _MuteManagerDialog extends StatefulWidget {
  final int? accountId;

  const _MuteManagerDialog({required this.accountId});

  @override
  State<_MuteManagerDialog> createState() => _MuteManagerDialogState();
}

class _MuteManagerDialogState extends State<_MuteManagerDialog> {
  final _keyword = TextEditingController();
  List<ArticleMute>? _mutes;
  Map<int, String> _feedTitles = const {};
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mutes = await ArticleMuteStore.list(widget.accountId);
    final ids = [
      for (final mute in mutes)
        if (mute.feedId != null) mute.feedId!,
    ];
    final titles = <int, String>{};
    if (ids.isNotEmpty && AppDatabase.isInitialized) {
      final db = AppDatabase.instance;
      final rows =
          await (db.select(db.feeds)..where((feed) => feed.id.isIn(ids))).get();
      for (final feed in rows) {
        titles[feed.id] = feed.title;
      }
    }
    if (!mounted) return;
    setState(() {
      _mutes = mutes;
      _feedTitles = titles;
    });
  }

  Future<void> _unmute(ArticleMute mute) async {
    await ArticleMuteStore.unmute(widget.accountId, mute);
    _changed = true;
    await _load();
    if (mounted) ReederToast.show(context, MuteText.of(context).unmutedToast);
  }

  Future<void> _addKeyword(int days) async {
    final text = _keyword.text.trim();
    if (text.isEmpty) return;
    await ArticleMuteStore.muteKeyword(
        widget.accountId, text, Duration(days: days));
    _keyword.clear();
    _changed = true;
    await _load();
    if (mounted) ReederToast.show(context, MuteText.of(context).mutedToast(days));
  }

  @override
  Widget build(BuildContext context) {
    final t = MuteText.of(context);
    final theme = ReederTheme.of(context);
    final mutes = _mutes;
    return ReederDialog(
      title: t.manageTitle,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mutes == null)
            Text(t.manageTitle, style: theme.typography.summary)
          else if (mutes.isEmpty)
            Text(t.noMutes, style: theme.typography.summary)
          else
            for (final mute in mutes)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_label(t, mute)} · ${_remaining(t, mute.until)}',
                        style: theme.typography.summary,
                      ),
                    ),
                    ReederButton(
                      label: t.unmute,
                      onPressed: () => _unmute(mute),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: 8),
          ReederTextField(
            controller: _keyword,
            placeholder: t.keywordHint,
            showClearButton: true,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ReederButton(label: t.day1, onPressed: () => _addKeyword(1)),
              ReederButton(label: t.day7, onPressed: () => _addKeyword(7)),
            ],
          ),
        ],
      ),
      actions: [
        ReederDialogAction(label: t.close, value: _changed, isDefault: true),
      ],
    );
  }

  String _label(MuteText t, ArticleMute mute) => mute.isSource
      ? t.sourceLabel(_feedTitles[mute.feedId] ?? '#${mute.feedId}')
      : t.keywordLabel(mute.keyword!);

  String _remaining(MuteText t, DateTime until) {
    final minutes = until.difference(DateTime.now()).inMinutes;
    return t.remaining(minutes <= 60 ? 1 : (minutes / 60).ceil());
  }
}
