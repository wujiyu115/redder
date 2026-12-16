import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;

import '../../core/database/app_database.dart';
import '../../core/network/dio_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/podcast_chapters.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_dialog.dart';
import 'podcast_controller.dart';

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
  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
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
                    CupertinoSearchTextField(
                        placeholder: t.search,
                        onChanged: (s) =>
                            setState(() => query = s.trim().toLowerCase())),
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
                                  return Consumer(builder: (_, ref, __) {
                                    final current = ref.watch(
                                        podcastControllerProvider.select((s) =>
                                            s.audioUrl == item.audioUrl &&
                                            s.isActive &&
                                            s.position >= cue.start! &&
                                            s.position < cue.end!));
                                    return Semantics(
                                        selected: current,
                                        child: CupertinoButton(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 10),
                                            alignment: Alignment.centerLeft,
                                            onPressed: () => ref.read(podcastControllerProvider.notifier).playEpisode(
                                                episode: item,
                                                feedTitle: widget.feedTitle,
                                                startPosition: cue.start,
                                                chapters: chaptersFromShowNotes(
                                                    item.content ??
                                                        item.summary)),
                                            child: Text('${DateFormatter.duration(cue.start!.inSeconds)}  ${cue.text}',
                                                style: theme.typography.body.copyWith(
                                                    color: current
                                                        ? theme.accentColor
                                                        : theme
                                                            .primaryTextColor,
                                                    fontWeight: current
                                                        ? FontWeight.w600
                                                        : FontWeight.w400))));
                                  });
                                }))
                  ]);
                })),
        actions: [ReederDialogAction(label: t.ok)]);
  }
}
