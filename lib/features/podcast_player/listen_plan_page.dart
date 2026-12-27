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
import 'listen_plan_strings.dart';

/// Preview and edit a time-based listening plan before appending it.
///
/// Loading and editing stay local to the preview draft; only confirming
/// appends the selected episodes to the manual queue.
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
  int _minutes = _defaultMinutes;
  bool _loading = true;
  bool _appending = false;
  Object? _error;
  int _loadGeneration = 0;
  ListenPlan? _plan;
  List<ListenPlanEpisode> _draft = [];

  @override
  void initState() {
    super.initState();
    _minutesController = TextEditingController(text: '$_defaultMinutes');
    unawaited(_load());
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

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final plan = await _service.generate(_minutes);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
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
    setState(() {
      final item = _draft.removeAt(oldIndex);
      _draft.insert(newIndex > oldIndex ? newIndex - 1 : newIndex, item);
    });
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
                          style: theme.typography.caption.copyWith(
                              color: theme.secondaryTextColor),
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
                              value:
                                  (priorities[show.feedId] ?? 0) > 0,
                              last: index == plan.shows.length - 1,
                              onChanged: (value) => update(() => priorities[
                                  show.feedId] = value
                                  ? ListenPriorityStore.high
                                  : 0),
                            );
                          },
                        ),
                      ),
                    ]),
                actions: [
                  ReederDialogAction(label: text.cancel),
                  ReederDialogAction(
                      label: text.save,
                      isDefault: true,
                      value: priorities),
                ],
              );
            }));
    if (edited == null || !mounted) return;
    await ListenPriorityStore.save(widget.account, edited);
    if (!mounted) return;
    await _load();
  }

  Future<void> _confirm() async {
    if (_draft.isEmpty || _appending) return;
    if (ref.read(accountSwitchProvider) != widget.account) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _appending = true);
    try {
      await EpisodeQueue(widget.account)
          .appendAll([for (final episode in _draft) episode.articleId]);
      if (!mounted) return;
      ref.invalidate(episodeQueueProvider);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _appending = false);
      ReederToast.show(context, ListenPlanText.of(context).appendFailed,
          isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = ListenPlanText.of(context);
    final plan = _plan;
    final totalSeconds = _draft.fold<int>(
        0, (sum, episode) => sum + episode.listenSeconds);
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
                onPressed: _editPriorities),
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
            ReederButton.text(label: text.generate, onPressed: _applyMinutes),
          ]),
        ),
        if (!_loading && _error == null && _draft.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                text.summary(_draft.length, totalSeconds, _minutes),
                style: ReederTheme.of(context)
                    .typography
                    .caption
                    .copyWith(color: ReederTheme.of(context).secondaryTextColor),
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
                  onPressed: _appending ? null : _confirm,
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
        title: plan.episodes.isEmpty ? text.noFit(_minutes) : text.emptyDraft,
        description: plan.episodes.isEmpty ? text.noFitHint : null,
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
              if (_appending) return;
              setState(() => _draft.removeAt(index));
            },
          ),
        );
      },
    );
  }
}
