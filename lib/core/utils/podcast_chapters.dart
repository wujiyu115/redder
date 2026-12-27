import 'dart:convert';

import '../extensions/string_ext.dart';
import '../../data/services/podcast_service.dart';

/// A chapter line found in a show-notes block, kept private to the parser.
class _ChapterLine {
  const _ChapterLine(this.start, this.title);

  final Duration start;
  final String title;
}

/// Leading timestamp of a chapter line: `00:00`, `1:02:03`, `[00:00]`,
/// optionally followed by a separator (`-`, `–`, `—`, `:`) before the title.
final RegExp _chapterTimestamp = RegExp(
  r'^\s*\[?(\d{1,3}):([0-5]\d)(?::([0-5]\d))?\]?\s*(?:[-–—:|]\s*)?(.*)$',
);

/// Splits HTML show notes into plain-text lines, one per `<br>`, `</p>`, `<li>`
/// or newline. Podcast notes commonly put each chapter on its own line.
final RegExp _lineBreak = RegExp(
  r'<br\s*/?>|</p>|</li>|</div>|\r?\n',
  caseSensitive: false,
);

/// Parses a Podcasting 2.0 `podcast:chapters` JSON document.
///
/// The document is `{ "chapters": [{ "startTime": seconds, ... }] }`.
/// Missing end times are filled from the next chapter's start time, matching
/// the show-notes parser. Invalid or duplicate entries are ignored; an empty
/// result lets callers fall back to show notes.
List<PodcastChapter> chaptersFromJson(String? raw) {
  if (raw == null) return const [];
  final text = raw.trim();
  if (text.isEmpty || !(text.startsWith('{') || text.startsWith('['))) {
    return const [];
  }

  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const [];
  }
  final list = decoded is Map
      ? decoded['chapters']
      : decoded is List
          ? decoded
          : null;
  if (list is! List) return const [];

  final found = <_JsonChapter>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final start = _durationSeconds(entry['startTime']);
    if (start == null || start.isNegative) continue;
    final title =
        entry['title'] is String ? (entry['title'] as String).trim() : '';
    final image =
        entry['img'] is String && (entry['img'] as String).trim().isNotEmpty
            ? (entry['img'] as String).trim()
            : null;
    found.add(_JsonChapter(
      start: start,
      end: _durationSeconds(entry['endTime']),
      title: title.isEmpty ? _formatTimestamp(start) : title,
      imageUrl: image,
    ));
  }
  if (found.isEmpty) return const [];

  found.sort((a, b) => a.start.compareTo(b.start));
  final ascending = <_JsonChapter>[];
  for (final chapter in found) {
    if (ascending.isEmpty || chapter.start > ascending.last.start) {
      ascending.add(chapter);
    }
  }

  return [
    for (var i = 0; i < ascending.length; i++)
      PodcastChapter(
        title: ascending[i].title,
        startTime: ascending[i].start,
        endTime: _chapterEnd(ascending[i],
            i + 1 < ascending.length ? ascending[i + 1].start : null),
        imageUrl: ascending[i].imageUrl,
      ),
  ];
}

/// Returns structured `podcast:chapters` metadata when present, otherwise
/// falls back to the existing show-notes timestamp parser.
List<PodcastChapter> chaptersFromEpisode(
  String? content, {
  String? summary,
  String? metadata,
}) {
  for (final candidate in [metadata, content, summary]) {
    final chapters = chaptersFromJson(candidate);
    if (chapters.isNotEmpty) return chapters;
  }
  final notes = chaptersFromShowNotes(content);
  return notes.isNotEmpty ? notes : chaptersFromShowNotes(summary);
}

class _JsonChapter {
  const _JsonChapter({
    required this.start,
    this.end,
    required this.title,
    this.imageUrl,
  });

  final Duration start;
  final Duration? end;
  final String title;
  final String? imageUrl;
}

Duration? _chapterEnd(_JsonChapter chapter, Duration? nextStart) {
  final end = chapter.end;
  if (end != null && end > chapter.start) return end;
  if (nextStart != null && nextStart > chapter.start) return nextStart;
  return null;
}

Duration? _durationSeconds(dynamic value) {
  final seconds = value is String ? num.tryParse(value.trim()) : value;
  // Reject overflow before converting untrusted seconds to microseconds.
  if (seconds is! num ||
      !seconds.isFinite ||
      seconds < 0 ||
      seconds > 9223372036854) {
    return null;
  }
  return Duration(milliseconds: (seconds * 1000).round());
}

/// Extracts chapter markers from podcast show notes.
///
/// Returns an empty list unless at least two well-formed, strictly increasing
/// timestamps are found — a lone coincidence ("recorded at 12:30") is not a
/// chapter list.
List<PodcastChapter> chaptersFromShowNotes(String? html) {
  if (html == null || html.trim().isEmpty) return const [];

  final found = <_ChapterLine>[];
  for (final rawLine in html.split(_lineBreak)) {
    final line = rawLine.plainText;
    if (line.isEmpty) continue;

    final match = _chapterTimestamp.firstMatch(line);
    if (match == null) continue;

    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    final third = match.group(3);
    // Two components are mm:ss, three are hh:mm:ss.
    final start = third == null
        ? Duration(minutes: first, seconds: second)
        : Duration(hours: first, minutes: second, seconds: int.parse(third));

    found.add(_ChapterLine(start, match.group(4)!.trim()));
  }

  if (found.length < 2) return const [];

  // Keep only a strictly increasing run: show notes often repeat the current
  // playback time in ad/segment blurbs, which would otherwise break seeking.
  final ascending = <_ChapterLine>[];
  for (final chapter in found) {
    if (ascending.isEmpty || chapter.start > ascending.last.start) {
      ascending.add(chapter);
    }
  }
  if (ascending.length < 2) return const [];

  return [
    for (var i = 0; i < ascending.length; i++)
      PodcastChapter(
        title: ascending[i].title.isEmpty
            ? _formatTimestamp(ascending[i].start)
            : ascending[i].title,
        startTime: ascending[i].start,
        // The next chapter starts where this one ends; the last one is
        // open-ended (the player clamps to the media duration).
        endTime: i + 1 < ascending.length ? ascending[i + 1].start : null,
      ),
  ];
}

String _formatTimestamp(Duration d) {
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (d.inHours > 0) return '${d.inHours}:$minutes:$seconds';
  return '$minutes:$seconds';
}
