import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/app_settings_helpers.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/providers/settings_provider.dart';
import '../../../shared/widgets/reeder_slider.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../reading_layout.dart';

Future<void> showReadingLayout(BuildContext context, WidgetRef ref,
    {ValueChanged<ReadingLayout?>? onPreview}) async {
  final original = ref.read(readingLayoutProvider);
  var draft = original;
  final app = ReederTheme.of(context);
  try {
    await showCupertinoModalPopup<void>(
      context: context,
      barrierColor: const Color(0x10000000),
      semanticsDismissible: true,
      builder: (_) => _LayoutPanel(
          initial: original,
          app: app,
          onChanged: (value) {
            draft = value;
            if (context.mounted) onPreview?.call(value);
          }),
    );
    if (draft == original || !context.mounted) return;
    await ref.read(settingsProvider.notifier).saveReadingLayout(draft.save());
  } catch (_) {
    if (context.mounted) {
      ReederToast.show(context, AppLocalizations.of(context)!.layoutFailed);
    }
  } finally {
    if (context.mounted) onPreview?.call(null);
  }
}

class _LayoutPanel extends StatefulWidget {
  const _LayoutPanel(
      {required this.initial, required this.app, required this.onChanged});
  final ReadingLayout initial;
  final ReederThemeData app;
  final ValueChanged<ReadingLayout> onChanged;
  @override
  State<_LayoutPanel> createState() => _LayoutPanelState();
}

class _LayoutPanelState extends State<_LayoutPanel> {
  late ReadingLayout layout = widget.initial;
  bool more = false;
  void update(ReadingLayout next) {
    setState(() => layout = next);
    widget.onChanged(next);
  }

  Widget slider(
      LayoutOption option, String label, String Function(int) format) {
    final value = layout[option];
    return Row(children: [
      Expanded(flex: 3, child: Text(label)),
      Expanded(
          flex: 5,
          child: Semantics(
              label: label,
              value: format(value),
              child: ReederSlider(
                min: option.min.toDouble(),
                max: option.max.toDouble(),
                value: value.toDouble(),
                divisions:
                    option == LayoutOption.width ? 66 : option.max - option.min,
                onChanged: (v) {
                  if (v.round() != value) {
                    update(layout.change(option: option, value: v.round()));
                  }
                },
              ))),
      SizedBox(width: 56, child: Text(format(value), textAlign: TextAlign.end)),
    ]);
  }

  Widget toggle(LayoutOption option, String label) => Row(children: [
        Expanded(child: Text(label)),
        Semantics(
            label: label,
            child: CupertinoSwitch(
                value: layout.enabled(option),
                onChanged: (v) =>
                    update(layout.change(option: option, value: v ? 1 : 0))))
      ]);

  Widget paperButton(ReadingPaper paper, String label, ReederThemeData theme) {
    final selected = layout.paper == paper;
    final preview = layout.change(paper: paper).theme(widget.app);
    return Semantics(
      label: label,
      selected: selected,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => update(layout.change(paper: paper)),
        child: Container(
          margin: const EdgeInsets.all(5),
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: preview.backgroundColor,
            shape: BoxShape.circle,
            border: Border.all(
                color: selected ? theme.accentColor : theme.separatorColor,
                width: selected ? 2.5 : 1),
          ),
          child: paper == ReadingPaper.automatic
              ? Icon(CupertinoIcons.circle_lefthalf_fill,
                  size: 18, color: preview.primaryTextColor)
              : null,
        ),
      ),
    );
  }

  Widget choices<T extends Enum>(
      List<T> options, String labels, T current, ValueChanged<T> select) {
    final text = labels.split('|');
    return CupertinoSlidingSegmentedControl<T>(
        groupValue: current,
        children: {
          for (final option in options)
            option: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(text[option.index], textAlign: TextAlign.center))
        },
        onValueChanged: (v) {
          if (v != null) select(v);
        });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = layout.theme(widget.app);
    final papers = l.layoutPapers.split('|');
    return ReederTheme(
        data: theme,
        child: CupertinoTheme(
            data: CupertinoThemeData(
                brightness: theme.isDark ? Brightness.dark : Brightness.light,
                primaryColor: theme.accentColor),
            child: Container(
                height: MediaQuery.sizeOf(context).height * .56,
                decoration: BoxDecoration(
                    color: theme.backgroundColor,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(20)),
                    boxShadow: const [
                      BoxShadow(blurRadius: 16, color: Color(0x30000000))
                    ]),
                child: SafeArea(
                    top: false,
                    child: DefaultTextStyle(
                        style: theme.typography.body.copyWith(
                            fontSize: 15, color: theme.primaryTextColor),
                        child: Column(children: [
                          Padding(
                              padding: const EdgeInsetsDirectional.only(
                                  start: 20, end: 6),
                              child: Row(children: [
                                Expanded(
                                    child: Text(l.readingLayout,
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 17,
                                            color: theme.primaryTextColor))),
                                CupertinoButton(
                                    onPressed: () => Navigator.pop(context),
                                    child: Text(l.layoutDone)),
                              ])),
                          Expanded(
                              child: ListView(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 0, 20, 12),
                                  children: [
                                choices(
                                    ReadingPreset.values,
                                    l.layoutPresets,
                                    layout.preset,
                                    (v) => update(layout.change(preset: v))),
                                const SizedBox(height: 10),
                                Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    children: [
                                      for (final paper in ReadingPaper.values)
                                        paperButton(
                                            paper, papers[paper.index], theme),
                                    ]),
                                Text(papers[layout.paper.index],
                                    textAlign: TextAlign.center,
                                    style: theme.typography.caption),
                                slider(
                                    LayoutOption.size,
                                    l.fontSize,
                                    (i) =>
                                        '${AppSettingsHelpers.sizes[i].toInt()} pt'),
                                slider(LayoutOption.height, l.lineHeight,
                                    (i) => '${AppSettingsHelpers.heights[i]}×'),
                                slider(
                                    LayoutOption.gap, l.layoutGap, (i) => '$i'),
                                slider(LayoutOption.margin, l.layoutMargin,
                                    (i) => '$i'),
                                CupertinoButton(
                                    onPressed: () =>
                                        setState(() => more = !more),
                                    child: Text(
                                        '${l.layoutMore} ${more ? '−' : '+'}')),
                                if (more) ...[
                                  Text('阅读时光 · Reading 123',
                                      style: layout.textStyle),
                                  toggle(LayoutOption.serif, l.layoutSerif),
                                  toggle(LayoutOption.bold, l.layoutBold),
                                  slider(LayoutOption.spacing, l.layoutSpacing,
                                      (i) => '${i / 4}'),
                                  slider(LayoutOption.width, l.layoutWidth,
                                      (i) => '$i'),
                                  toggle(LayoutOption.indent, l.layoutIndent),
                                  toggle(LayoutOption.justify, l.layoutJustify),
                                  toggle(LayoutOption.cover, l.layoutCover),
                                  const SizedBox(height: 12),
                                  choices(
                                      ReadingProgressMode.values,
                                      l.layoutProgress,
                                      layout.progress,
                                      (v) =>
                                          update(layout.change(progress: v))),
                                ],
                                CupertinoButton(
                                    onPressed: () =>
                                        update(layout.change(reset: true)),
                                    child: Text(l.layoutReset)),
                              ])),
                        ]))))));
  }
}
