import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/constants/app_durations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/light_theme.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/error_state.dart';
import '../../shared/widgets/shimmer_loading.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../article_list/article_list_controller.dart';
import '../article_list/widgets/article_shortcut_actions.dart';
import '../excerpts/excerpts.dart';
import '../excerpts/article_selection.dart';
import '../history/reading_history.dart';
import '../image_viewer/image_viewer_page.dart';
import '../podcast_player/episode_actions.dart';
import '../media/media_launcher.dart';
import '../podcast_player/podcast_controller.dart';
import 'reading_layout.dart';
import 'widgets/reading_layout_panel.dart';
import 'narration.dart';
import 'narration_queue_page.dart';
import 'narration_document.dart';
import 'article_archive_page.dart';
import 'article_detail_controller.dart';
import 'article_find_scroll.dart';
import 'article_outline.dart';
import 'article_photos.dart';
import 'widgets/article_find.dart';
import 'widgets/article_outline_sheet.dart';
import 'widgets/article_summary_sheet.dart';
import 'widgets/article_header.dart';
import 'widgets/reader_suggestion.dart';
import 'widgets/reading_progress.dart';
import 'widgets/reading_focus_overlay.dart';
import 'widgets/article_content_view.dart';
import 'widgets/article_action_bar.dart';
import 'article_paging_preference.dart';
import 'widgets/article_paging.dart';
import 'widgets/narration_controls.dart';
import 'widgets/reading_shortcuts.dart';
import 'widgets/voice_picker.dart';

/// The article detail page for reading a single article.
///
/// Features:
/// - Article header with hero image, title, source, date
/// - HTML content rendering
/// - Reading actions and navigation to the next article
/// - Persistent navigation outside fullscreen reading
/// - Left swipe to load next article
/// - Right swipe (edge gesture) to go back
class ArticleDetailPage extends ConsumerStatefulWidget {
  /// The article ID to display.
  final int articleId;

  /// The timeline ID (for navigating to next/previous articles).
  final String timelineId;

  /// When true, force reader view on initially (used when opening from
  /// `ViewerType.reader` in [launchMedia]).
  final bool forceReader;
  final String? findText;
  final int? excerptId;
  final int? queueScope;

  const ArticleDetailPage({
    super.key,
    required this.articleId,
    required this.timelineId,
    this.forceReader = false,
    this.findText,
    this.excerptId,
    this.queueScope,
  });

  @override
  ConsumerState<ArticleDetailPage> createState() => _ArticleDetailPageState();
}

class _ArticleDetailPageState extends ConsumerState<ArticleDetailPage> {
  final _bodyKey = GlobalKey();
  final _progress = GlobalKey<ReadingProgressState>();
  ReadingLayout? _preview;

  void _showLayout() => showReadingLayout(context, ref,
      onPreview: (value) => setState(() => _preview = value));

  bool get _compactTools =>
      MediaQuery.sizeOf(context).width <= 340 ||
      MediaQuery.textScalerOf(context).scale(16) > 22;
  late final _findController = TextEditingController(text: widget.findText);
  late String? _query = widget.findText;
  Timer? _debounce;
  ArticleMatches? _matches;
  final _findScroll = FindScrollMemory();
  List<Excerpt>? _highlights;
  String? _markedSource;
  (String, String?)? _marked;
  late int? _target = widget.excerptId;

  Future<void> _chooseExcerpt(
      ArticleDetailState state, List<Excerpt> entries) async {
    final entry = await chooseHighlight(context, ref, entries);
    if (entry == null || !mounted) return;
    if (entry.reader != state.isReaderView) {
      await ref
          .read(articleDetailControllerProvider(
              (widget.articleId, widget.timelineId)).notifier)
          .toggleReaderView();
      if (!mounted) return;
    }
    setState(() {
      _target = entry.id;
      _markedSource = null;
    });
  }

  void _moveHit(int delta) {
    final matches = _matches!;
    setState(() {
      _outlineAnchor = null;
      matches.move(delta);
    });
    if (matches.inTitle && _scrollController.hasClients)
      _scrollController.jumpTo(0);
    // Narration already speaks the article, so never talk over it.
    if (matches.count > 0 && ref.read(narrationProvider) == null) {
      announceReading(
          context,
          readingText(context,
              '第 ${matches.index + 1} 个匹配，共 ${matches.count} 个',
              'Result ${matches.index + 1} of ${matches.count}'));
    }
  }

  /// Moves one screen: a page while paging, otherwise 90% of the viewport.
  void _stepScreen(int direction, {required bool paging}) {
    if (paging) {
      _paging.currentState?.turn(direction);
      return;
    }
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    position.pointerScroll(direction * position.viewportDimension * .9);
  }

  String _visibleContent(ArticleDetailState state) => state.isReaderView
      ? state.readerContent ?? state.displayContent
      : state.displayContent;

  Future<void> _showSummary(ArticleDetailState state, String content) async {
    _progress.currentState?.stopAutoScroll();
    final matches =
        await showArticleSummary(context, state.article.title, content);
    if (!mounted || matches == null) return;
    final current = ref
        .read(articleDetailControllerProvider((widget.articleId, widget.timelineId)))
        .valueOrNull;
    if (current == null ||
        current.isReaderLoading ||
        current.article.id != state.article.id ||
        current.isReaderView != state.isReaderView ||
        current.article.title != matches.title ||
        _visibleContent(current) != content) {
      ReederToast.show(context, AppLocalizations.of(context)!.noArticleHit);
      return;
    }
    _openFind();
    _findController.text = matches.query;
    setState(() {
      _query = matches.query;
      _matches = matches;
    });
  }

  void _openFind() {
    if (_query == null) _toggleFind();
  }

  void _escape() {
    if (_query != null) {
      _toggleFind();
    } else if (_readingFocus) {
      setState(() => _readingFocus = false);
    } else if (_isFullscreen) {
      _toggleFullscreen();
    }
  }

  void _toggleFind() {
    _progress.currentState?.stopAutoScroll();
    if (_query == null) {
      _findScroll.remember(_scrollController);
      unawaited(_narration?.stopArticle(widget.articleId));
    } else {
      _findScroll.restore(_scrollController);
    }
    _debounce?.cancel();
    _findController.clear();
    setState(() {
      _query = _query == null ? '' : null;
      _matches = null;
    });
  }

  final ScrollController _scrollController = ScrollController();
  final FocusNode _shortcutFocus =
      FocusNode(debugLabel: 'article reading shortcuts');
  double _dragStartX = 0.0;
  final _paging = GlobalKey<ArticlePagingState>();
  bool _isFullscreen = false;
  bool _readingFocus = false;
  ArticleOutline? _outline;
  String? _outlineSource;
  String? _outlineAnchor;

  Future<void> _loadOutline(String source) async {
    // Paint the lead before scanning the full document for headings.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || source != _outlineSource) return;
    final long = source.length >= 20000;
    if (long) {
      // Let the route finish before starting a second parse of long HTML.
      final animation = ModalRoute.of(context)?.animation;
      while (animation?.status == AnimationStatus.forward) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || source != _outlineSource) return;
      }
    }
    final outline = long
        ? await compute(ArticleOutline.parse, source)
        : ArticleOutline.parse(source);
    if (mounted && source == _outlineSource && outline.entries.isNotEmpty) {
      setState(() => _outline = outline);
    }
  }
  final _exitVisible = ValueNotifier(false);
  Timer? _hideExit;
  bool _openingNext = false;
  bool _visitRecorded = false;

  /// Guards the force-reader toggle so it only fires once.
  bool _forceReaderApplied = false;

  @override
  void initState() {
    super.initState();

    // Start in fullscreen when the user made it the default.
    _isFullscreen =
        _query == null && ref.read(defaultFullscreenReadingProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final list = articleListControllerProvider(widget.timelineId);
      if (ref.exists(list))
        ref.read(list.notifier).openedArticle(widget.articleId);
      // Mark article as read when opened
      ref
          .read(articleDetailControllerProvider(
              (widget.articleId, widget.timelineId)).notifier)
          .markAsRead();
      if (_isFullscreen) _applyFullscreen(true);
    });
  }

  Narration? _narration;
  bool _queueStarted = false;

  bool get _queueActive =>
      mounted &&
      widget.queueScope == (ref.read(accountSwitchProvider) ?? 0) &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _advanceQueue() async {
    if (!_queueActive || _openingNext) return;
    _openingNext = true;
    try {
      await _narration?.stopArticle(widget.articleId);
      if (!_queueActive) return;
      final items = await ref.refresh(narrationQueueItemsProvider.future);
      if (!mounted || !_queueActive || ref.read(narrationProvider) != null)
        return;
      final index = items.indexWhere((item) => item.id == widget.articleId);
      if (index < 0 || index + 1 == items.length) {
        context.pop();
        return;
      }
      context.pushReplacement('/timeline/all/article/${items[index + 1].id}',
          extra: {'queueScope': widget.queueScope});
    } catch (_) {
      if (mounted)
        ReederToast.show(context, AppLocalizations.of(context)!.queueFailed);
    } finally {
      _openingNext = false;
    }
  }

  Future<void> _readAloud(String content,
      {int startIndex = 0, NarrationDocument? document}) async {
    _progress.currentState?.stopAutoScroll();
    final speech = ref.read(narrationProvider.notifier);
    _narration = speech;
    if (document == null &&
        ref.read(narrationProvider)?.id == widget.articleId) {
      await speech.stop();
      return;
    }
    final ok = await speech.read(
        widget.articleId,
        content,
        () async {
          if (mounted && ref.exists(podcastControllerProvider)) {
            await ref
                .read(podcastControllerProvider.notifier)
                .pauseForNarration();
          }
        },
        scope: ref.read(accountSwitchProvider) ?? 0,
        startIndex: startIndex,
        prepared: document,
        onCompleted: widget.queueScope == null ? null : _advanceQueue,
        onFallback: () {
          if (mounted)
            ReederToast.show(
                context, AppLocalizations.of(context)!.speechFallback);
        });
    if (!ok && mounted) {
      final text = AppLocalizations.of(context)!;
      ReederToast.show(
          context,
          speech.missingMandarin
              ? text.mandarinUnavailable
              : text.voiceUnavailable);
    }
  }

  Future<void> _readFromText(String content,
      [String? anchor, String? paragraph]) async {
    final visible = anchor ?? _progress.currentState?.visibleParagraphText;
    final document = NarrationDocument(content);
    final position =
        _scrollController.hasClients ? _scrollController.position : null;
    final fraction = position != null && position.maxScrollExtent > 0
        ? position.pixels / position.maxScrollExtent
        : 0.0;
    final start = visible == null
        ? null
        : document.indexOfText(visible,
            paragraph: paragraph, progress: fraction);
    if (start == null) {
      if (mounted) {
        ReederToast.show(
            context, AppLocalizations.of(context)!.narrationStartNotFound);
      }
      return;
    }
    await _readAloud(content, startIndex: start, document: document);
  }

  @override
  void dispose() {
    final speech = _narration;
    final id = widget.articleId;
    if (speech != null) scheduleMicrotask(() => speech.stopArticle(id));
    _hideExit?.cancel();
    _exitVisible.dispose();
    _findController.dispose();
    _debounce?.cancel();
    _scrollController.dispose();
    _shortcutFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _revealExit() {
    _exitVisible.value = true;
    _hideExit?.cancel();
    _hideExit =
        Timer(const Duration(seconds: 3), () => _exitVisible.value = false);
  }

  void _applyFullscreen(bool on) {
    if (on) {
      _revealExit();
    } else {
      _hideExit?.cancel();
    }
    SystemChrome.setEnabledSystemUIMode(
      on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _toggleFullscreen() {
    setState(() => _isFullscreen = !_isFullscreen);
    _applyFullscreen(_isFullscreen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final detailState = ref.watch(
        articleDetailControllerProvider((widget.articleId, widget.timelineId)));
    final preference = articlePagingProvider(
        detailState.valueOrNull?.article.accountId ?? 0);
    final pagedReading = ref.watch(preference).valueOrNull ?? false;
    ref.listen(preference, (_, value) {
      if (value.valueOrNull == true) _progress.currentState?.stopAutoScroll();
    });
    final readerActive = detailState.valueOrNull?.isReaderView ?? false;
    final narrating =
        ref.watch(narrationProvider.select((s) => s?.id == widget.articleId));
    final readerLoading =
        readerActive && (detailState.valueOrNull?.isReaderLoading ?? false);

    Widget fullscreenButton(
            String label, IconData icon, VoidCallback onPressed) =>
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.cardBackgroundColor,
            shape: BoxShape.circle,
            border: Border.all(color: theme.separatorColor),
          ),
          child: ReederButton.icon(
            label: label,
            icon: Icon(icon, color: theme.accentColor),
            onPressed: onPressed,
          ),
        );

    return PopScope<Object?>(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted && _isFullscreen) {
          _toggleFullscreen();
          return;
        }
        if (didPop && mounted) {
          final list = articleListControllerProvider(widget.timelineId);
          if (ref.exists(list)) {
            final controller = ref.read(list.notifier);
            final route = ModalRoute.of(context)!;
            unawaited(route.completed.then((_) => controller.finishReading()));
          }
        }
      },
      child: GestureDetector(
        onHorizontalDragDown: _onHorizontalDragDown,
        onHorizontalDragEnd: _onHorizontalDragEnd,
        child: ReederScaffold(
          useSafeAreaTop: !_isFullscreen,
          useSafeAreaBottom: !_isFullscreen,
          extendBodyBehindNavBar: _isFullscreen,
          navBar: _isFullscreen
              ? ValueListenableBuilder<bool>(
                  valueListenable: _exitVisible,
                  builder: (context, visible, _) => !visible &&
                          !MediaQuery.accessibleNavigationOf(context)
                      ? const SizedBox.shrink()
                      : SafeArea(
                          bottom: false,
                          minimum: const EdgeInsets.all(AppDimensions.spacingS),
                          child: Align(
                            alignment: Alignment.topRight,
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              if (!narrating &&
                                  !pagedReading &&
                                  _query == null &&
                                  !readerLoading &&
                                  detailState.valueOrNull != null &&
                                  resolveMediaKind(
                                          detailState.requireValue.article) ==
                                      MediaKind.article)
                                fullscreenButton(
                                    AppLocalizations.of(context)!.autoScroll,
                                    CupertinoIcons.arrow_down_circle,
                                    () => _progress.currentState
                                        ?.startAutoScroll()),
                              fullscreenButton(
                                  AppLocalizations.of(context)!.exitFullscreen,
                                  CupertinoIcons.fullscreen_exit,
                                  _toggleFullscreen),
                            ]),
                          ),
                        ),
                )
              : ReederNavBar(
                  title: '',
                  showBackButton: true,
                  onBack: () => context.pop(),
                  actions: [
                    if (_outline != null && !narrating)
                      ReederButton.icon(
                        label: l10n.articleOutline,
                        icon: Icon(CupertinoIcons.list_bullet,
                            color: theme.iconColor),
                        onPressed: () {
                          final outline = _outline!;
                          final position = _scrollController.hasClients
                              ? _scrollController.position
                              : null;
                          final current = outline.anchorForParagraph(
                            _progress.currentState?.visibleOutlineText,
                            progress: position != null &&
                                    position.maxScrollExtent > 0
                                ? position.pixels / position.maxScrollExtent
                                : 0,
                          );
                          showArticleOutline(context, outline, (anchor) {
                            if (mounted && outline == _outline) {
                              setState(() => _outlineAnchor = anchor);
                            }
                          }, currentAnchor: current ?? _outlineAnchor);
                        },
                      ),
                    if ((!_compactTools || narrating) &&
                        detailState.valueOrNull != null &&
                        resolveMediaKind(detailState.requireValue.article) ==
                            MediaKind.article)
                      ReederButton.icon(
                        label: AppLocalizations.of(context)!.readingLayout,
                        icon: Text('Aa',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: theme.iconColor)),
                        onPressed: _showLayout,
                      ),
                    ReederButton.icon(
                      label: AppLocalizations.of(context)!.findInArticle,
                      icon: Icon(CupertinoIcons.search,
                          color: _query == null
                              ? theme.iconColor
                              : theme.accentColor),
                      onPressed: _toggleFind,
                    ),
                    // Episodes have a dedicated play button beside the notes.
                    if (() {
                      final a = detailState.valueOrNull?.article;
                      return a != null &&
                          resolveMediaKind(a) == MediaKind.video;
                    }())
                      ReederButton.icon(
                        label: AppLocalizations.of(context)!.playMedia,
                        icon: const Icon(CupertinoIcons.play),
                        onPressed: () {
                          final state = detailState.valueOrNull;
                          if (state != null) {
                            launchMedia(
                              context,
                              ref,
                              state.article,
                              timelineId: widget.timelineId,
                              feedTitle: state.feedTitle,
                            );
                          }
                        },
                      ),
                    // Enter fullscreen reading
                    ReederButton.icon(
                      label: AppLocalizations.of(context)!.fullscreenReading,
                      icon: Icon(CupertinoIcons.arrow_up_left_arrow_down_right,
                          color: theme.iconColor),
                      onPressed: _toggleFullscreen,
                    ),
                    // Reader view toggle (active state reflected on the button)
                    ReederButton.icon(
                      label: AppLocalizations.of(context)!.readerView,
                      icon: readerLoading
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CupertinoActivityIndicator(radius: 9),
                            )
                          : Icon(
                              CupertinoIcons.doc_text,
                              color: readerActive
                                  ? theme.accentColor
                                  : theme.iconColor,
                            ),
                      onPressed: () {
                        unawaited(_narration?.stopArticle(widget.articleId));
                        ref
                            .read(articleDetailControllerProvider(
                                (widget.articleId, widget.timelineId)).notifier)
                            .toggleReaderView();
                      },
                    ),
                  ],
                ),
          body: detailState.when(
            data: (state) {
              if (!_visitRecorded) {
                _visitRecorded = true;
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  if (!mounted) return;
                  await recordVisit(state.article, DateTime.now());
                  if (mounted) ref.invalidate(historyProvider);
                });
              }
              // An excerpt belongs to the view in which it was saved, even if the feed default changed.
              if (!_forceReaderApplied &&
                  (widget.forceReader || widget.excerptId != null)) {
                _forceReaderApplied = true;
                if (state.isReaderView != widget.forceReader) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    final provider = articleDetailControllerProvider(
                        (widget.articleId, widget.timelineId));
                    if (ref.read(provider).valueOrNull?.isReaderView !=
                        widget.forceReader) {
                      ref.read(provider.notifier).toggleReaderView();
                    }
                  });
                }
              }
              return _buildContent(context, state, theme, pagedReading);
            },
            loading: () => const ShimmerLoading(itemCount: 1),
            error: (e, _) => ErrorState(
              message: AppLocalizations.of(context)!.failedToLoadArticle,
              details: '$e',
              onRetry: () => ref
                  .read(articleDetailControllerProvider(
                      (widget.articleId, widget.timelineId)).notifier)
                  .reload(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    ArticleDetailState state,
    ReederThemeData theme,
    bool pagedReading,
  ) {
    final article = resolveMediaKind(state.article) == MediaKind.article;
    final layout =
        article ? _preview ?? ref.watch(readingLayoutProvider) : null;
    final contentTheme = layout?.theme(theme) ??
        (theme.mode == ReederThemeMode.darkLight ? lightTheme : theme);
    final l10n = AppLocalizations.of(context)!;
    final original = Uri.tryParse(state.article.url);
    final hasOriginal = original != null &&
        original.hasAuthority &&
        (original.scheme == 'http' || original.scheme == 'https');

    final content = _visibleContent(state);
    if (_query != null &&
        (_matches?.source != content ||
            _matches?.query != _query ||
            _matches?.title != state.article.title)) {
      _matches = ArticleMatches(state.article.title, content, _query!);
      if (_matches!.inTitle) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scrollController.hasClients &&
              _matches?.inTitle == true) _scrollController.jumpTo(0);
        });
      }
    }
    final matches = _matches;
    final VoidCallback? openOriginal = hasOriginal
        ? () => context.push('/browser', extra: state.article.url)
        : null;
    final speech = ref.watch(narrationProvider
        .select((value) => value?.id == widget.articleId ? value : null));
    final readingAloud = speech != null;
    final canRead = resolveMediaKind(state.article) == MediaKind.article &&
        content.isNotEmpty;
    final paging = pagedReading &&
        canRead &&
        !state.isReaderLoading &&
        matches == null &&
        !readingAloud;
    final highlights = resolveMediaKind(state.article) == MediaKind.article
        ? ref
                .watch(excerptsProvider(
                    (state.article.accountId, state.article.id)))
                .valueOrNull ??
            const <Excerpt>[]
        : const <Excerpt>[];
    final canLocate = highlights.isNotEmpty &&
        !state.isReaderLoading &&
        (_target == null ||
            highlights
                .any((e) => e.id == _target && e.reader == state.isReaderView));
    if (content != _markedSource ||
        highlights != _highlights ||
        (_target != null && canLocate)) {
      _highlights = highlights;
      _markedSource = content;
      _marked = markedArticle(content, highlights, canLocate ? _target : null);
      if (_target != null && _marked!.$2 == null && canLocate) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ReederToast.show(context, l10n.noArticleHit);
        });
      }
      if (canLocate) _target = null;
    }
    if (widget.queueScope != null &&
        !_queueStarted &&
        !state.isReaderLoading &&
        widget.queueScope == (state.article.accountId ?? 0)) {
      _queueStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_queueActive) return;
        if (canRead) {
          unawaited(_readAloud(_marked!.$1));
        } else {
          unawaited(_advanceQueue());
        }
      });
    }
    final outlineSource = matches?.content ?? _marked!.$1;
    if (_outlineSource != outlineSource) {
      _outlineSource = outlineSource;
      _outline = null;
      _outlineAnchor = null;
      unawaited(_loadOutline(outlineSource));
    }
    final bodyHit = speech == null &&
        _outlineAnchor == null &&
        matches != null &&
        matches.count > 0 &&
        !matches.inTitle;
    final controller = ref.read(articleDetailControllerProvider(
        (widget.articleId, widget.timelineId)).notifier);
    final later = state.laterTagId;
    final bookmark = state.bookmarksTagId;
    void forward(bool repeat) {
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (!position.hasContentDimensions ||
          !position.hasViewportDimension ||
          position.viewportDimension <= 0) {
        return;
      }
      if (position.extentAfter <= 0) {
        if (!repeat && !state.isReaderLoading && matches == null) {
          _openNextArticle();
        }
        return;
      }
      _stepScreen(1, paging: paging);
    }

    return ReadingShortcuts(
      focusNode: _shortcutFocus,
      onAdjacent: _openAdjacentArticle,
      onOpen: () => openArticleExternally(context, state.article.url),
      onLater: later == null ? null : () => controller.toggleTag(later),
      onBookmark: bookmark == null ? null : () => controller.toggleTag(bookmark),
      onFavorite: controller.toggleStarred,
      onTimeline: (jump) =>
          returnToTimeline(context, ref, widget.timelineId, jump),
      onSpace: (repeat) {
        if (readingAloud) {
          if (!repeat) ref.read(narrationProvider.notifier).togglePause();
        } else if (!article) {
          if (!repeat) {
            playArticleMedia(context, ref, state.article, widget.timelineId,
                state.feedTitle);
          }
        } else {
          forward(repeat);
        }
      },
      onForward: forward,
      onBackward: () => _stepScreen(-1, paging: paging),
      onFind: _openFind,
      onEscape: _escape,
      child: Column(children: [
        if (matches != null)
          ArticleFindBar(
            controller: _findController,
            matches: matches,
            onChanged: (value) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 200),
                  () => setState(() => _query = value.trim()));
            },
            onMove: _moveHit,
            onClose: _toggleFind,
            onOriginal: openOriginal,
            sections: [
              for (final section in _outline?.hits ?? const <ArticleOutlineHits>[])
                if (section.count > 0) section,
            ],
            onSection: (section) => _moveHit(section.firstHit - matches.index),
          ),
        // Scrollable content
        Expanded(
          child: ColoredBox(
            color: contentTheme.backgroundColor,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxContentWidth =
                    layout?.width ?? ref.watch<double>(maxContentWidthProvider);
                final margin = layout?.margin ?? AppDimensions.pagePaddingH;
                final hPadding = math.max(
                    margin, (constraints.maxWidth - maxContentWidth) / 2);

                final view = CustomScrollView(
                  controller: _scrollController,
                  physics: const ClampingScrollPhysics(),
                  slivers: [
                    // Article header
                    SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxWidth: maxContentWidth + margin * 2),
                          child: ReederTheme(
                              data: contentTheme,
                              child: SelectionContainer.disabled(
                                  child: ArticleHeader(
                                article: state.article,
                                markedTitle: matches?.markedTitle,
                                layout: layout,
                                feedTitle: state.feedTitle,
                                feedIconUrl: state.feedIconUrl,
                              ))),
                        ),
                      ),
                    ),

                    if (canRead && !state.isReaderLoading && matches == null)
                      SliverToBoxAdapter(
                        child: ArticleArchiveButton(
                          item: state.article,
                          content: content,
                          source: state.feedTitle,
                        ),
                      ),
                    if (matches == null && highlights.isNotEmpty)
                      SliverToBoxAdapter(
                          child: ReederButton.text(
                              label:
                                  '${l10n.myExcerpts} · ${highlights.length}',
                              onPressed: () =>
                                  _chooseExcerpt(state, highlights))),
                    if (hasOriginal &&
                        !state.isReaderView &&
                        resolveMediaKind(state.article) == MediaKind.article)
                      SliverToBoxAdapter(
                          child: ReaderSuggestion(
                        item: state.article,
                        onEnabled: () => ref
                            .read(articleDetailControllerProvider(
                                (widget.articleId, widget.timelineId)).notifier)
                            .toggleReaderView(),
                      )),
                    if (resolveMediaKind(state.article) == MediaKind.audio)
                      SliverToBoxAdapter(
                          child: EpisodeActions(
                        item: state.article,
                        timelineId: widget.timelineId,
                        feedTitle: state.feedTitle,
                        showChapters: true,
                      )),
                    // Article content (uses light theme in Dark Light mode).
                    //
                    // `RenderMode.sliverList` builds only the blocks around the
                    // viewport, so images below the fold are never fetched and
                    // long articles do not parse/layout in one blocking pass.
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      sliver: ReederTheme(
                        data: contentTheme,
                        child: ArticleContentView(
                          key: _bodyKey,
                          content: speech?.document.markup ??
                              (_outlineAnchor == null
                                  ? outlineSource
                                  : _outline!.markup),
                          spokenSentence: speech?.index,
                          followSpeech: speech?.follow ?? false,
                          findAnchor: speech != null
                              ? null
                              : _outlineAnchor ??
                                  (matches == null
                                      ? _marked!.$2
                                      : bodyHit
                                          ? matches.anchor
                                          : null),
                          findFraction: bodyHit ? matches.fraction : null,
                          onAnchorMiss: () {
                            if (_outlineAnchor != null)
                              setState(() => _outlineAnchor = null);
                            ReederToast.show(context, l10n.noArticleHit);
                          },
                          layout: layout,
                          articleUrl: state.article.url,
                          cover: article ? state.article.imageUrl : null,
                          fontSize: layout?.fontSize ?? state.fontSize,
                          lineHeight: layout?.lineHeight ?? state.lineHeight,
                          maxWidth: maxContentWidth,
                          bionicReading: state.bionicReading,
                          onImageTap: (imageUrl) {
                            _openImageViewer(context, imageUrl, state);
                          },
                        ),
                      ),
                    ),

                    // Let text scroll to the edge, but keep the footer button clear of the home indicator.
                    SliverSafeArea(
                      top: false,
                      bottom: _isFullscreen,
                      minimum: EdgeInsets.fromLTRB(
                          hPadding,
                          AppDimensions.spacing,
                          hPadding,
                          AppDimensions.spacingXL),
                      sliver: SliverToBoxAdapter(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Semantics(
                            button: true,
                            enabled: !_openingNext,
                            hint: matches == null && !state.isReaderLoading
                                ? readingText(context, '在文末再按一次向下键打开下一篇',
                                    'At the end, press Down Arrow again to open the next article')
                                : null,
                            child: ReederButton(
                              key: const ValueKey('next-article-footer'),
                              variant: ReederButtonVariant.outlined,
                              label: l10n.nextArticle,
                              disabled: _openingNext,
                              onPressed: _openNextArticle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
                // Short articles may not scroll, so a tap also reveals the exit control.
                final interactive =
                    NotificationListener<ScrollStartNotification>(
                  onNotification: (event) {
                    if (event.depth == 0 && event.dragDetails != null) {
                      if (_isFullscreen) _revealExit();
                      if (readingAloud) _narration?.follow(false);
                    }
                    return false;
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _isFullscreen ? _revealExit : null,
                    onHorizontalDragDown: paging ? _onHorizontalDragDown : null,
                    onHorizontalDragEnd: paging
                        ? (details) => _onHorizontalDragEnd(details, paging: true)
                        : null,
                    child: view,
                  ),
                );
                if (resolveMediaKind(state.article) != MediaKind.article)
                  return interactive;
                return ReederTheme(
                  data: contentTheme,
                  child: ArticlePaging(
                    key: _paging,
                    bodyKey: _bodyKey,
                    controller: _scrollController,
                    onExit: paging && !_isFullscreen
                        ? () => setArticlePaging(
                            ref, state.article.accountId ?? 0, false)
                        : null,
                    child: Stack(fit: StackFit.expand, children: [
                      ReadingProgress(
                        key: _progress,
                        fullscreen: _isFullscreen,
                        layout: layout,
                        followSpeech: speech?.follow ?? false,
                        mode: _isFullscreen
                            ? ReadingProgressMode.hidden
                            : layout!.progress,
                        article: state.article,
                        controller: _scrollController,
                        finding: readingAloud ||
                            matches != null ||
                            _marked!.$2 != null,
                        readerView: state.isReaderView,
                        bodyKey: _bodyKey,
                        child: ArticleSelection(
                            item: state.article,
                            reader: state.isReaderView,
                            bodyKey: _bodyKey,
                            onReadFromSelection: canRead
                                ? (quote, paragraph) =>
                                    _readFromText(_marked!.$1, quote, paragraph)
                                : null,
                            child: interactive),
                      ),
                      if (_readingFocus)
                        ReadingFocusOverlay(
                            bodyKey: _bodyKey, controller: _scrollController),
                      if (speech != null && !speech.follow)
                        Positioned(
                          bottom: 12 +
                              (_isFullscreen
                                  ? MediaQuery.paddingOf(context).bottom
                                  : 0),
                          right: 12,
                          child: ReederButton.filled(
                            label: l10n.returnToNarration,
                            onPressed: () => _narration?.follow(true),
                          ),
                        ),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),

        // Bottom action bar (hidden in fullscreen reading)
        if (!_isFullscreen && speech != null)
          NarrationControls(speech,
              onSkip: widget.queueScope == null ? null : _advanceQueue),
        if (!_isFullscreen && matches == null)
          ArticleActionBar(
            onOpenOriginal: openOriginal,
            onSummary: article && !state.isReaderLoading
                ? () => _showSummary(state, content)
                : null,
            readingAloud: readingAloud,
            onReadAloud:
                canRead || readingAloud ? () => _readAloud(_marked!.$1) : null,
            onAutoScroll: canRead && !state.isReaderLoading && !pagedReading
                ? () => _progress.currentState?.startAutoScroll()
                : null,
            onEnablePaging: canRead && !state.isReaderLoading && !pagedReading
                ? () => setArticlePaging(
                    ref, state.article.accountId ?? 0, true)
                : null,
            onReadingFocus: canRead
                ? () => setState(() => _readingFocus = !_readingFocus)
                : null,
            onReadingStats:
                article ? () => context.push('/usage?reading=1') : null,
            offlineLabel: switch (state.offlineStatus) {
              OfflineStatus.available => l10n.offlineAvailable,
              OfflineStatus.missingImages => l10n.offlineRetryImages,
              OfflineStatus.imagesDisabled => l10n.offlineTextOnly,
              null => l10n.saveOffline,
            },
            onSaveOffline: article
                ? () {
                    Future<void> save() async {
                      if (!context.mounted) return;
                      try {
                        final controller = ref.read(
                            articleDetailControllerProvider(
                                    (widget.articleId, widget.timelineId))
                                .notifier);
                        final result = await ReederToast.whileSlow(context,
                            l10n.saveOffline, controller.saveOffline());
                        if (!context.mounted) return;
                        final retry = result == OfflineStatus.missingImages;
                        ReederToast.show(
                          context,
                          switch (result) {
                            OfflineStatus.available => l10n.offlineAvailable,
                            OfflineStatus.missingImages => l10n.offlinePartial,
                            OfflineStatus.imagesDisabled =>
                              l10n.offlineImagesDisabled,
                          },
                          actionLabel: retry ? l10n.retry : null,
                          onAction: retry ? save : null,
                        );
                      } catch (_) {
                        if (context.mounted) {
                          ReederToast.show(context, l10n.offlineSaveFailed,
                              isError: true,
                              actionLabel: l10n.retry,
                              onAction: save);
                        }
                      }
                    }

                    save();
                  }
                : null,
            onLayout: article && _compactTools ? _showLayout : null,
            onReadFromCurrent:
                canRead ? () => _readFromText(_marked!.$1) : null,
            onChooseVoice: canRead ? () => showVoices(context, ref) : null,
            onAddNarrationQueue: article
                ? () async {
                    await ref
                        .read(articleDetailControllerProvider(
                            (widget.articleId, widget.timelineId)).notifier)
                        .addToNarrationQueue();
                    if (mounted) ref.invalidate(narrationQueueItemsProvider);
                    if (context.mounted) {
                      ReederToast.show(context,
                          AppLocalizations.of(context)!.addNarrationQueue);
                    }
                  }
                : null,
            onOpenNarrationQueue: () => context.push('/narration-queue'),
            isStarred: state.article.isStarred,
            isRead: state.article.isRead,
            tagStates: state.tagStates,
            laterTagId: state.laterTagId,
            bookmarksTagId: state.bookmarksTagId,
            onToggleStar: controller.toggleStarred,
            onToggleTag: controller.toggleTag,
            onMarkAsUnread: () {
              ref
                  .read(articleDetailControllerProvider(
                      (widget.articleId, widget.timelineId)).notifier)
                  .markAsUnread();
            },
            onShare: () => ref
                .read(articleDetailControllerProvider(
                    (widget.articleId, widget.timelineId)).notifier)
                .share(),
            onNextArticle: _openingNext ? null : _openNextArticle,
          ),
        ]),
    );
  }

  // ─── Swipe Gesture Handling ─────────────────────────────

  /// Opens the image viewer with all images from the article content.
  void _openImageViewer(
    BuildContext context,
    String tappedImageUrl,
    ArticleDetailState state,
  ) {
    // Collect all image URLs from the article
    final content = state.isReaderView
        ? (state.readerContent ?? state.displayContent)
        : state.displayContent;

    final gallery = extractArticleGallery(content,
        articleUrl: state.article.url, selectedUrl: tappedImageUrl);
    if (gallery.urls.isEmpty) return;

    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, animation, __) {
          return FadeTransition(
            opacity: animation,
            child: ImageViewerPage(
              article: state.article,
              imageUrls: gallery.urls,
              imageCaptions: gallery.captions,
              initialIndex: gallery.initialIndex,
              heroTag: 'image_$tappedImageUrl',
            ),
          );
        },
        transitionDuration: AppDurations.imageZoom,
        reverseTransitionDuration: AppDurations.imageZoom,
      ),
    );
  }

  // ─── Swipe Gesture Handling ─────────────────────────────
  //
  // Back navigation is handled by the route itself (`EdgeSwipeBack` in
  // `ReederPage`), which follows the finger and wins the gesture arena for
  // drags that start at the screen edge. Reserve the right edge for next article.

  void _onHorizontalDragDown(DragDownDetails details) {
    _dragStartX = details.globalPosition.dx;
  }

  void _onHorizontalDragEnd(DragEndDetails details, {bool paging = false}) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragStartX > MediaQuery.sizeOf(context).width - 40) {
      if (velocity < -300) _openNextArticle();
      return;
    }
    if (!paging || _dragStartX < 40) return;
    final dx = details.globalPosition.dx - _dragStartX;
    if (dx.abs() < 48 && velocity.abs() < 300) return;
    _paging.currentState?.turn(dx < 0 ? 1 : -1);
  }

  Future<void> _openNextArticle() => _openAdjacentArticle(
      newer: ref.read(sortOrderProvider) == SortOrder.oldest);

  Future<void> _openAdjacentArticle({required bool newer}) async {
    if (_openingNext) return;
    setState(() => _openingNext = true);
    final previous = newer != (ref.read(sortOrderProvider) == SortOrder.oldest);
    try {
      final nextId = !previous
          ? await ref
              .read(articleDetailControllerProvider(
                  (widget.articleId, widget.timelineId)).notifier)
              .loadNextArticle()
          : await adjacentArticleId(ref, widget.timelineId, widget.articleId,
              newer: newer);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (nextId != null) {
        context.pushReplacement(
            '/timeline/${widget.timelineId}/article/$nextId',
            extra: {'forceReader': widget.forceReader});
      } else {
        showArticleNavigationMessage(context, previous: previous);
      }
    } catch (_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        showArticleNavigationMessage(context, previous: previous, failed: true);
      }
    } finally {
      if (mounted) setState(() => _openingNext = false);
    }
  }
}
