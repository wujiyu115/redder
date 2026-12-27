import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../settings/settings_list.dart';
import 'episode_queue.dart';
import 'listen_plan.dart';
import 'listen_plan_schedule.dart';
import 'listen_plan_strings.dart';

/// Preview and edit a time-based listening plan before appending it.
///
/// Saved edits stay separate from the manual queue until confirmation.
class ListenPlanPage extends ConsumerStatefulWidget {
  const ListenPlanPage({super.key, required this.account});

  final int? account;

  @override
  ConsumerState<ListenPlanPage> createState() => _ListenPlanPageState();
}

class _ListenPlanPageState extends ConsumerState<ListenPlanPage> {
  static const _defaultMinutes = 30;
  static const _maxMinutes = 24 * 60;

  late final TextEditingController _minutesController;
  late final _store = ListenPlanStore(widget.account);
  SavedListenPlan? _selected;
  bool _selectedDraft = false;
  int _minutes = _defaultMinutes;
  bool _loading = true;
  bool _busy = false;
  Object? _error;
  int _loadGeneration = 0;
  ListenPlan? _plan;
  List<ListenPlanEpisode> _draft = [];

  @override
  void initState() {
    super.initState();
    _minutesController = TextEditingController(text: '$_defaultMinutes');
    unawaited(_load(catchUp: true));
  }

  @override
  void dispose() {
    _minutesController.dispose();
    super.dispose();
  }

  ListenPlanService get _service => ListenPlanService(
        widget.account,
        since: ref.read(timelineSinceProvider),
        globalSpeed: ref.read(playbackSpeedProvider),
      );

  Future<void> _load(
      {SavedListenPlan? selected,
      bool draft = false,
      bool catchUp = false,
      bool reloadSelected = false}) async {
    final generation = ++_loadGeneration;
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (reloadSelected) {
        selected = (await _store.list())
            .where((p) => p.id == _selected?.id)
            .firstOrNull;
        if (!mounted || generation != _loadGeneration) return;
        draft = _selectedDraft && selected?.draftIds != null;
      }
      if (catchUp) {
        // Don't commit today's draft using fallback speed or expiry on startup.
        if (ref.read(settingsProvider).isLoading) {
          await ref.read(settingsProvider.notifier).reload();
          if (!mounted || generation != _loadGeneration) return;
        }
        if (ref.read(settingsProvider).hasValue) {
          await generateDueListenPlans(widget.account,
              since: ref.read(timelineSinceProvider),
              globalSpeed: ref.read(playbackSpeedProvider));
          if (!mounted || generation != _loadGeneration) return;
        }
      }
      final plan = await _service.generate(selected?.minutes ?? _minutes,
          savedArticleIds: draft ? selected?.draftIds : selected?.articleIds);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _selected = selected;
        _selectedDraft = draft;
        _minutes = plan.availableMinutes;
        _minutesController.text = '$_minutes';
        _plan = plan;
        _draft = [...plan.episodes];
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _applyMinutes() {
    final text = ListenPlanText.of(context);
    if (_busy) return;
    final parsed = int.tryParse(_minutesController.text.trim());
    if (parsed == null || parsed < 1 || parsed > _maxMinutes) {
      ReederToast.show(context, text.invalidMinutes, isError: true);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _minutes = parsed);
    unawaited(_load());
  }

  void _reorder(int oldIndex, int newIndex) {
    if (_busy) return;
    setState(() {
      final item = _draft.removeAt(oldIndex);
      _draft.insert(newIndex > oldIndex ? newIndex - 1 : newIndex, item);
    });
    unawaited(_editDraft());
  }

  List<int> get _articleIds => [for (final item in _draft) item.articleId];

  Future<void> _saveAs(List<SavedListenPlan> plans) async {
    final text = ListenPlanText.of(context);
    var name = '';
    var time = '';
    String? error;
    final result = await ReederDialog.show<(String, int?)>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, update) {
        final theme = ReederTheme.of(context);
        return ReederDialog(
          title: '${text.saveAs} · ${text.mixDetails(_minutes, null)}',
          width: 340,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            ReederTextField(
                placeholder: text.planName,
                autofocus: true,
                onChanged: (value) => name = value.trim()),
            const SizedBox(height: 8),
            ReederTextField(
                placeholder: text.dailyTime,
                onChanged: (value) => time = value.trim()),
            const SizedBox(height: 8),
            Text(error ?? text.scheduleHint,
                style: theme.typography.caption.copyWith(
                    color: error == null
                        ? theme.secondaryTextColor
                        : theme.destructiveColor)),
          ]),
          actions: [
            ReederDialogAction(label: text.cancel),
            ReederDialogAction(
                label: text.save,
                isDefault: true,
                dismissOnTap: false,
                onPressed: () {
                  if (name.isEmpty || plans.any((plan) => plan.name == name)) {
                    update(() => error = text.invalidName);
                    return;
                  }
                  int? minute;
                  if (time.isNotEmpty) {
                    if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
                      update(() => error = text.invalidTime);
                      return;
                    }
                    minute = int.parse(time.substring(0, 2)) * 60 +
                        int.parse(time.substring(3));
                  }
                  Navigator.of(dialog).pop((name, minute));
                }),
          ],
        );
      }),
    );
    if (!mounted || result == null) return;
    try {
      final saved = await _store.save(result.$1, _minutes, _articleIds,
          minuteOfDay: result.$2);
      if (!mounted) return;
      setState(() {
        _selected = saved;
        _selectedDraft = false;
      });
    } catch (_) {
      if (mounted) ReederToast.show(context, text.saveFailed, isError: true);
    }
  }

  Future<void> _stale(SavedListenPlan plan) async {
    if (!mounted) return;
    final text = ListenPlanText.of(context);
    ReederToast.show(context, text.mixChanged, isError: true);
    if (_selected?.id == plan.id) await _load(reloadSelected: true);
  }

  Future<void> _editDraft() async {
    final selected = _selected;
    if (selected == null) return;
    setState(() => _busy = true);
    try {
      final updated =
          await _store.edit(selected, _articleIds, draft: _selectedDraft);
      if (mounted && _selected == selected) setState(() => _selected = updated);
    } on StaleListenPlan {
      await _stale(selected);
    } catch (_) {
      if (mounted) {
        ReederToast.show(context, ListenPlanText.of(context).saveFailed,
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(SavedListenPlan plan, bool draft) async {
    final text = ListenPlanText.of(context);
    final confirmed = await ReederDialog.show<bool>(
        context: context,
        builder: (_) => ReederDialog(
                title: draft ? text.deleteDraft : text.deleteMix,
                message: plan.name,
                actions: [
                  ReederDialogAction(label: text.cancel),
                  ReederDialogAction(
                      label: text.delete, value: true, isDestructive: true),
                ]));
    if (!mounted || confirmed != true) return;
    try {
      final remaining = await _store.delete(plan, draft: draft);
      if (mounted && _selected?.id == plan.id) {
        await _load(selected: _selectedDraft ? null : remaining);
      }
    } on StaleListenPlan {
      await _stale(plan);
    } catch (_) {
      if (mounted) ReederToast.show(context, text.saveFailed, isError: true);
    }
  }

  Future<void> _choose(List<SavedListenPlan> plans) async {
    final text = ListenPlanText.of(context);
    final choice = await ReederDialog.show<
        ({SavedListenPlan plan, bool draft, bool delete})>(
      context: context,
      builder: (dialog) {
        Widget tile(SavedListenPlan plan, bool draft) {
          void choose(bool delete) => Navigator.of(dialog)
              .pop((plan: plan, draft: draft, delete: delete));
          return ReederListTile(
            title: draft ? '${plan.name} · ${text.draft}' : plan.name,
            subtitle: draft
                ? [plan.lastRun, if (plan.edited) text.protected].join(' · ')
                : text.mixDetails(plan.minutes, plan.minuteOfDay),
            onTap: () => choose(false),
            trailing: ReederButton.icon(
                icon: const Icon(CupertinoIcons.trash),
                label: text.delete,
                onPressed: () => choose(true)),
          );
        }

        return ReederDialog(
            width: 360,
            title: text.saved,
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final plan in plans) ...[
                tile(plan, false),
                if (plan.draftIds != null) tile(plan, true),
              ],
            ]),
            actions: [ReederDialogAction(label: text.cancel)]);
      },
    );
    if (!mounted || choice == null) return;
    if (choice.delete) {
      await _delete(choice.plan, choice.draft);
    } else {
      await _load(selected: choice.plan, draft: choice.draft);
    }
  }

  Future<void> _openPlans({required bool save}) async {
    final text = ListenPlanText.of(context);
    try {
      final plans = await _store.list();
      if (!mounted) return;
      if (save) {
        await _saveAs(plans);
      } else if (plans.isEmpty) {
        ReederToast.show(context, text.noSaved);
      } else {
        await _choose(plans);
      }
    } catch (_) {
      if (mounted) ReederToast.show(context, text.loadFailed, isError: true);
    }
  }

  Widget _savedPlans(ListenPlanText text) {
    final ready = !_loading && !_busy && _error == null;
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          ReederButton.text(
              label: text.saved,
              onPressed: ready ? () => _openPlans(save: false) : null),
          Expanded(
              child: Text(
                  [
                    _selected?.name ?? '',
                    if (_selectedDraft)
                      _selected?.edited == true ? text.protected : text.draft
                  ].join(' · '),
                  style: ReederTheme.of(context).typography.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis)),
          ReederButton.text(
              label: text.saveAs,
              onPressed: ready ? () => _openPlans(save: true) : null),
        ]));
  }

  Future<void> _editPriorities() async {
    final plan = _plan;
    if (plan == null || plan.shows.isEmpty) return;
    final priorities = {
      ...await ListenPriorityStore.load(widget.account),
    };
    if (!mounted) return;
    final edited = await ReederDialog.show<Map<int, int>>(
        context: context,
        builder: (dialog) => StatefulBuilder(builder: (context, update) {
              final text = ListenPlanText.of(context);
              final theme = ReederTheme.of(context);
              return ReederDialog(
                width: 340,
                title: text.priority,
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          text.priorityHint,
                          style: theme.typography.caption
                              .copyWith(color: theme.secondaryTextColor),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 320),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: plan.shows.length,
                          itemBuilder: (context, index) {
                            final show = plan.shows[index];
                            return SettingsToggle(
                              title: show.title,
                              value: (priorities[show.feedId] ?? 0) > 0,
                              last: index == plan.shows.length - 1,
                              onChanged: (value) => update(() =>
                                  priorities[show.feedId] =
                                      value ? ListenPriorityStore.high : 0),
                            );
                          },
                        ),
                      ),
                    ]),
                actions: [
                  ReederDialogAction(label: text.cancel),
                  ReederDialogAction(
                      label: text.save, isDefault: true, value: priorities),
                ],
              );
            }));
    if (edited == null || !mounted) return;
    await ListenPriorityStore.save(widget.account, edited);
    if (!mounted) return;
    await _load();
  }

  Future<void> _confirm() async {
    if (_draft.isEmpty || _busy) return;
    if (ref.read(accountSwitchProvider) != widget.account) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _busy = true);
    try {
      await EpisodeQueue(widget.account)
          .appendAll([for (final episode in _draft) episode.articleId]);
      if (!mounted) return;
      ref.invalidate(episodeQueueProvider);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ReederToast.show(context, ListenPlanText.of(context).appendFailed,
          isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = ListenPlanText.of(context);
    final plan = _plan;
    final totalSeconds =
        _draft.fold<int>(0, (sum, episode) => sum + episode.listenSeconds);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.title,
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
        actions: [
          if (plan != null && plan.shows.isNotEmpty)
            ReederButton.icon(
                icon: const Icon(CupertinoIcons.star),
                label: text.priority,
                onPressed: _busy ? null : _editPriorities),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
          child: Row(children: [
            Expanded(
              child: ReederTextField(
                controller: _minutesController,
                placeholder: text.minutesHint,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _applyMinutes(),
              ),
            ),
            const SizedBox(width: 8),
            ReederButton.text(
                label: text.generate, onPressed: _busy ? null : _applyMinutes),
          ]),
        ),
        _savedPlans(text),
        if (!_loading && _error == null && _draft.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                text.summary(_draft.length, totalSeconds, _minutes),
                style: ReederTheme.of(context).typography.caption.copyWith(
                    color: ReederTheme.of(context).secondaryTextColor),
              ),
            ),
          ),
        Expanded(child: _body(text, plan)),
      ]),
      bottomBar: _draft.isNotEmpty && !_loading && _error == null
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: ReederButton.filled(
                  label: text.confirm(_draft.length),
                  onPressed: _busy ? null : _confirm,
                ),
              ),
            )
          : null,
    );
  }

  Widget _body(ListenPlanText text, ListenPlan? plan) {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text.loadFailed),
          const SizedBox(height: 8),
          ReederButton.text(label: text.retry, onPressed: _load),
        ]),
      );
    }
    if (plan == null || plan.candidateCount == 0) {
      return EmptyState(icon: '🎧', title: text.emptyCandidates);
    }
    if (_draft.isEmpty) {
      return EmptyState(
        icon: '🎧',
        title: _selected == null && plan.episodes.isEmpty
            ? text.noFit(_minutes)
            : text.emptyDraft,
        description:
            _selected == null && plan.episodes.isEmpty ? text.noFitHint : null,
      );
    }
    return ReorderableList(
      itemCount: _draft.length,
      onReorder: _reorder,
      itemBuilder: (context, index) {
        final episode = _draft[index];
        return ReederListTile(
          key: ValueKey(episode.articleId),
          title: episode.title,
          subtitle: text.episodeMeta(
              episode.feedTitle,
              episode.remainingSeconds,
              episode.speed,
              episode.listenSeconds,
              episode.priority > 0),
          leading: ReorderableDragStartListener(
            index: index,
            child: SizedBox.square(
              dimension: 44,
              child: Icon(CupertinoIcons.line_horizontal_3,
                  semanticLabel: text.reorder),
            ),
          ),
          trailing: ReederButton.icon(
            label: text.remove,
            icon: const Icon(CupertinoIcons.minus_circle),
            onPressed: () {
              if (_busy) return;
              setState(() => _draft.removeAt(index));
              unawaited(_editDraft());
            },
          ),
        );
      },
    );
  }
}
