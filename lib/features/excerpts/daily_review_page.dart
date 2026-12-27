import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/excerpt_review_service.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_switch.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'excerpt_strings.dart';
import 'excerpts.dart';

class DailyReviewPage extends ConsumerStatefulWidget {
  const DailyReviewPage({super.key});

  @override
  ConsumerState<DailyReviewPage> createState() => _DailyReviewPageState();
}

class _DailyReviewPageState extends ConsumerState<DailyReviewPage> {
  final revealed = <int>{};
  bool showNotes = false;
  bool _busy = false;

  Future<void> _review(ExcerptReviewCard card,
      {required bool remembered}) async {
    if (_busy) return;
    _busy = true;
    try {
      await reviewCard(card, remembered: remembered);
      if (!mounted) return;
      setState(() => revealed.remove(card.excerpt.id));
      ref.invalidate(dueReviewCardsProvider);
    } finally {
      _busy = false;
    }
  }

  Future<void> _removeCard(ExcerptReviewCard card) async {
    if (_busy || (ref.read(accountSwitchProvider) ?? 0) != card.excerpt.scope) {
      return;
    }
    _busy = true;
    try {
      final s = ExcerptStrings.of(context);
      await removeReviewCard(card.excerpt.scope, card.excerpt.id);
      if (!mounted) return;
      setState(() => revealed.remove(card.excerpt.id));
      ref.invalidate(dueReviewCardsProvider);
      ReederToast.show(context, s.reviewCardRemoved);
    } finally {
      _busy = false;
    }
  }

  Widget _reviewCard(BuildContext context, ExcerptReviewCard card,
      ExcerptStrings s, ReederThemeData theme, TextStyle detail) {
    final excerpt = card.excerpt;
    final open = revealed.contains(excerpt.id);
    final source =
        [excerpt.source, excerpt.title].where((v) => v.isNotEmpty).join(' · ');
    return Container(
      key: ValueKey('review-card-${excerpt.id}'),
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
      decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(color: theme.separatorColor, width: .5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (source.isNotEmpty) Text(source, style: detail),
        const SizedBox(height: 4),
        Text(card.prompt,
            style:
                theme.typography.body.copyWith(color: theme.primaryTextColor)),
        if (open) ...[
          const SizedBox(height: 6),
          Text(s.answer(card.answer),
              style: theme.typography.body.copyWith(color: theme.accentColor)),
          if (showNotes && excerpt.note.trim().isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(excerpt.note, style: detail)),
        ],
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (!open)
            ReederButton.text(
                label: s.showAnswer,
                onPressed: () => setState(() => revealed.add(excerpt.id)))
          else ...[
            ReederButton.text(
                label: s.reviewRemembered,
                onPressed: () => _review(card, remembered: true)),
            ReederButton.text(
                label: s.reviewAgain,
                onPressed: () => _review(card, remembered: false)),
          ],
          ReederButton.text(
              label: s.removeReviewCard, onPressed: () => _removeCard(card)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final s = ExcerptStrings.of(context);
    final theme = ReederTheme.of(context);
    final detail =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    ref.listen(accountSwitchProvider, (_, __) {
      setState(() {
        revealed.clear();
        showNotes = false;
      });
    });
    final cards =
        ref.watch(dueReviewCardsProvider(ref.watch(accountSwitchProvider)));
    final today =
        ref.watch(dailyReviewProvider(ref.watch(accountSwitchProvider)));
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.dailyReview,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: cards.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (_, __) => Center(child: Text(text.error)),
        data: (due) => today.when(
          loading: () => const Center(child: CupertinoActivityIndicator()),
          error: (_, __) => Center(child: Text(text.error)),
          data: (items) => due.isEmpty && items.isEmpty
              ? EmptyState(icon: '✦', title: text.dailyReviewEmpty)
              : ListView(
                  children: [
                    if (due.isNotEmpty) ...[
                      Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(s.dueReviewCards, style: detail)),
                      if (due.any((c) => c.excerpt.note.trim().isNotEmpty))
                        Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
                            child: Row(children: [
                              Expanded(
                                  child: Text(s.showPrivateNotesOnCards,
                                      style: detail)),
                              ReederSwitch(
                                  value: showNotes,
                                  onChanged: (v) =>
                                      setState(() => showNotes = v)),
                            ])),
                      for (final card in due)
                        _reviewCard(context, card, s, theme, detail),
                    ],
                    for (final item in items)
                      ReederListTile(
                        key: ValueKey(item.id),
                        title: item.title,
                        subtitle:
                            item.note.trim().isEmpty ? item.label : item.note,
                        onTap: () => context.push(
                          '/timeline/all/article/${item.articleId}',
                          extra: {
                            'excerptId': item.id,
                            'forceReader': item.reader
                          },
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
