import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../shared/providers/account_provider.dart';
import '../excerpts/excerpts.dart';

const _ocr = MethodChannel('reeder/image_ocr');

// Round inwards so even a partial pixel outside the selection stays private.
Future<ui.Image> _crop(ui.Image image, Rect fraction) async {
  final bounds = Rect.fromLTRB(
    (fraction.left * image.width).ceilToDouble(),
    (fraction.top * image.height).ceilToDouble(),
    (fraction.right * image.width).floorToDouble(),
    (fraction.bottom * image.height).floorToDouble(),
  );
  if (bounds.isEmpty) throw ArgumentError('Empty selection');
  final scale = math.min(1.0, 2560 / bounds.longestSide);
  final width = math.max(1, (bounds.width * scale).round());
  final height = math.max(1, (bounds.height * scale).round());
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
      image,
      bounds,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..filterQuality = FilterQuality.none);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

class ImageOcrPage extends ConsumerStatefulWidget {
  const ImageOcrPage({super.key, required this.image, this.article});

  final ImageProvider image;
  final FeedItem? article;

  @override
  ConsumerState<ImageOcrPage> createState() => _ImageOcrPageState();
}

class _ImageOcrPageState extends ConsumerState<ImageOcrPage> {
  final _editor = TextEditingController();
  ImageInfo? _source;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ui.Image? _preview;
  Offset _anchor = Offset.zero;
  Rect _selection = Rect.zero;
  bool _recognizing = false;
  bool _speaking = false;
  bool _saving = false;
  String? _saved;
  String? _message;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String get _text => _editor.text.trim();

  @override
  void initState() {
    super.initState();
    _freezeFrame();
  }

  void _detach() {
    if (_listener != null) _stream?.removeListener(_listener!);
    _listener = null;
    _stream = null;
  }

  // Only attach to a frame already requested by the viewer, including pending loads.
  Future<void> _freezeFrame() async {
    if (_message != null) setState(() => _message = null);
    const config = ImageConfiguration.empty;
    try {
      final status =
          await widget.image.obtainCacheStatus(configuration: config);
      if (!mounted || _listener != null || _source != null) return;
      if (status == null || status.untracked) {
        _loadFailed();
        return;
      }
      _stream = widget.image.resolve(config);
      _listener = ImageStreamListener((info, _) {
        _detach();
        if (!mounted) return info.dispose();
        setState(() => _source = info);
      }, onError: (_, __) {
        _detach();
        if (mounted) _loadFailed();
      });
      _stream!.addListener(_listener!);
    } catch (_) {
      _detach();
      if (mounted) _loadFailed();
    }
  }

  void _loadFailed() => setState(() {
        _message =
            _zh ? '请等待图片加载完成后重试' : 'Wait for the image to load and try again.';
      });

  @override
  void dispose() {
    _detach();
    if (_speaking) _stop();
    _preview?.dispose();
    _source?.dispose();
    _editor.dispose();
    super.dispose();
  }

  Future<void> _recognize() async {
    setState(() {
      _message = null;
      _recognizing = true;
    });
    ui.Image? preview;
    try {
      preview = await _crop(_source!.image, _selection);
      final png = await preview.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      final result = await _ocr.invokeMethod<String>(
          'recognize', png!.buffer.asUint8List());
      if (!mounted) return;
      if (result == null || result.trim().isEmpty) {
        _message = _zh ? '未识别到文字，请重新框选' : 'No text found. Select another area.';
        return;
      }
      _editor.text = result.trim();
      _preview = preview;
      preview = null;
    } catch (error) {
      if (!mounted) return;
      _message = error is PlatformException && error.code == 'ocr_unavailable'
          ? (_zh
              ? '中英文识别需要 iOS 14 或更高版本'
              : 'Chinese and English recognition requires iOS 14 or later.')
          : (_zh ? '本机识别失败，请重试' : 'On-device recognition failed. Try again.');
    } finally {
      preview?.dispose();
      if (mounted) setState(() => _recognizing = false);
    }
  }

  Future<void> _copy() async {
    try {
      await _ocr.invokeMethod<void>('copy', _text);
      if (mounted) setState(() => _message = _zh ? '已复制' : 'Copied');
    } catch (_) {
      if (mounted) setState(() => _message = _zh ? '复制失败' : 'Could not copy');
    }
  }

  Future<void> _speak() async {
    final text = _text;
    setState(() {
      _speaking = true;
      _message = null;
    });
    try {
      await _ocr.invokeMethod<void>('speak', {
        'text': text,
        'language':
            RegExp(r'[\u3400-\u9fff]').hasMatch(text) ? 'zh-CN' : 'en-US',
      });
    } catch (_) {
      if (mounted) _message = _zh ? '本机语音不可用' : 'Offline voice unavailable';
    } finally {
      if (mounted) setState(() => _speaking = false);
    }
  }

  Future<void> _stop() async {
    try {
      await _ocr.invokeMethod<void>('stop');
    } catch (_) {
      if (mounted) {
        setState(() => _message = _zh ? '停止朗读失败' : 'Could not stop speech');
      }
    }
  }

  Future<void> _save() async {
    final item = widget.article!;
    final quote = _text;
    setState(() => _saving = true);
    try {
      final account = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted) return;
      if (account != item.accountId ||
          ref.read(accountSwitchProvider) != item.accountId) {
        _message = _zh ? '文章不属于当前账号' : 'Article belongs to a different account';
        return;
      }
      await saveHighlight(item, quote, '', '', false);
      if (!mounted) return;
      ref.invalidate(excerptsProvider);
      _saved = quote;
      _message = _zh ? '已存摘录' : 'Excerpt saved';
    } catch (_) {
      if (mounted) _message = _zh ? '无法保存摘录' : 'Could not save excerpt';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _source?.image;
    final preview = _preview;
    return CupertinoTheme(
      data: const CupertinoThemeData(brightness: Brightness.dark),
      child: CupertinoPageScaffold(
        backgroundColor: CupertinoColors.black,
        child: SafeArea(
          minimum: const EdgeInsets.symmetric(horizontal: 12),
          child: DefaultTextStyle(
              style:
                  const TextStyle(color: CupertinoColors.white, fontSize: 16),
              child: Column(children: [
                Row(children: [
                  CupertinoButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(_zh ? '关闭' : 'Close'),
                  ),
                  Expanded(
                      child: Text(
                    preview == null
                        ? (_zh
                            ? '拖动框选中英文 · 仅在本机识别'
                            : 'Drag over Chinese or English text · On device only')
                        : (_zh ? '核对并编辑文字' : 'Review and edit text'),
                    textAlign: TextAlign.center,
                  )),
                  if (preview != null)
                    CupertinoButton(
                      onPressed: _saving
                          ? null
                          : () {
                              if (_speaking) _stop();
                              setState(() {
                                _preview = null;
                                preview.dispose();
                                _editor.clear();
                                _message = null;
                                _selection = Rect.zero;
                              });
                            },
                      child: Text(_zh ? '重选' : 'Reselect'),
                    ),
                ]),
                if (preview != null) ...[
                  Expanded(
                      child: RawImage(image: preview, fit: BoxFit.contain)),
                  Expanded(
                      flex: 2,
                      child: CupertinoTextField(
                        controller: _editor,
                        readOnly: _speaking || _saving,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        autocorrect: false,
                        enableIMEPersonalizedLearning: false,
                        enableSuggestions: false,
                        onChanged: (_) => setState(() => _message = null),
                      )),
                ] else if (image != null)
                  Expanded(child: Center(child: _selector(image)))
                else if (_message == null)
                  const Expanded(
                      child: Center(child: CupertinoActivityIndicator()))
                else
                  const Spacer(),
                if (_message != null)
                  Column(children: [
                    Semantics(
                        liveRegion: true,
                        child: Text(_message!, textAlign: TextAlign.center)),
                    if (image == null)
                      CupertinoButton(
                        onPressed: _freezeFrame,
                        child: Text(_zh ? '重试' : 'Retry'),
                      ),
                  ]),
                if (preview != null)
                  Wrap(alignment: WrapAlignment.center, children: [
                    CupertinoButton(
                        onPressed: _text.isEmpty ? null : _copy,
                        child: Text(_zh ? '复制' : 'Copy')),
                    CupertinoButton(
                      onPressed: _speaking
                          ? _stop
                          : _text.isEmpty
                              ? null
                              : _speak,
                      child: Text(_speaking
                          ? (_zh ? '停止' : 'Stop')
                          : (_zh ? '本机朗读' : 'Read offline')),
                    ),
                    if (widget.article != null)
                      CupertinoButton(
                        onPressed: _text.isEmpty || _saving || _saved == _text
                            ? null
                            : _save,
                        child: Text(_zh ? '存摘录' : 'Save excerpt'),
                      ),
                  ])
                else if (_recognizing)
                  const Padding(
                      padding: EdgeInsets.all(16),
                      child: CupertinoActivityIndicator())
                else
                  CupertinoButton(
                    onPressed: _selection.isEmpty ? null : _recognize,
                    child: Text(_zh ? '识别选区' : 'Recognize selection'),
                  ),
              ])),
        ),
      ),
    );
  }

  Widget _selector(ui.Image image) => AspectRatio(
        aspectRatio: image.width / image.height,
        child: LayoutBuilder(builder: (context, constraints) {
          final size = constraints.biggest;
          Offset fraction(Offset local) => Offset(
                (local.dx / size.width).clamp(0, 1),
                (local.dy / size.height).clamp(0, 1),
              );
          return IgnorePointer(
            ignoring: _recognizing,
            child: GestureDetector(
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (details) => setState(() {
                _anchor = fraction(details.localPosition);
                _selection = Rect.zero;
                _message = null;
              }),
              onPanUpdate: (details) => setState(() {
                _selection =
                    Rect.fromPoints(_anchor, fraction(details.localPosition));
              }),
              child: Stack(fit: StackFit.expand, children: [
                RawImage(image: image, fit: BoxFit.fill),
                if (!_selection.isEmpty)
                  Positioned.fromRect(
                    rect: Rect.fromLTWH(
                        _selection.left * size.width,
                        _selection.top * size.height,
                        _selection.width * size.width,
                        _selection.height * size.height),
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                      color: const Color(0x3320C9FF),
                      border: Border.all(
                          color: CupertinoColors.systemCyan, width: 2),
                    )),
                  ),
              ]),
            ),
          );
        }),
      );
}
