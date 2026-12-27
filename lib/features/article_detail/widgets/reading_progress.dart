import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_logger.dart';
import '../../history/usage_meter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_toast.dart';
import 'auto_scroll_bar.dart';
import '../reading_layout.dart';
import '../reading_store.dart';

/// Tracks user scrolling independently of the article's read flag.
class ReadingProgress extends ConsumerStatefulWidget {
  const ReadingProgress(
      {super.key,
      required this.article,
      required this.controller,
      this.finding = false,
      this.fullscreen = false,
      this.layout,
      this.followSpeech = false,
      this.mode = ReadingProgressMode.bar,
      required this.readerView,
      required this.bodyKey,
      required this.child});
  final FeedItem article;
  final ScrollController controller;
  final bool finding;
  final bool fullscreen;
  final ReadingLayout? layout;
  final bool followSpeech;
  final ReadingProgressMode mode;
  final bool readerView;
  final GlobalKey bodyKey;
  final Widget child;

  @override
  ConsumerState<ReadingProgress> createState() => ReadingProgressState();
}

bool _sameLayout(ReadingLayout? a, ReadingLayout? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.customFontPath == b.customFontPath &&
      LayoutOption.values.every((option) => a[option] == b[option]);
}

class ReadingProgressState extends ConsumerState<ReadingProgress>
    with WidgetsBindingObserver {
  late final _meter = ref.read(usageMeterProvider);
  bool _current = false;
  bool _laidOut = false;
  double _furthest = 0;
  bool _resumed =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _trackReading();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _trackReading();
  }

  void _trackReading() {
    if (_current && _resumed) {
      _meter.start(this, widget.article.accountId, widget.article.feedId,
          article: (
            id: widget.article.id,
            progress: () => _laidOut && _short ? 1.0 : _furthest,
          ));
    } else {
      _pauseScroll();
      unawaited(_meter.stop(this));
    }
  }

  bool _showControls = false;
  bool _running = false;
  int _run = 0;

  Future<void> _keepAwake(bool active) async {
    try {
      await WakelockPlus.toggle(enable: active);
    } catch (error) {
      _log.error('Cannot change screen wake lock', error: error);
    }
  }

  Future<void> startAutoScroll() async {
    if (!_current ||
        !_resumed ||
        !widget.controller.hasClients ||
        widget.followSpeech) {
      return;
    }
    final pos = widget.controller.position;
    if (!pos.hasContentDimensions || !pos.extentAfter.isFinite) return;
    if (pos.extentAfter <= 1) {
      stopAutoScroll();
      ReederToast.show(context, AppLocalizations.of(context)!.scrollEnd);
      return;
    }
    final run = ++_run;
    if (!_running) unawaited(_keepAwake(true));
    setState(() => _running = _showControls = true);
    final layout = widget.layout ?? const ReadingLayout();
    // At 100% a line takes just over two seconds, independent of type size.
    final rate = layout.fontSize *
        layout.lineHeight *
        .45 *
        ref.read(autoScrollSpeedProvider) /
        100;
    _reflow = null;
    _touched = _userScroll = true;
    final target = pos.maxScrollExtent;
    await pos.animateTo(target,
        duration:
            Duration(milliseconds: (1000 * pos.extentAfter / rate).ceil()),
        curve: Curves.linear);
    if (!mounted || run != _run || !widget.controller.hasClients) return;
    // A lazy article can grow as new blocks and images enter the viewport.
    if (pos.extentAfter <= 1) {
      stopAutoScroll();
    } else if ((target - pos.pixels).abs() <= 1) {
      await startAutoScroll();
    } else {
      _pauseScroll();
    }
  }

  void _pauseScroll() {
    if (!_running) return;
    _run++;
    setState(() => _running = false);
    unawaited(_keepAwake(false));
    if (widget.controller.hasClients &&
        widget.controller.position.isScrollingNotifier.value) {
      widget.controller.jumpTo(widget.controller.offset);
    }
  }

  void stopAutoScroll() {
    _pauseScroll();
    if (_showControls) setState(() => _showControls = false);
  }

  static const _log = AppLogger('ReadingProgress');
  late final _store = ref.read(readingStoreProvider);
  final _fraction = ValueNotifier(0.0);
  ReadingPosition? _saved;
  bool _userScroll = false;
  bool _touched = false;
  bool _scheduled = false;
  bool _savingFrame = false;
  int _attempts = 0;
  (String?, double, double)? _reflow;
  (int, double, int)? _block;
  double? _stableOffset;
  double? _stableMaxExtent;
  double? _collapsedOffset;
  double? _collapsedMaxExtent;
  double? _progressPixels;
  bool _short = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final saved = await _store.get(widget.article.id);
      if (!mounted || _touched || saved == null) return;
      _saved = saved;
      _scheduleRestore();
    } catch (error) {
      _log.error('Cannot read position', error: error);
    }
  }

  @override
  void didUpdateWidget(ReadingProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.followSpeech || oldWidget.readerView != widget.readerView) {
      stopAutoScroll();
    } else if (oldWidget.layout != widget.layout) {
      _pauseScroll();
    }
    if (oldWidget.finding != widget.finding || widget.followSpeech) {
      _reflow = null;
    }
    if (!oldWidget.finding && widget.finding) {
      // The marked document's anchor owns scrolling while its HTML reloads.
      _stableOffset = _stableMaxExtent = null;
      _collapsedOffset = _collapsedMaxExtent = null;
    }
    if (oldWidget.readerView != widget.readerView) {
      _attempts = 0;
      _reflow = null;
      _scheduleRestore();
    } else if (!_sameLayout(oldWidget.layout, widget.layout) &&
        !widget.followSpeech &&
        !_userScroll &&
        widget.controller.hasClients) {
      final pos = widget.controller.position;
      if (!pos.hasContentDimensions ||
          pos.pixels <= 0 ||
          pos.maxScrollExtent <= 0) {
        return;
      }
      if (_reflow == null) {
        final anchor = _paragraph();
        _block = _visibleBlock();
        _reflow =
            (anchor?.$1, anchor?.$2 ?? 0, pos.pixels / pos.maxScrollExtent);
      }
      _attempts = 0;
      _scheduleRestore();
    }
  }

  @override
  void dispose() {
    if (_running) unawaited(_keepAwake(false));
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_meter.stop(this));
    _fraction.dispose();
    super.dispose();
  }

  String? get visibleParagraphText => _paragraph()?.$1;

  // The outline normalizes whitespace before computing its own 100-character key.
  String? get visibleOutlineText => _paragraph(null, 0, true)?.$1;

  // Only inspect paragraphs mounted by the lazy HTML sliver. A duplicate
  // paragraph is resolved by proximity to the saved viewport offset.
  (String, double)? _paragraph(
      [String? anchor, double target = 0, bool fullText = false]) {
    final body = widget.bodyKey.currentContext?.findRenderObject();
    final viewport = context.findRenderObject();
    if (body == null || viewport is! RenderBox || !viewport.hasSize) {
      return null;
    }
    (String, double)? best;
    void visit(RenderObject node) {
      if (node is RenderParagraph && node.hasSize) {
        late final y = node.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (anchor == null &&
            (y + node.size.height <= 0 || y >= viewport.size.height)) return;
        final plain = node.text.toPlainText(includePlaceholders: false).trim();
        final text =
            !fullText && plain.length > 100 ? plain.substring(0, 100) : plain;
        if (text.isEmpty || (anchor != null && text != anchor) || !y.isFinite) {
          return;
        }
        if (best == null || (y - target).abs() < (best!.$2 - target).abs()) {
          best = (text, y);
        }
        return;
      }
      node.visitChildren(visit);
    }

    visit(body);
    return best;
  }

  // Image-only pages have no text anchor. The lazy sliver's estimated total
  // height can change severalfold as photos load, but its block indices stay put.
  (int, double, int)? _visibleBlock([int? index, int? group]) {
    final body = widget.bodyKey.currentContext?.findRenderObject();
    final viewport = context.findRenderObject();
    if (body == null || viewport is! RenderBox || !viewport.hasSize) {
      return null;
    }
    (int, double, int)? result;
    var list = -1;
    void visit(RenderObject node) {
      if (result != null) return;
      if (node is RenderSliverList) {
        list++;
        if (group != null && group != list) return;
        for (var child = node.firstChild;
            child != null;
            child = node.childAfter(child)) {
          if (!child.hasSize) continue;
          final i = node.indexOf(child);
          if (index != null && index != i) continue;
          final y = child.localToGlobal(Offset.zero, ancestor: viewport).dy;
          if (y.isFinite &&
              (index != null ||
                  (y + child.size.height > 0 && y < viewport.size.height))) {
            result = (i, y, list);
            break;
          }
        }
      } else if (node is RenderSliver) {
        node.visitChildren(visit);
      }
    }

    visit(body);
    return result;
  }

  void _updateFraction(ScrollMetrics metrics, {bool layoutOnly = false}) {
    if (metrics.maxScrollExtent <= 0 || !metrics.maxScrollExtent.isFinite) {
      return;
    }
    var value = (metrics.pixels / metrics.maxScrollExtent).clamp(0.0, 1.0);
    final previous = _fraction.value;
    if ((layoutOnly ||
            (_progressPixels != null &&
                metrics.pixels >= _progressPixels! &&
                value < previous)) &&
        value < previous) {
      // A lazy sliver can grow its total height while the reader stays at the
      // same paragraph. That changes the raw ratio and would make the bar
      // visibly retreat even though the reader has moved forward.
      value = previous;
    }
    _fraction.value = value;
    _progressPixels = metrics.pixels;
  }

  void _scheduleRestore() {
    if (_scheduled ||
        _userScroll ||
        _savingFrame ||
        widget.followSpeech ||
        (_reflow == null && (widget.finding || _saved == null))) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final saved = _saved;
      final targetAnchor = _reflow ??
          (saved == null || widget.finding
              ? null
              : (saved.anchor, saved.anchorOffset, saved.fraction));
      if (!mounted ||
          widget.followSpeech ||
          _userScroll ||
          _savingFrame ||
          targetAnchor == null ||
          !widget.controller.hasClients) {
        return;
      }
      final pos = widget.controller.position;
      if (!pos.hasContentDimensions ||
          pos.maxScrollExtent <= 0 ||
          !pos.maxScrollExtent.isFinite) {
        return;
      }
      final (anchor, y, fraction) = targetAnchor;
      final match = anchor == null ? null : _paragraph(anchor, y);
      // Once the reader has touched the article, a missing lazy paragraph is
      // an incomplete layout. Reapplying the old fraction here can move the
      // reader to the top when tables or code blocks are still being built.
      // Keep the current offset and let the next metrics notification retry.
      if (_touched && _reflow == null && anchor != null && match == null) {
        return;
      }
      final block = _reflow != null && match == null ? _block : null;
      final found = block == null ? null : _visibleBlock(block.$1, block.$3);
      final target = match != null
          ? pos.pixels + match.$2 - y
          : found != null
              ? pos.pixels + found.$2 - block!.$2
              : _reflow != null
                  ? pos.pixels
                  : fraction * pos.maxScrollExtent;
      final offset = target.clamp(0.0, pos.maxScrollExtent);
      if ((offset - pos.pixels).abs() > 1 && _attempts++ < 5) {
        pos.jumpTo(offset);
        _scheduleRestore();
      } else if (_reflow != null && match != null) {
        // Keep correcting this paragraph while late images settle.
        _attempts = 0;
      }
      _updateFraction(pos);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _save(ScrollMetrics metrics) async {
    if (metrics.maxScrollExtent <= 0 || !metrics.maxScrollExtent.isFinite) {
      return;
    }
    final id = widget.article.id;
    final fraction = (metrics.pixels / metrics.maxScrollExtent).clamp(0.0, 1.0);
    try {
      if (fraction <= .05 || metrics.extentAfter <= 1) {
        if (_saved == null) return;
        _saved = null;
        await _store.remove(id);
        return;
      }
      final anchor = _paragraph();
      final position = ReadingPosition(
          articleId: id,
          fraction: fraction,
          anchor: anchor?.$1,
          anchorOffset: anchor?.$2 ?? 0,
          readerView: widget.readerView,
          updatedMs: DateTime.now().millisecondsSinceEpoch);
      _saved = position;
      _attempts = 0;
      await _store.save(position, widget.article.accountId);
    } catch (error) {
      _log.error('Cannot save position', error: error);
    }
  }

  bool _onScroll(ScrollNotification event) {
    if (event.depth != 0) return false;
    final metrics = event.metrics;
    if (!widget.finding &&
        metrics.maxScrollExtent > 0 &&
        metrics.maxScrollExtent.isFinite &&
        metrics.pixels > 0) {
      _stableOffset = metrics.pixels;
      _stableMaxExtent = metrics.maxScrollExtent;
    }
    if (event is ScrollStartNotification && event.dragDetails != null ||
        event is UserScrollNotification &&
            event.direction != ScrollDirection.idle) {
      _reflow = null;
      _collapsedOffset = _collapsedMaxExtent = null;
      _touched = _userScroll = true;
    }
    final m = event.metrics;
    _updateFraction(m);
    // Ignore jumps for search, position restoration and reflow.
    if (_userScroll && _current && _resumed && m.maxScrollExtent > 0) {
      final fraction = (m.pixels / m.maxScrollExtent).clamp(0.0, 1.0);
      if (fraction > _furthest) _furthest = fraction;
    }
    if (event is ScrollEndNotification && _userScroll) {
      _userScroll = false;
      // ScrollEnd can precede the lazy sliver's final layout and paint.
      _savingFrame = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _savingFrame = false;
        if (mounted && !_userScroll && widget.controller.hasClients) {
          unawaited(_save(widget.controller.position));
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final color = ReederTheme.of(context).accentColor;
    return Stack(children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (event.depth == 0) {
            final metrics = event.metrics;
            _updateFraction(metrics, layoutOnly: true);
            final canRestore = !_userScroll && !widget.finding;
            if (canRestore &&
                metrics.maxScrollExtent <= 0 &&
                _stableOffset != null) {
              _collapsedOffset ??= _stableOffset;
              _collapsedMaxExtent ??= _stableMaxExtent;
            } else if (canRestore &&
                metrics.maxScrollExtent > 0 &&
                _collapsedOffset != null) {
              final savedOffset = _collapsedOffset!;
              final savedMax = _collapsedMaxExtent ?? 0;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    widget.finding ||
                    _userScroll ||
                    _collapsedOffset != savedOffset ||
                    !widget.controller.hasClients) {
                  return;
                }
                final pos = widget.controller.position;
                if (!pos.hasContentDimensions ||
                    !pos.maxScrollExtent.isFinite) {
                  return;
                }
                pos.jumpTo(savedOffset.clamp(0.0, pos.maxScrollExtent));
                if (pos.maxScrollExtent >= savedMax * .8) {
                  _collapsedOffset = null;
                  _collapsedMaxExtent = null;
                }
              });
            }
            _laidOut = metrics.viewportDimension > 0;
            final short = metrics.maxScrollExtent <= 0;
            if (_short != short) setState(() => _short = short);
            _scheduleRestore();
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: Listener(
              onPointerDown: _running ? (_) => _pauseScroll() : null,
              onPointerSignal: _running ? (_) => _pauseScroll() : null,
              child: widget.child,
            )),
      ),
      if (_showControls)
        Positioned(
          bottom:
              (widget.fullscreen ? MediaQuery.paddingOf(context).bottom : 0) +
                  (widget.mode == ReadingProgressMode.time ? 36 : 14),
          left: 8,
          right: 8,
          child: Center(
              child: AutoScrollBar(
            running: _running,
            speed: ref.watch(autoScrollSpeedProvider),
            onChange: (speed) {
              ref.read(autoScrollSpeedProvider.notifier).state = speed;
              if (_running) startAutoScroll();
            },
            onToggle: _running ? _pauseScroll : startAutoScroll,
            onClose: stopAutoScroll,
          )),
        ),
      if (!_short && widget.mode != ReadingProgressMode.hidden)
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
              child: ValueListenableBuilder<double>(
            valueListenable: _fraction,
            builder: (context, value, child) {
              if (widget.mode == ReadingProgressMode.bar) {
                return FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value,
                    child: ColoredBox(
                        color: color, child: const SizedBox(height: 2)));
              }
              final remaining =
                  ((widget.article.readingTimeMinutes ?? 0) * (1 - value))
                      .ceil();
              final time = remaining > 0
                  ? ' · ${AppLocalizations.of(context)!.layoutTime(remaining)}'
                  : '';
              final theme = ReederTheme.of(context);
              return ColoredBox(
                  color: theme.backgroundColor,
                  child: Text('${(value * 100).round()}%$time',
                      textAlign: TextAlign.center,
                      style: theme.typography.caption
                          .copyWith(color: theme.secondaryTextColor)));
            },
          )),
        ),
    ]);
  }
}
