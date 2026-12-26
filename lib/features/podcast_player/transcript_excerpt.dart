/// Selection state for a contiguous range of transcript cues.
///
/// First tap anchors the start, second tap closes the range (swapping when the
/// second tap is earlier), and any later tap starts a new range.
class TranscriptRangeSelection {
  const TranscriptRangeSelection({
    this.start,
    this.end,
    this.pickingEnd = false,
  });

  static const empty = TranscriptRangeSelection();

  final int? start;
  final int? end;
  final bool pickingEnd;

  bool get hasRange => start != null && end != null;

  bool contains(int index) =>
      hasRange && index >= start! && index <= end!;

  TranscriptRangeSelection tap(int index) {
    if (index < 0) return this;
    if (!pickingEnd || start == null) {
      return TranscriptRangeSelection(
          start: index, end: index, pickingEnd: true);
    }
    final anchor = start!;
    if (index >= anchor) {
      return TranscriptRangeSelection(
          start: anchor, end: index, pickingEnd: false);
    }
    return TranscriptRangeSelection(
        start: index, end: anchor, pickingEnd: false);
  }
}

/// Builds the saved excerpt payload for a selected cue range, or null when the
/// range has no usable timed text.
({String quote, int startSecond, int endSecond})? transcriptRangePayload(
  List<({Duration? start, Duration? end, String text})> cues,
  TranscriptRangeSelection selection,
) {
  final start = selection.start;
  final end = selection.end;
  if (start == null ||
      end == null ||
      start < 0 ||
      end < start ||
      end >= cues.length) {
    return null;
  }
  final first = cues[start];
  final last = cues[end];
  if (first.start == null || last.start == null) return null;
  final quote = cues
      .sublist(start, end + 1)
      .map((cue) => cue.text.trim())
      .where((text) => text.isNotEmpty)
      .join('\n');
  if (quote.isEmpty) return null;
  final startSecond = first.start!.inSeconds;
  final lastSecond = (last.end ?? last.start!).inSeconds;
  return (
    quote: quote,
    startSecond: startSecond,
    endSecond: lastSecond > startSecond ? lastSecond : startSecond + 1,
  );
}
