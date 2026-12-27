import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart';
import '../../data/services/image_cache_manager.dart';
import '../../shared/providers/settings_provider.dart';
import 'image_ocr_page.dart';

/// Full-screen image viewer with pinch-to-zoom and swipe navigation.
///
/// Features:
/// - Hero animation transition (300ms)
/// - Pinch-to-zoom with InteractiveViewer
/// - Left/right swipe to navigate between images
/// - Tap to toggle UI visibility
/// - Swipe down to dismiss
class ImageViewerPage extends ConsumerStatefulWidget {
  /// List of image URLs to display.
  final List<String> imageUrls;

  final FeedItem? article;

  /// Optional captions aligned with [imageUrls].
  final List<String?> imageCaptions;

  /// Index of the initially displayed image.
  final int initialIndex;

  /// Optional hero tag for transition animation.
  final String? heroTag;

  const ImageViewerPage({
    super.key,
    required this.imageUrls,
    this.article,
    this.initialIndex = 0,
    this.imageCaptions = const [],
    this.heroTag,
  });

  @override
  ConsumerState<ImageViewerPage> createState() => _ImageViewerPageState();
}

enum _ViewerMode { paged, grid, continuous }

class _ImageViewerPageState extends ConsumerState<ImageViewerPage>
    with SingleTickerProviderStateMixin {
  late PageController _pageController;
  late ScrollController _continuousController;
  late int _currentIndex;
  bool _showUI = true;
  bool _isZoomed = false;
  _ViewerMode _mode = _ViewerMode.paged;
  _ViewerMode _modeBeforeGrid = _ViewerMode.paged;
  bool _restoringPaged = false;
  bool _restoringContinuous = false;
  late AnimationController _uiAnimController;
  late Animation<double> _uiOpacity;

  // For swipe-to-dismiss
  double _dragOffset = 0;
  double _dragScale = 1.0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _continuousController = ScrollController();
    _continuousController.addListener(_onContinuousScroll);

    _uiAnimController = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
      value: 1.0,
    );
    _uiOpacity = CurvedAnimation(
      parent: _uiAnimController,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    _continuousController.dispose();
    _uiAnimController.dispose();
    super.dispose();
  }

  void _toggleUI() {
    setState(() {
      _showUI = !_showUI;
      if (_showUI) {
        _uiAnimController.forward();
      } else {
        _uiAnimController.reverse();
      }
    });
  }

  void _onPageChanged(int index) {
    if (_restoringPaged) return;
    setState(() {
      _currentIndex = index;
      _isZoomed = false;
    });
  }

  void _onContinuousScroll() {
    if (_restoringContinuous || !_continuousController.hasClients) return;
    final viewport = _continuousController.position.viewportDimension;
    if (viewport <= 0 || widget.imageUrls.isEmpty) return;
    var index = (_continuousController.offset / viewport).round();
    if (index < 0) index = 0;
    if (index >= widget.imageUrls.length) index = widget.imageUrls.length - 1;
    if (index != _currentIndex) {
      setState(() {
        _currentIndex = index;
        _isZoomed = false;
      });
    }
  }

  void _onZoomChanged(int index, bool isZoomed) {
    if (index == _currentIndex && _isZoomed != isZoomed) {
      setState(() => _isZoomed = isZoomed);
    }
  }

  String _captionAt(int index) => index < widget.imageCaptions.length
      ? widget.imageCaptions[index] ?? ''
      : '';

  void _switchMode(_ViewerMode next) {
    if (_mode == next) return;
    _prepareMode(next);
    setState(() {
      _mode = next;
      _isZoomed = false;
      _dragOffset = 0;
      _dragScale = 1.0;
    });
    _restorePosition(next);
  }

  void _toggleGrid() {
    if (_mode == _ViewerMode.grid) {
      _switchMode(_modeBeforeGrid);
    } else {
      _modeBeforeGrid = _mode;
      _switchMode(_ViewerMode.grid);
    }
  }

  void _toggleContinuous() {
    _switchMode(_mode == _ViewerMode.continuous
        ? _ViewerMode.paged
        : _ViewerMode.continuous);
  }

  void _selectFromGrid(int index) {
    _currentIndex = index;
    _prepareMode(_modeBeforeGrid);
    setState(() {
      _isZoomed = false;
      _mode = _modeBeforeGrid;
    });
    _restorePosition(_mode);
  }

  void _prepareMode(_ViewerMode mode) {
    if (mode == _ViewerMode.paged) {
      _pageController.dispose();
      _pageController = PageController(initialPage: _currentIndex);
    } else if (mode == _ViewerMode.continuous) {
      _continuousController.dispose();
      _continuousController = ScrollController(
        initialScrollOffset: _currentIndex * MediaQuery.sizeOf(context).height,
      )..addListener(_onContinuousScroll);
    }
  }

  void _restorePosition(_ViewerMode mode) {
    if (mode == _ViewerMode.grid) return;
    if (mode == _ViewerMode.paged) _restoringPaged = true;
    if (mode == _ViewerMode.continuous) _restoringContinuous = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mode != mode) {
        _restoringPaged = false;
        _restoringContinuous = false;
        return;
      }
      if (mode == _ViewerMode.paged) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(_currentIndex);
        }
        _restoringPaged = false;
      } else if (mode == _ViewerMode.continuous) {
        if (_continuousController.hasClients) {
          _continuousController.jumpTo(
            _currentIndex * _continuousController.position.viewportDimension,
          );
        }
        _restoringContinuous = false;
      }
    });
  }

  void _openOcr(bool cacheImages, CacheManager cacheManager) {
    final url = widget.imageUrls[_currentIndex];
    final ImageProvider image;
    if (cacheImages) {
      image = CachedNetworkImageProvider(url, cacheManager: cacheManager);
    } else {
      image = NetworkImage(url);
    }
    Navigator.of(context).push(CupertinoPageRoute<void>(
      builder: (_) => ImageOcrPage(image: image, article: widget.article),
    ));
  }

  void _showPage(int index) {
    if (index < 0 || index >= widget.imageUrls.length) return;
    if (_mode == _ViewerMode.continuous && _continuousController.hasClients) {
      _continuousController.animateTo(
        index * _continuousController.position.viewportDimension,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      return;
    }
    if (!_pageController.hasClients) return;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final cacheImages = ref.watch(cacheImagesProvider);
    final cacheManager = ref.read(reederImageCacheManagerProvider);

    return ColoredBox(
      color: const Color(0xFF000000),
      child: Stack(
        children: [
          // Image page view with swipe-to-dismiss
          GestureDetector(
            onTap: _toggleUI,
            onVerticalDragUpdate: _mode == _ViewerMode.paged
                ? (details) {
                    setState(() {
                      _dragOffset += details.delta.dy;
                      _dragScale =
                          (1 - (_dragOffset.abs() / 500)).clamp(0.5, 1.0);
                    });
                  }
                : null,
            onVerticalDragEnd: _mode == _ViewerMode.paged
                ? (details) {
                    if (_dragOffset.abs() > 100) {
                      // Dismiss
                      if (context.canPop()) {
                        context.pop();
                      }
                    } else {
                      setState(() {
                        _dragOffset = 0;
                        _dragScale = 1.0;
                      });
                    }
                  }
                : null,
            child: Transform.translate(
              offset: Offset(0, _dragOffset),
              child: Transform.scale(
                scale: _dragScale,
                child: _mode == _ViewerMode.grid
                    ? GridView.builder(
                        padding: EdgeInsets.fromLTRB(
                            8,
                            mediaQuery.padding.top + 64,
                            8,
                            mediaQuery.padding.bottom + 24),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 6,
                                mainAxisSpacing: 6),
                        itemCount: widget.imageUrls.length,
                        itemBuilder: (context, index) => GestureDetector(
                          onTap: () => _selectFromGrid(index),
                          behavior: HitTestBehavior.opaque,
                          child: CachedNetworkImage(
                            imageUrl: widget.imageUrls[index],
                            fit: BoxFit.cover,
                            cacheManager: cacheManager,
                            errorWidget: (_, __, ___) =>
                                const ColoredBox(color: Color(0xFF333333)),
                          ),
                        ),
                      )
                    : _mode == _ViewerMode.continuous
                        ? LayoutBuilder(
                            builder: (context, constraints) => ListView.builder(
                              controller: _continuousController,
                              itemExtent: constraints.maxHeight,
                              itemCount: widget.imageUrls.length,
                              itemBuilder: (context, index) => Center(
                                child: _buildViewerImage(
                                  imageUrl: widget.imageUrls[index],
                                  cacheImages: cacheImages,
                                  cacheManager: cacheManager,
                                ),
                              ),
                            ),
                          )
                        : PageView.builder(
                            controller: _pageController,
                            physics: _isZoomed
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            onPageChanged: _onPageChanged,
                            itemCount: widget.imageUrls.length,
                            itemBuilder: (context, index) {
                              return _ZoomableImage(
                                imageUrl: widget.imageUrls[index],
                                heroTag: index == widget.initialIndex
                                    ? widget.heroTag
                                    : null,
                                cacheImages: cacheImages,
                                cacheManager: cacheManager,
                                onSwipe: (direction) =>
                                    _showPage(index + direction),
                                onZoomChanged: (isZoomed) =>
                                    _onZoomChanged(index, isZoomed),
                              );
                            },
                          ),
              ),
            ),
          ),

          // Top bar (close button)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FadeTransition(
              opacity: _uiOpacity,
              child: Container(
                padding: EdgeInsets.only(
                  top: mediaQuery.padding.top + AppDimensions.spacingS,
                  left: AppDimensions.spacing,
                  right: AppDimensions.spacing,
                  bottom: AppDimensions.spacingS,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x80000000),
                      Color(0x00000000),
                    ],
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Close button
                    GestureDetector(
                      onTap: () {
                        if (context.canPop()) context.pop();
                      },
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(AppDimensions.spacingS),
                        child: Text(
                          '✕',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w300,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),

                    // Page indicator
                    if (widget.imageUrls.length > 1)
                      Text(
                        '${_currentIndex + 1} / ${widget.imageUrls.length}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),

                    if (_mode != _ViewerMode.grid &&
                        widget.imageUrls.isNotEmpty &&
                        !kIsWeb &&
                        (defaultTargetPlatform == TargetPlatform.android ||
                            defaultTargetPlatform == TargetPlatform.iOS))
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: !_showUI
                            ? null
                            : () => _openOcr(cacheImages, cacheManager),
                        child: Icon(
                          CupertinoIcons.doc_text_viewfinder,
                          color: CupertinoColors.white,
                          semanticLabel:
                              Localizations.localeOf(context).languageCode ==
                                      'zh'
                                  ? '框选识别文字'
                                  : 'Recognize selected text',
                        ),
                      ),

                    // Continuous mode
                    GestureDetector(
                      onTap: _toggleContinuous,
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(AppDimensions.spacingS),
                        child: Text('↕',
                            style: TextStyle(
                                fontSize: 21, color: Color(0xFFFFFFFF))),
                      ),
                    ),

                    // Grid mode
                    GestureDetector(
                      onTap: _toggleGrid,
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(AppDimensions.spacingS),
                        child: Text('▦',
                            style: TextStyle(
                                fontSize: 23, color: Color(0xFFFFFFFF))),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
          ),

          // Current image caption
          if (_captionAt(_currentIndex).isNotEmpty)
            Positioned(
              left: AppDimensions.spacing,
              right: AppDimensions.spacing,
              bottom: mediaQuery.padding.bottom + AppDimensions.spacingL + 18,
              child: FadeTransition(
                opacity: _uiOpacity,
                child: Text(
                  _captionAt(_currentIndex),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 13,
                    shadows: [Shadow(blurRadius: 3, color: Color(0xFF000000))],
                  ),
                ),
              ),
            ),

          // Bottom page dots
          if (widget.imageUrls.length > 1)
            Positioned(
              bottom: mediaQuery.padding.bottom + AppDimensions.spacing,
              left: 0,
              right: 0,
              child: FadeTransition(
                opacity: _uiOpacity,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    widget.imageUrls.length,
                    (index) => AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: index == _currentIndex ? 8 : 6,
                      height: index == _currentIndex ? 8 : 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: index == _currentIndex
                            ? const Color(0xFFFFFFFF)
                            : const Color(0x80FFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A single zoomable image with InteractiveViewer.
class _ZoomableImage extends StatefulWidget {
  final String imageUrl;
  final String? heroTag;
  final bool cacheImages;
  final CacheManager? cacheManager;
  final ValueChanged<int> onSwipe;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomableImage({
    required this.imageUrl,
    this.heroTag,
    required this.cacheImages,
    required this.cacheManager,
    required this.onSwipe,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  static const double _doubleTapScale = 2.5;

  final _transformation = TransformationController();
  bool _canSwipe = false;
  Offset _swipeDelta = Offset.zero;
  Offset _doubleTapPosition = Offset.zero;

  bool get _isZoomed => _transformation.value.getMaxScaleOnAxis() > 1.01;

  @override
  void initState() {
    super.initState();
    _transformation.addListener(_reportZoom);
  }

  void _reportZoom() => widget.onZoomChanged(_isZoomed);

  void _onDoubleTap() {
    if (_isZoomed) {
      _transformation.value = Matrix4.identity();
      return;
    }
    // Keep the tapped scene point under the finger while scaling.
    final scenePoint = _transformation.toScene(_doubleTapPosition);
    _transformation.value = Matrix4.translationValues(
      _doubleTapPosition.dx,
      _doubleTapPosition.dy,
      0,
    )
      ..multiply(Matrix4.diagonal3Values(_doubleTapScale, _doubleTapScale, 1))
      ..multiply(Matrix4.translationValues(-scenePoint.dx, -scenePoint.dy, 0));
  }

  @override
  void dispose() {
    _transformation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget imageWidget = Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: (details) =>
            _doubleTapPosition = details.localPosition,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _transformation,
          minScale: 0.5,
          maxScale: 4.0,
          onInteractionStart: (details) {
            _canSwipe = details.pointerCount == 1 && !_isZoomed;
            _swipeDelta = Offset.zero;
          },
          onInteractionUpdate: (details) {
            if (details.pointerCount != 1 || details.scale != 1) {
              _canSwipe = false;
            }
            if (_canSwipe) _swipeDelta += details.focalPointDelta;
          },
          onInteractionEnd: (_) {
            // InteractiveViewer may win the horizontal gesture even at fit size.
            if (_canSwipe &&
                _swipeDelta.dx.abs() >= 48 &&
                _swipeDelta.dx.abs() > _swipeDelta.dy.abs()) {
              widget.onSwipe(_swipeDelta.dx < 0 ? 1 : -1);
            }
          },
          child: _buildViewerImage(
            imageUrl: widget.imageUrl,
            cacheImages: widget.cacheImages,
            cacheManager: widget.cacheManager,
          ),
        ),
      ),
    );

    // Wrap with Hero if tag is provided
    if (widget.heroTag != null) {
      imageWidget = Hero(
        tag: widget.heroTag!,
        flightShuttleBuilder: (_, animation, __, ___, ____) {
          return AnimatedBuilder(
            animation: animation,
            builder: (context, child) => imageWidget,
          );
        },
        child: imageWidget,
      );
    }

    return imageWidget;
  }
}

Widget _buildViewerImage({
  required String imageUrl,
  required bool cacheImages,
  required CacheManager? cacheManager,
}) {
  if (cacheImages) {
    return CachedNetworkImage(
      imageUrl: imageUrl,
      cacheManager: cacheManager,
      fit: BoxFit.contain,
      placeholder: (_, __) => const Center(
        child: Text(
          '⏳',
          style: TextStyle(fontSize: 32),
        ),
      ),
      errorWidget: (_, __, ___) => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('❌', style: TextStyle(fontSize: 32)),
            SizedBox(height: 8),
            Text(
              'Failed to load image',
              style: TextStyle(
                color: Color(0x80FFFFFF),
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
  return Image.network(
    imageUrl,
    fit: BoxFit.contain,
    loadingBuilder: (context, child, progress) => progress == null
        ? child
        : const Center(
            child: Text(
              '⏳',
              style: TextStyle(fontSize: 32),
            ),
          ),
    errorBuilder: (_, __, ___) => const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('❌', style: TextStyle(fontSize: 32)),
          SizedBox(height: 8),
          Text(
            'Failed to load image',
            style: TextStyle(
              color: Color(0x80FFFFFF),
              fontSize: 14,
            ),
          ),
        ],
      ),
    ),
  );
}
