import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_logger.dart';
import '../../history/usage_meter.dart';
import '../reading_store.dart';

/// Tracks user scrolling independently of the article's read flag.
class ReadingProgress extends ConsumerStatefulWidget {
  const ReadingProgress(
      {super.key,
      required this.article,
      required this.controller,
      this.finding = false,
      required this.readerView,
      required this.bodyKey,
      required this.child});
  final FeedItem article;
  final ScrollController controller;
  final bool finding;
  final bool readerView;
  final GlobalKey bodyKey;
  final Widget child;

  @override
  ConsumerState<ReadingProgress> createState() => _ReadingProgressState();
}

class _ReadingProgressState extends ConsumerState<ReadingProgress> with WidgetsBindingObserver {
  late final _meter = ref.read(usageMeterProvider);
  bool _current = false;
  bool _resumed = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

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
      _meter.start(this, widget.article.accountId, widget.article.feedId);
    } else {
      unawaited(_meter.stop(this));
    }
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
    if (oldWidget.readerView != widget.readerView) {
      _attempts = 0;
      _scheduleRestore();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_meter.stop(this));
    _fraction.dispose();
    super.dispose();
  }

  // Only inspect paragraphs mounted by the lazy HTML sliver. A duplicate
  // paragraph is resolved by proximity to the saved viewport offset.
  (String, double)? _paragraph([String? anchor, double target = 0]) {
    final body = widget.bodyKey.currentContext?.findRenderObject();
    final viewport = context.findRenderObject();
    if (body == null || viewport is! RenderBox || !viewport.hasSize) {
      return null;
    }
    (String, double)? best;
    void visit(RenderObject node) {
      if (node is RenderParagraph && node.hasSize) {
        final y = node.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (!y.isFinite ||
            (anchor == null &&
                (y + node.size.height <= 0 || y >= viewport.size.height))) {
          return;
        }
        final plain = node.text.toPlainText().trim();
        final text = plain.length > 100 ? plain.substring(0, 100) : plain;
        if (text.isEmpty || (anchor != null && text != anchor)) return;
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

  void _scheduleRestore() {
    if (widget.finding || _scheduled || _saved == null || _userScroll || _savingFrame) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final saved = _saved;
      if (!mounted ||
          widget.finding ||
          _userScroll ||
          _savingFrame ||
          saved == null ||
          !widget.controller.hasClients) {
        return;
      }
      final pos = widget.controller.position;
      if (!pos.hasContentDimensions ||
          pos.maxScrollExtent <= 0 ||
          !pos.maxScrollExtent.isFinite) {
        return;
      }
      final match = saved.anchor == null
          ? null
          : _paragraph(saved.anchor, saved.anchorOffset);
      final target = match == null
          ? saved.fraction * pos.maxScrollExtent
          : pos.pixels + match.$2 - saved.anchorOffset;
      final offset = target.clamp(0.0, pos.maxScrollExtent);
      if ((offset - pos.pixels).abs() > 1 && _attempts++ < 5) {
        pos.jumpTo(offset);
        _scheduleRestore();
      }
      _fraction.value = (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _save(ScrollMetrics metrics) async {
    if (metrics.maxScrollExtent <= 0 || !metrics.maxScrollExtent.isFinite) {
      return;
    }
    final id = widget.article.id;
    final fraction = (metrics.pixels / metrics.maxScrollExtent).clamp(0.0, 1.0);
    _fraction.value = fraction;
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
    if (event is ScrollStartNotification && event.dragDetails != null ||
        event is UserScrollNotification &&
            event.direction != ScrollDirection.idle) {
      _touched = _userScroll = true;
    }
    final m = event.metrics;
    if (m.maxScrollExtent > 0) {
      _fraction.value = (m.pixels / m.maxScrollExtent).clamp(0.0, 1.0);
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
          if (event.depth == 0) _scheduleRestore();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll, child: widget.child),
      ),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: IgnorePointer(
            child: ValueListenableBuilder<double>(
                valueListenable: _fraction,
                builder: (_, value, child) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value,
                    child: ColoredBox(
                        color: color, child: const SizedBox(height: 2))))),
      ),
    ]);
  }
}
