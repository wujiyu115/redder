import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;

import '../../core/database/app_database.dart';
import '../../core/network/dio_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../excerpts/excerpt_strings.dart';
import '../excerpts/excerpts.dart';
import 'podcast_controller.dart';
import 'transcript_excerpt.dart';

typedef TranscriptCue = ({Duration? start, Duration? end, String text});

List<TranscriptCue> parseTranscript(String raw) {
  final source = raw
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  if (source.isEmpty ||
      RegExp(r'^<(?:!doctype|html|head|body|\?xml)\b', caseSensitive: false)
          .hasMatch(source)) {
    return [];
  }
  if (!source.startsWith('WEBVTT') && !source.contains('-->')) {
    return [
      for (final line in source.split('\n'))
        if (line.trim().isNotEmpty) (start: null, end: null, text: line.trim())
    ];
  }
  final time = RegExp(r'^(?:(\d+):)?([0-5]\d):([0-5]\d)[.,](\d{3})$');
  Duration? parseTime(String value) {
    final m = time.firstMatch(value);
    if (m == null) return null;
    final hours = int.tryParse(m[1] ?? '0');
    if (hours == null || hours > 999) return null;
    return Duration(
        hours: hours,
        minutes: int.parse(m[2]!),
        seconds: int.parse(m[3]!),
        milliseconds: int.parse(m[4]!));
  }

  final cues = <TranscriptCue>[];
  for (final block in source.split(RegExp(r'\n[ \t]*\n'))) {
    final lines = block.trim().split('\n');
    if (lines.first.startsWith('NOTE')) continue;
    final index = lines.indexWhere((l) => l.contains('-->'));
    if (index < 0 || index >= lines.length - 1) continue;
    final times = lines[index].split('-->');
    if (times.length != 2) continue;
    final start = parseTime(times.first.trim());
    final end = parseTime(times.last.trim().split(RegExp(r'\s+')).first);
    if (start == null || end == null || end <= start) continue;
    final text =
        html.parseFragment(lines.skip(index + 1).join('\n')).text?.trim() ?? '';
    if (text.isNotEmpty) cues.add((start: start, end: end, text: text));
  }
  return cues;
}

final _transcriptProvider = FutureProvider.autoDispose
    .family<List<TranscriptCue>, String>((ref, url) async {
  final uri = Uri.parse(url);
  if (uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !(uri.isScheme('https') || uri.isScheme('http'))) {
    return [];
  }
  return parseTranscript(await DioClient.instance.getString(url));
});

class TranscriptView extends ConsumerStatefulWidget {
  const TranscriptView({super.key, required this.item, this.feedTitle});
  final FeedItem item;
  final String? feedTitle;
  @override
  ConsumerState<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends ConsumerState<TranscriptView> {
  String query = '';
  bool selecting = false;
  TranscriptRangeSelection selection = TranscriptRangeSelection.empty;

  void _toggleSelecting(List<TranscriptCue> cues) {
    final s = ExcerptStrings.of(context);
    if (!cues.any((cue) => cue.start != null)) {
      ReederToast.show(context, s.rangeUnavailable);
      return;
    }
    setState(() {
      selecting = !selecting;
      selection = TranscriptRangeSelection.empty;
    });
  }

  Future<void> _saveRange(List<TranscriptCue> cues) async {
    final t = AppLocalizations.of(context)!;
    final s = ExcerptStrings.of(context);
    final payload = transcriptRangePayload(cues, selection);
    if (payload == null) return;
    final item = widget.item;
    if (ref.read(accountSwitchProvider) != item.accountId) {
      ReederToast.show(context, t.errorWithMessage(s.rangeUnavailable),
          isError: true);
      return;
    }
    final start = Duration(seconds: payload.startSecond);
    final chapter = chaptersFromEpisode(item.content, summary: item.summary)
            .where((c) =>
                c.startTime <= start && (c.endTime == null || start < c.endTime!))
            .lastOrNull
            ?.title ??
        '';
    try {
      await saveRangeExcerpt(item, payload.quote, payload.startSecond,
          payload.endSecond, chapter);
      if (!mounted || ref.read(accountSwitchProvider) != item.accountId) {
        return;
      }
      ref.invalidate(excerptsProvider);
      setState(() {
        selecting = false;
        selection = TranscriptRangeSelection.empty;
      });
      ReederToast.show(context, s.rangeSaved);
    } catch (e) {
      if (mounted) {
        ReederToast.show(context, t.errorWithMessage(e.toString()),
            isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final s = ExcerptStrings.of(context);
    final theme = ReederTheme.of(context);
    final item = widget.item;
    final data = ref.watch(_transcriptProvider(item.transcriptUrl!));
    return ReederDialog(
        width: 540,
        title: t.transcript,
        content: SizedBox(
            width: double.maxFinite,
            height: MediaQuery.sizeOf(context).height * .55,
            child: data.when(
                loading: () =>
                    const Center(child: CupertinoActivityIndicator()),
                error: (_, __) => Center(child: Text(t.noTranscript)),
                data: (all) {
                  if (all.isEmpty) return Center(child: Text(t.noTranscript));
                  final cues = query.isEmpty
                      ? all
                      : all
                          .where((c) => c.text.toLowerCase().contains(query))
                          .toList();
                  return Column(children: [
                    Row(children: [
                      Expanded(
                          child: CupertinoSearchTextField(
                              placeholder: t.search,
                              onChanged: (value) => setState(() {
                                    query = value.trim().toLowerCase();
                                    selecting = false;
                                    selection = TranscriptRangeSelection.empty;
                                  }))),
                      ReederButton.text(
                          label: selecting ? t.cancel : s.selectRange,
                          onPressed: () => _toggleSelecting(cues))
                    ]),
                    if (selecting)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    selection.pickingEnd
                                        ? s.rangePickEnd
                                        : s.rangeHint,
                                    style: theme.typography.caption.copyWith(
                                        color: theme.secondaryTextColor)),
                                const SizedBox(height: 4),
                                ReederButton.filled(
                                    label: s.saveRange,
                                    disabled: !selection.hasRange,
                                    onPressed: () => _saveRange(cues))
                              ])),
                    Expanded(
                        child: cues.isEmpty
                            ? Center(child: Text(t.noResultsFound))
                            : ListView.builder(
                                itemCount: cues.length,
                                itemBuilder: (_, i) {
                                  final cue = cues[i];
                                  if (cue.start == null) {
                                    return Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Text(cue.text));
                                  }
                                  final inRange =
                                      selecting && selection.contains(i);
                                  return Consumer(builder: (_, ref, __) {
                                    final current = ref.watch(
                                        podcastControllerProvider.select((s) =>
                                            s.audioUrl == item.audioUrl &&
                                            s.isActive &&
                                            s.position >= cue.start! &&
                                            s.position < cue.end!));
                                    final highlighted =
                                        selecting ? inRange : current;
                                    return Semantics(
                                        selected: highlighted,
                                        child: CupertinoButton(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 10),
                                            alignment: Alignment.centerLeft,
                                            onPressed: selecting
                                                ? () => setState(() =>
                                                    selection =
                                                        selection.tap(i))
                                                : () => ref
                                                    .read(podcastControllerProvider
                                                        .notifier)
                                                    .playEpisode(
                                                        episode: item,
                                                        feedTitle:
                                                            widget.feedTitle,
                                                        startPosition:
                                                            cue.start,
                                                        chapters:
                                                            chaptersFromEpisode(
                                                                item.content,
                                                                summary:
                                                                    item.summary)),
                                            child: Text(
                                                '${inRange ? '● ' : ''}${DateFormatter.duration(cue.start!.inSeconds)}  ${cue.text}',
                                                style: theme.typography.body
                                                    .copyWith(
                                                        color: highlighted
                                                            ? theme.accentColor
                                                            : theme
                                                                .primaryTextColor,
                                                        fontWeight: highlighted
                                                            ? FontWeight.w600
                                                            : FontWeight.w400))));
                                  });
                                }))
                  ]);
                })),
        actions: [ReederDialogAction(label: t.ok)]);
  }
}
