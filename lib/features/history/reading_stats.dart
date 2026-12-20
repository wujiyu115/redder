import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_button.dart';

enum StatsPeriod { week, month, year }

// UTC calendar keys represent local dates, so a DST change never drops a day.
class ReadingPeriod {
  ReadingPeriod(
      this.unit, DateTime date, DateTime today, Map<DateTime, int> daily) {
    start = switch (unit) {
      StatsPeriod.week =>
        DateTime.utc(date.year, date.month, date.day - date.weekday + 1),
      StatsPeriod.month => DateTime.utc(date.year, date.month),
      StatsPeriod.year => DateTime.utc(date.year),
    };
    final end = shift(1);
    final days = end.difference(start).inDays;
    values = List.filled(unit == StatsPeriod.year ? 12 : days, 0);
    elapsed = (today.difference(start).inDays + 1).clamp(0, days);
    for (var i = 0; i < elapsed; i++) {
      final day = start.add(Duration(days: i));
      final ms = daily[day] ?? 0;
      values[unit == StatsPeriod.year ? day.month - 1 : i] += ms;
      total += ms;
      if (ms > 0) active++;
    }
  }

  final StatsPeriod unit;
  late final DateTime start;
  late final List<int> values;
  late final int elapsed;
  int active = 0, total = 0;
  int get average => elapsed == 0 ? 0 : total ~/ elapsed;
  DateTime shift(int count) => switch (unit) {
        StatsPeriod.week => start.add(Duration(days: 7 * count)),
        StatsPeriod.month => DateTime.utc(start.year, start.month + count),
        StatsPeriod.year => DateTime.utc(start.year + count),
      };
  DateTime bucket(int i) => unit == StatsPeriod.year
      ? DateTime.utc(start.year, i + 1)
      : start.add(Duration(days: i));
}

String _time(AppLocalizations t, int ms) {
  final d = Duration(milliseconds: ms);
  if (d.inHours > 0) return t.statsHours(d.inHours, d.inMinutes % 60);
  if (d.inMinutes > 0) return t.statsMinutes(d.inMinutes);
  return t.statsSeconds(ms > 0 && ms < 1000 ? '<1' : d.inSeconds);
}

class ReadingStats extends StatefulWidget {
  const ReadingStats(
      {super.key, required this.today, required this.daily, this.footer});
  final DateTime today;
  final Map<DateTime, int> daily;
  final Widget? footer;

  @override
  State<ReadingStats> createState() => _ReadingStatsState();
}

class _ReadingStatsState extends State<ReadingStats> {
  late final today =
      DateTime.utc(widget.today.year, widget.today.month, widget.today.day);
  late DateTime date = today;
  late int year = today.year;
  StatsPeriod unit = StatsPeriod.week;
  int? selected;
  DateTime? day;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final t = AppLocalizations.of(context)!;
    final locale = t.localeName;
    final caption =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    final period = ReadingPeriod(unit, date, today, widget.daily);
    final first =
        widget.daily.keys.fold(today, (a, b) => a.isBefore(b) ? a : b);
    final title = switch (unit) {
      StatsPeriod.week =>
        '${DateFormat.yMd(locale).format(period.start)} – ${DateFormat.Md(locale).format(period.bucket(6))}',
      StatsPeriod.month => DateFormat.yMMM(locale).format(period.start),
      StatsPeriod.year => DateFormat.y(locale).format(period.start),
    };
    Widget navigation(
            String title, bool prev, bool next, ValueChanged<int> move) =>
        Row(children: [
          Expanded(child: Text(title, style: theme.typography.listTitle)),
          for (final i in [-1, 1])
            ReederButton.icon(
                label: i < 0 ? t.statsPrevious : t.statsNext,
                disabled: !(i < 0 ? prev : next),
                icon: Icon(
                    i < 0
                        ? CupertinoIcons.chevron_left
                        : CupertinoIcons.chevron_right,
                    size: 17),
                onPressed: () => move(i)),
        ]);
    Widget card(List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: BoxDecoration(
            color: theme.cardBackgroundColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.separatorColor, width: .5)),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children));
    final peak = period.values.fold(1, (a, b) => a > b ? a : b);
    final picked = selected;
    final labels = DateFormat.E(locale);
    final bucketFormat = unit == StatsPeriod.year
        ? DateFormat.yMMM(locale)
        : DateFormat.yMd(locale);
    String description(int i) =>
        '${bucketFormat.format(period.bucket(i))}  ·  ${_time(t, period.values[i])}';
    Widget bar(int i) {
      final value = period.values[i];
      final enabled = !period.bucket(i).isAfter(today);
      final column = Container(
        height: value == 0 ? 2 : 4 + 108 * value / peak,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          color: value == 0 && picked != i
              ? theme.separatorColor
              : theme.accentColor
                  .withValues(alpha: picked == null || picked == i ? 1 : .32),
        ),
      );
      return Semantics(
        label: description(i),
        button: true,
        enabled: enabled,
        selected: picked == i,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () => setState(() => selected = picked == i ? null : i)
              : null,
          child: ExcludeSemantics(
              child: Column(children: [
            SizedBox(
                height: 112,
                child: Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                        widthFactor: unit == StatsPeriod.week ? .62 : .72,
                        child: column))),
            const SizedBox(height: 6),
            if (unit != StatsPeriod.month)
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                      unit == StatsPeriod.week
                          ? labels.format(period.bucket(i))
                          : '${i + 1}',
                      style: caption)),
          ])),
        ),
      );
    }

    final levels = [
      theme.separatorColor.withValues(alpha: .35),
      for (final a in [.25, .48, .72, 1.0])
        theme.accentColor.withValues(alpha: a)
    ];
    return ListView(padding: const EdgeInsets.all(16), children: [
      CupertinoSlidingSegmentedControl<StatsPeriod>(
          groupValue: unit,
          children: {
            StatsPeriod.week: Text(t.statsWeek),
            StatsPeriod.month: Text(t.statsMonth),
            StatsPeriod.year: Text(t.statsYear)
          },
          onValueChanged: (value) {
            if (value == null) return;
            setState(() {
              unit = value;
              selected = null;
            });
          }),
      const SizedBox(height: 14),
      card([
        navigation(title, first.isBefore(period.start),
            !period.shift(1).isAfter(today), (i) {
          setState(() {
            final next = unit == StatsPeriod.week
                ? date.add(Duration(days: 7 * i))
                : period.shift(i);
            date = next.isAfter(today) ? today : next;
            selected = null;
          });
        }),
        Text(_time(t, period.total), style: theme.typography.largeTitle),
        const SizedBox(height: 4),
        Text(
            '${t.statsAverage(_time(t, period.average))}  ·  ${t.statsActiveDays(period.active)}',
            style: caption),
        const SizedBox(height: 18),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < period.values.length; i++)
            Expanded(child: bar(i)),
        ]),
        if (unit == StatsPeriod.month)
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (final n in [1, 8, 15, 22, period.values.length])
              Text('$n', style: caption)
          ]),
        if (picked != null)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child:
                  Text(description(picked), style: theme.typography.summary)),
      ]),
      const SizedBox(height: 18),
      card([
        navigation(
            '${t.statsActivity}  $year',
            year > first.year,
            year < today.year,
            (i) => setState(() {
                  year += i;
                  day = null;
                })),
        for (final month in [1, 7]) ...[
          const SizedBox(height: 8),
          Row(children: [
            for (var i = month; i < month + 6; i++)
              Expanded(
                  child: Text(
                      DateFormat.MMM(locale).format(DateTime.utc(year, i)),
                      style: caption))
          ]),
          const SizedBox(height: 5),
          _Calendar(
              start: DateTime.utc(year, month),
              daily: widget.daily,
              today: today,
              selected: day ?? today,
              levels: levels,
              onSelect: (value) => setState(() => day = value)),
        ],
        const SizedBox(height: 12),
        Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (day != null)
                Text(
                    '${DateFormat.Md(locale).format(day!)}  ·  ${_time(t, widget.daily[day] ?? 0)}',
                    style: caption),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Text(t.statsLess, style: caption),
                for (final color in levels)
                  Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      color: color),
                Text(t.statsMore, style: caption)
              ])
            ]),
      ]),
      const SizedBox(height: 14),
      Text(t.statsHint, style: caption),
      if (widget.footer != null) ...[
        const SizedBox(height: 18),
        widget.footer!,
      ],
    ]);
  }
}

class _Calendar extends StatelessWidget {
  const _Calendar(
      {required this.start,
      required this.daily,
      required this.today,
      required this.selected,
      required this.levels,
      required this.onSelect});
  final DateTime start, today, selected;
  final Map<DateTime, int> daily;
  final List<Color> levels;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final end = DateTime.utc(start.year, start.month + 6);
    final monday = start.subtract(Duration(days: start.weekday - 1));
    final columns = (end.difference(monday).inDays + 6) ~/ 7;
    final cells = <Color?>[];
    for (var i = 0; i < columns * 7; i++) {
      final date = monday.add(Duration(days: i));
      final ms = daily[date] ?? 0;
      final level = switch (ms) {
        0 => 0,
        < 300000 => 1,
        < 900000 => 2,
        < 1800000 => 3,
        _ => 4
      };
      cells.add(
          date.isBefore(start) || !date.isBefore(end) ? null : levels[level]);
    }
    return LayoutBuilder(builder: (context, box) {
      final cell = box.maxWidth / columns;
      return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (tap) {
            final pos = tap.localPosition;
            final index = (pos.dx ~/ cell) * 7 + pos.dy ~/ cell;
            if (index >= 0 &&
                index < cells.length &&
                cells[index] != null &&
                index <= today.difference(monday).inDays) {
              onSelect(monday.add(Duration(days: index)));
            }
          },
          child: CustomPaint(
              size: Size(box.maxWidth, cell * 7),
              painter: _Days(cells, cell, selected.difference(monday).inDays,
                  ReederTheme.of(context).primaryTextColor)));
    });
  }
}

class _Days extends CustomPainter {
  _Days(this.cells, this.size, this.selected, this.outline);
  final int selected;
  final Color outline;
  final List<Color?> cells;
  final double size;
  @override
  void paint(Canvas canvas, Size bounds) {
    final paint = Paint();
    for (var i = 0; i < cells.length; i++) {
      final color = cells[i];
      if (color == null) continue;
      final rect =
          Rect.fromLTWH(i ~/ 7 * size, i % 7 * size, size, size).deflate(1);
      final square = RRect.fromRectAndRadius(rect, const Radius.circular(2));
      canvas.drawRRect(square, paint..color = color);
      if (selected == i) {
        canvas.drawRRect(
            square,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = outline
              ..strokeWidth = 1.5);
      }
    }
  }

  @override
  bool shouldRepaint(_Days oldDelegate) => true;
}
