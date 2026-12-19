import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_dimensions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/bionic_reading.dart';
import '../../../shared/widgets/reeder_image_provider.dart';
import '../../../shared/providers/settings_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../article_photos.dart';
import '../reading_layout.dart';
import '../narration_document.dart';
import 'narration_focus.dart';

/// Widget that renders HTML article content.
///
/// Uses `flutter_widget_from_html` to render rich HTML content
/// including images, links, code blocks, blockquotes, tables, etc.
///
/// Supports configurable font size, line height, and Bionic Reading mode.
class ArticleContentView extends StatefulWidget {
  /// The HTML content to render.
  final String content;
  final ReadingLayout? layout;
  final String? cover;
  final String? articleUrl;
  final String? findAnchor;
  final VoidCallback? onAnchorMiss;
  final int? spokenSentence;
  final bool followSpeech;

  /// Font size in logical pixels.
  final double fontSize;

  /// Line height multiplier.
  final double lineHeight;

  /// Maximum content width for readability.
  final double maxWidth;

  /// Layout mode passed through to `HtmlWidget`.
  ///
  /// [RenderMode.sliverList] builds only the blocks near the viewport and must
  /// be used as a direct child of a `CustomScrollView`; the widget then returns
  /// a sliver. Use [RenderMode.column] when embedding in a box scroll view.
  final RenderMode renderMode;

  /// Whether Bionic Reading mode is enabled.
  final bool bionicReading;

  /// Callback when an image in the content is tapped.
  final void Function(String imageUrl)? onImageTap;

  const ArticleContentView({
    super.key,
    required this.content,
    this.layout,
    this.cover,
    this.articleUrl,
    this.findAnchor,
    this.onAnchorMiss,
    this.spokenSentence,
    this.followSpeech = true,
    this.fontSize = 16.0,
    this.lineHeight = 1.5,
    this.maxWidth = AppDimensions.maxContentWidth,
    this.renderMode = RenderMode.sliverList,
    this.bionicReading = false,
    this.onImageTap,
  });

  @override
  State<ArticleContentView> createState() => _ArticleContentViewState();
}

class _ArticleContentViewState extends State<ArticleContentView> {
  GlobalKey<HtmlWidgetState>? _htmlKey;
  static final _inlineMedia =
      RegExp(r'<(?:audio|video|iframe)\b', caseSensitive: false);
  late bool _hasInlineMedia;

  /// Content longer than this has its Bionic Reading transform run on a
  /// background isolate. Below it the synchronous path is faster than the
  /// isolate round-trip and avoids a second layout pass.
  static const int _syncTransformLimit = 20000;

  /// Cached transformed HTML. The Bionic Reading transform is regex-heavy
  /// (measured ~5 ms per 50 KB), so it is recomputed only when the source
  /// content or the toggle changes — never on rebuild.
  String? _displayContent;
  (String, String)? _parts;

  // Paint only a complete, simple lead synchronously. Keep internal links,
  // media, marked documents and complex opening blocks in one HTML tree.
  static final _leadBlock = RegExp(
    r'\s*(?:<hr\s*/?>|<p(?:\s[^<>]*)?>(?:[^<]|</?(?:strong|em|b|i|a|span|br)\b[^<>]*>)*</p>)',
  );
  static (String, String)? _splitLead(String source) {
    if (source.length < 20000) return null;
    final head = source.substring(0, 2400);
    var end = 0;
    for (var i = 0; i < 8 && end < 700; i++) {
      final match = _leadBlock.matchAsPrefix(head, end);
      if (match == null) break;
      end = match.end;
    }
    if (end < 220 ||
        head
            .substring(0, end)
            .contains(RegExp(r'\b(?:name|id)\s*=|#', caseSensitive: false))) {
      return null;
    }
    return (source.substring(0, end), source.substring(end));
  }

  /// Guards against a stale isolate result landing after a newer request.
  int _transformToken = 0;

  @override
  void initState() {
    super.initState();
    _prepareDisplayContent();
  }

  @override
  void didUpdateWidget(ArticleContentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content ||
        oldWidget.cover != widget.cover ||
        oldWidget.renderMode != widget.renderMode ||
        oldWidget.bionicReading != widget.bionicReading) {
      _prepareDisplayContent();
    } else if (oldWidget.spokenSentence != widget.spokenSentence ||
        oldWidget.followSpeech != widget.followSpeech ||
        oldWidget.layout != widget.layout) {
      _followSentence();
    }
  }

  Color get _speechColor =>
      ReederTheme.of(context).accentColor.withValues(alpha: .23);

  void _followSentence() {
    final index = widget.spokenSentence;
    final key = _htmlKey;
    if (index == null || key == null || !widget.followSpeech) return;
    bool current() =>
        mounted &&
        _htmlKey == key &&
        widget.followSpeech &&
        widget.spokenSentence == index;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!current() || NarrationFocus.reveal(context, _speechColor)) return;
      // A distant paragraph may not have been built by the sliver yet.
      final found = await key.currentState
          ?.scrollToAnchor(NarrationDocument.anchor(index));
      if (mounted && found == true && current()) {
        NarrationFocus.reveal(context, _speechColor);
      }
    });
  }

  /// Computes [_displayContent] for the current content / toggle combination.
  ///
  /// Called from [initState] and [didUpdateWidget] only, so a plain assignment
  /// is enough for the synchronous branches (a build always follows).
  void _prepareDisplayContent() {
    final raw = splitPhotoRuns(widget.content);
    // A new marked document needs its own registry of mounted sliver anchors.
    _htmlKey = widget.findAnchor == null && widget.spokenSentence == null
        ? null
        : GlobalKey<HtmlWidgetState>();
    _hasInlineMedia = _inlineMedia.hasMatch(raw);
    _parts = _asSliver &&
            !_hasInlineMedia &&
            _htmlKey == null &&
            !widget.bionicReading &&
            widget.cover == null
        ? _splitLead(raw)
        : null;
    final token = ++_transformToken;

    if (!widget.bionicReading || raw.isEmpty) {
      _displayContent = raw;
      return;
    }

    if (raw.length <= _syncTransformLimit) {
      _displayContent = BionicReading.applyToHtml(raw);
      return;
    }

    // Large document: do not spend a frame on the regex. The body is briefly
    // blank instead of shown unbolded, so there is no reflow flash when the
    // fixations land.
    _displayContent = null;
    compute(_applyBionicReading, raw).then(
      (result) {
        if (!mounted || token != _transformToken) return;
        setState(() => _displayContent = result);
      },
      // Never lose the article if the isolate fails: fall back to the
      // untransformed HTML rather than staying blank.
      onError: (Object error) {
        if (!mounted || token != _transformToken) return;
        setState(() => _displayContent = raw);
      },
    );
  }

  /// True when the built tree must be emitted as a sliver.
  bool get _asSliver => widget.renderMode is SliverListMode;

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);

    if (widget.content.isEmpty) {
      final empty = Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppDimensions.spacingXL,
        ),
        child: Center(
          child: Text(
            'No content available',
            style: theme.typography.body.copyWith(
              color: theme.tertiaryTextColor,
            ),
          ),
        ),
      );
      return _asSliver ? SliverToBoxAdapter(child: empty) : empty;
    }

    final displayContent = _displayContent;
    if (displayContent == null) {
      // Bionic Reading transform of a large document is still running on an
      // isolate. Render nothing rather than the unbolded text, which would
      // reflow the whole article a moment later.
      const blank = SizedBox.shrink();
      return _asSliver ? const SliverToBoxAdapter(child: blank) : blank;
    }

    // shortcut: keep inline players mounted during scrolling; use per-player
    // keep-alive if articles with embedded media need lazy layout.
    final lazyLayout = _asSliver && !_hasInlineMedia;
    final anchor = widget.findAnchor;
    final htmlKey = _htmlKey;
    Widget part(String source) => HtmlWidget(
          source,
          key: htmlKey,
          renderMode:
              _asSliver && !lazyLayout ? RenderMode.column : widget.renderMode,
          rebuildTriggers: [
            theme.accentColor,
            theme.secondaryTextColor,
            theme.secondaryBackgroundColor,
            theme.separatorColor
          ],
          factoryBuilder: _ArticleWidgetFactory.new,
          // Document parsing for long HTML runs on a background isolate
          // (`compute`); the page chrome paints first and the text follows. The
          // root build tree is reported as a synthetic `<root>` element, so that
          // case gets a blank placeholder instead of the default animated spinner
          // (a spinner mid-article repaints while parsing). Embedded media keep the
          // default loading widget.
          onLoadingBuilder: (context, element, loadingProgress) =>
              element.localName == 'root' ? const SizedBox.shrink() : null,
          customStylesBuilder: (element) {
            final spoken = widget.spokenSentence;
            if (spoken != null &&
                element.id == NarrationDocument.anchor(spoken)) {
              _followSentence();
            }
            if (anchor != null && element.id == anchor && htmlKey != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) async {
                if (!mounted || _htmlKey != htmlKey) return;
                final found =
                    await htmlKey.currentState?.scrollToAnchor(anchor);
                if (mounted && _htmlKey == htmlKey && found != true) {
                  widget.onAnchorMiss?.call();
                }
              });
            }
            return _buildCustomStyles(element, theme);
          },
          onTapUrl: (url) {
            if ((anchor != null && url == '#$anchor') ||
                (widget.spokenSentence != null &&
                    url ==
                        '#${NarrationDocument.anchor(widget.spokenSentence!)}')) {
              return false;
            }
            _handleUrlTap(url);
            return true;
          },
          onTapImage: (imageMetadata) {
            final src = imageMetadata.sources.firstOrNull?.url;
            if (src != null && widget.onImageTap != null) {
              widget.onImageTap!(src);
            }
          },
        );

    final parts = _parts;
    Widget html = parts == null
        ? part(displayContent)
        : SliverMainAxisGroup(
            slivers: [part(parts.$1), part(parts.$2)],
          );
    // HtmlWidget reparses on textStyle changes. Inherited styles instead
    // update the mounted paragraphs, including the current speech marker.
    html = DefaultTextStyle.merge(
      style: (widget.layout?.textStyle ?? const TextStyle()).copyWith(
          fontSize: widget.fontSize,
          height: widget.lineHeight,
          color: theme.primaryTextColor),
      child: _ArticleStyle(
          layout: widget.layout,
          cover: widget.layout?.enabled(LayoutOption.cover) == true
              ? widget.cover
              : null,
          articleUrl: widget.articleUrl,
          child: html),
    );
    if (widget.spokenSentence case final index?) {
      html = NarrationFocus(index: index, color: _speechColor, child: html);
    }
    if (lazyLayout) {
      return SliverCrossAxisGroup(slivers: [
        SliverConstrainedCrossAxis(maxExtent: widget.maxWidth, sliver: html),
      ]);
    }

    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: html,
    );
    return _asSliver
        ? SliverToBoxAdapter(
            child: Align(alignment: Alignment.topCenter, child: content))
        : content;
  }

  /// Builds custom CSS-like styles for HTML elements.
  Map<String, String>? _buildCustomStyles(
    dom.Element element,
    ReederThemeData theme,
  ) {
    final tag = element.localName;

    switch (tag) {
      case 'a':
        return {
          'color': _colorToHex(theme.accentColor),
          'text-decoration': 'none',
        };
      case 'blockquote':
        return {
          'border-left': '3px solid ${_colorToHex(theme.separatorColor)}',
          'padding-left': '${AppDimensions.spacing}px',
          'margin-left': '0',
          'color': _colorToHex(theme.secondaryTextColor),
          'font-style': 'italic',
        };
      case 'code':
        return {
          'background-color': _colorToHex(theme.secondaryBackgroundColor),
          'padding': '2px 6px',
          'border-radius': '4px',
          'font-size': '0.9em',
          'font-family': 'monospace',
        };
      case 'pre':
        return {
          'background-color': _colorToHex(theme.secondaryBackgroundColor),
          'padding': '${AppDimensions.spacingM}px',
          'border-radius': '${AppDimensions.radiusM}px',
          'font-size': '0.85em',
          'font-family': 'monospace',
          'white-space': 'pre',
        };
      case 'img':
        return {
          'max-width': '100%',
          'border-radius': '${AppDimensions.radiusM}px',
          'margin': '${AppDimensions.spacingS}px 0',
        };
      case 'h1':
        return {
          'font-size': '1.5em',
          'font-weight': '700',
          'margin-top': '${AppDimensions.spacingXL}px',
          'margin-bottom': '${AppDimensions.spacingS}px',
        };
      case 'h2':
        return {
          'font-size': '1.3em',
          'font-weight': '600',
          'margin-top': '${AppDimensions.spacingXL}px',
          'margin-bottom': '${AppDimensions.spacingS}px',
        };
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        return {
          'font-size': tag == 'h3' ? '1.15em' : '1.05em',
          'font-weight': '600',
          'margin-top': '${AppDimensions.spacing}px',
          'margin-bottom': '${AppDimensions.spacingXS}px',
        };
      case 'figure':
        return {
          'margin': '${AppDimensions.spacing}px 0',
          'text-align': 'center',
        };
      case 'figcaption':
        return {
          'font-size': '0.85em',
          'color': _colorToHex(theme.secondaryTextColor),
          'text-align': 'center',
          'margin-top': '${AppDimensions.spacingXS}px',
        };
      case 'table':
        return {
          'border-collapse': 'collapse',
          'width': '100%',
          'margin': '${AppDimensions.spacing}px 0',
        };
      case 'th':
        return {
          'border': '1px solid ${_colorToHex(theme.separatorColor)}',
          'padding': '${AppDimensions.spacingS}px',
          'font-weight': '600',
          'background-color': _colorToHex(theme.secondaryBackgroundColor),
        };
      case 'td':
        return {
          'border': '1px solid ${_colorToHex(theme.separatorColor)}',
          'padding': '${AppDimensions.spacingS}px',
        };
      case 'hr':
        return {
          'border': 'none',
          'border-top': '1px solid ${_colorToHex(theme.separatorColor)}',
          'margin': '${AppDimensions.spacingXL}px 0',
        };
      default:
        return null;
    }
  }

  /// Converts a Color to a hex string for CSS.
  String _colorToHex(Color color) {
    return '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
  }

  /// Handles URL taps by launching the URL.
  Future<void> _handleUrlTap(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

/// Isolate entry point for the Bionic Reading transform.
///
/// Must be a top-level function: `compute` rejects closures and static methods.
String _applyBionicReading(String html) => BionicReading.applyToHtml(html);

/// Custom [WidgetFactory] that takes over `<img>` rendering.
///
/// The default factory from `flutter_widget_from_html` builds a
/// `CachedNetworkImage` with no decode-size cap, so full-resolution photos
/// (e.g. 3000x4000) are decoded into memory as-is. It also shows an
/// indeterminate [CircularProgressIndicator] per pending image, which keeps
/// repainting the whole article. Both are replaced by [_ArticleImage].
class _ArticleStyle extends InheritedWidget {
  const _ArticleStyle(
      {required this.layout,
      required this.cover,
      required this.articleUrl,
      required super.child});
  final ReadingLayout? layout;
  final String? cover;
  final String? articleUrl;
  @override
  bool updateShouldNotify(_ArticleStyle oldWidget) =>
      oldWidget.layout != layout ||
      oldWidget.cover != cover ||
      oldWidget.articleUrl != articleUrl;
}

class _ArticleWidgetFactory extends WidgetFactory {
  static final _chinese = RegExp(r'[\u3400-\u9fff]');
  static final _paragraph = BuildOp(onRenderBlock: (tree, placeholder) {
    final element = tree.element;
    return placeholder.wrapWith((context, child) {
      final style =
          context.dependOnInheritedWidgetOfExactType<_ArticleStyle>()!;
      final layout = style.layout;
      if (element.attributes.containsKey('data-reeder-photo')) return child;
      final gap = layout?[LayoutOption.gap].toDouble() ?? 16;
      if (showCoverAfter(element, style.cover, style.articleUrl)) {
        final source = Uri.tryParse(style.articleUrl ?? '')
                ?.resolve(style.cover!)
                .toString() ??
            style.cover!;
        child =
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          child,
          SizedBox(height: gap),
          ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: _ArticleImage(url: source)),
        ]);
      }
      return Padding(padding: EdgeInsets.only(bottom: gap), child: child);
    });
  });

  bool _plainParagraph(dom.Element element) {
    for (var parent = element.parent; parent != null; parent = parent.parent) {
      if (const {'li', 'blockquote', 'pre', 'figcaption', 'td', 'th'}
          .contains(parent.localName)) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget? buildText(
      BuildTree tree, InheritedProperties resolved, InlineSpan text) {
    final layout = resolved.get<_ArticleStyle>()?.layout;
    if (layout != null &&
        tree.element.localName == 'p' &&
        (layout.enabled(LayoutOption.indent) ||
            layout.enabled(LayoutOption.justify)) &&
        _chinese.hasMatch(text.toPlainText()) &&
        _plainParagraph(tree.element)) {
      if (layout.enabled(LayoutOption.justify)) {
        resolved = resolved.copyWith(value: TextAlign.justify);
      }
      if (layout.enabled(LayoutOption.indent)) {
        text = TextSpan(children: [
          WidgetSpan(
              child: SizedBox(
                  width: (resolved.prepareTextStyle().fontSize ??
                          layout.fontSize) *
                      2)),
          text
        ]);
      }
    }
    return super.buildText(tree, resolved, text);
  }

  @override
  Iterable<dynamic> getDependencies(BuildContext context) => [
        ...super.getDependencies(context),
        context.dependOnInheritedWidgetOfExactType<_ArticleStyle>()!,
        if (context.dependOnInheritedWidgetOfExactType<NarrationFocus>()
            case final focus?)
          focus,
      ];

  static final _noMargin = BuildOp(defaultStyles: (_) => const {'margin': '0'});
  static final _sourceStyle = RegExp(
    r'(^|;)\s*(?:color|background-color|font-size|font-family|line-height|letter-spacing|text-indent|margin(?:-top|-bottom)?)\s*:[^;]*',
    caseSensitive: false,
  );

  @override
  void parse(BuildTree tree) {
    final element = tree.element;
    final attrs = element.attributes;
    if (element.localName == 'p') {
      tree.register(_paragraph);
      // Plain paragraphs already have block layout and our own spacing.
      // Avoid parsing two sets of CSS margins per paragraph in long feeds.
      if (attrs.isEmpty ||
          (attrs.length == 1 && attrs.containsKey('data-reeder-photo'))) {
        return;
      }
      tree.register(_noMargin);
    }
    if (attrs['style'] case final String style) {
      if (const {
        'p',
        'div',
        'section',
        'article',
        'a',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'blockquote',
        'li'
      }.contains(element.localName)) {
        attrs['style'] = style.replaceAll(_sourceStyle, '');
      }
    }
    super.parse(tree);
    final marker = tree.element.attributes['data-reeder-speech'];
    if (marker == null) return;
    tree.inherit<String>((resolved, id) {
      final focus = resolved.get<NarrationFocus>();
      if (focus == null || id != '${focus.index}') return resolved;
      return resolved.copyWith(style: TextStyle(backgroundColor: focus.color));
    }, marker);
  }

  @override
  Widget? buildHorizontalScrollView(BuildTree tree, Widget child) {
    final scroll = super.buildHorizontalScrollView(tree, child);
    if (tree.element.localName != 'pre' || scroll == null) return scroll;
    // Keep the copy control outside the horizontally scrolling code.
    return Builder(builder: (context) {
      final l = AppLocalizations.of(context);
      if (l == null) return scroll;
      return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        CupertinoButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: tree.element.text));
            if (context.mounted) ReederToast.show(context, l.codeCopied);
          },
          child: Text(l.copyCode),
        ),
        Align(alignment: AlignmentDirectional.centerStart, child: scroll),
      ]);
    });
  }

  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final url = src.url;
    final isRemote = url.startsWith('http://') || url.startsWith('https://');
    // SVG needs the dedicated factory (vector, no raster decode).
    final isSvg = url.toLowerCase().contains('.svg');
    if (!isRemote || isSvg) return super.buildImageWidget(tree, src);

    return _ArticleImage(
      url: url,
      width: src.width,
      height: src.height,
      alt: src.image?.alt,
    );
  }
}

/// A single article image that loads independently of the text flow.
///
/// Behaviour:
/// - Decode width is capped to the visible content width * device pixel ratio,
///   so a 12 MP photo never becomes a 48 MB bitmap.
/// - Space is reserved with a static placeholder of the theme background, so
///   no animated spinner repaints the article while the bytes arrive.
/// - Shares the same disk-cache setting and size cap as list thumbnails.
class _ArticleImage extends ConsumerWidget {
  const _ArticleImage({
    required this.url,
    this.width,
    this.height,
    this.alt,
  });

  final String url;
  final double? width;
  final double? height;
  final String? alt;

  /// Hard ceiling on the decoded bitmap width.
  static const int _maxDecodeWidth = 2400;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ReederTheme.of(context);
    final imageProvider = reederImageProvider(ref, url);
    final maxContentWidth = ref.watch(maxContentWidthProvider);

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final logicalWidth =
        viewportWidth < maxContentWidth ? viewportWidth : maxContentWidth;
    final decodeWidth =
        (logicalWidth * dpr).round().clamp(160, _maxDecodeWidth);

    // The HTML factory reserves the declared size when it is available.
    final hasDeclaredSize =
        width != null && height != null && width! > 0 && height! > 0;
    final background = ColoredBox(color: theme.secondaryBackgroundColor);
    final placeholder = hasDeclaredSize
        ? background
        : AspectRatio(
            aspectRatio: AppDimensions.imageAspectRatio,
            child: background,
          );

    // Replace the placeholder on the first decoded frame. Crossfading keeps
    // the placeholder in layout and schedules extra paints during a scroll.
    final image = Image(
      image: ResizeImage(imageProvider, width: decodeWidth),
      width: double.infinity,
      fit: BoxFit.fitWidth,
      filterQuality: imageProvider is NetworkImage
          ? FilterQuality.medium
          : FilterQuality.low,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, _) =>
          frame == null ? placeholder : child,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );

    final label = alt;
    return label == null || label.isEmpty
        ? image
        : Semantics(image: true, label: label, child: image);
  }
}
