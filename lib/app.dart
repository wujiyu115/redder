import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:reeder/l10n/app_localizations.dart';

import 'core/theme/app_theme.dart';
import 'core/constants/app_durations.dart';
import 'core/router/app_router.dart';
import 'core/router/reed_link.dart';
import 'shared/providers/theme_provider.dart';
import 'shared/providers/settings_provider.dart';
import 'shared/widgets/sync_lifecycle_bridge.dart';
import 'shared/widgets/json_feed_auto_publish_bridge.dart';
import 'features/article_detail/reading_store.dart';
import 'features/podcast_player/mini_player.dart';
import 'features/podcast_player/system_playback.dart';
import 'features/podcast_player/podcast_controller.dart';
import 'data/services/incoming_share.dart';
import 'features/source_list/source_list_controller.dart';
import 'features/source_list/widgets/add_feed_dialog.dart';
import 'shared/providers/account_provider.dart';
import 'shared/widgets/reeder_toast.dart';

/// Reeder App root widget.
///
/// Built on [WidgetsApp] instead of MaterialApp/CupertinoApp
/// for full design control over all UI components.
///
/// Includes a global mini player overlay that appears when
/// a podcast episode is playing.
class ReederApp extends ConsumerWidget {
  const ReederApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps imageCacheSizeCapEnforcerProvider alive so the on-disk image
    // cache cap is re-enforced whenever settings load or the cap changes.
    ref.watch(imageCacheSizeCapEnforcerProvider);
    final theme = ref.watch(currentThemeProvider);
    ref.watch(systemPlaybackProvider);
    ref.watch(readingPositionLifecycleProvider);
    final showMiniPlayer = ref
        .watch(podcastControllerProvider.select((state) => state.hasEpisode));

    return _AnimatedThemeSwitcher(
      theme: theme,
      duration: AppDurations.themeSwitch,
      child: WidgetsApp.router(
        title: 'Reeder',
        color: theme.accentColor,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: ref.watch(appRouterProvider),
        textStyle: TextStyle(
          fontSize: theme.typography.body.fontSize,
          fontWeight: theme.typography.body.fontWeight,
          color: theme.primaryTextColor,
          decoration: TextDecoration.none,
        ),
        builder: (context, child) {
          // Clamp text scale factor to prevent layout overflow
          // while still supporting dynamic font sizes
          final mediaQuery = MediaQuery.of(context);
          final clampedTextScaler = mediaQuery.textScaler.clamp(
            minScaleFactor: 0.8,
            maxScaleFactor: 1.5,
          );

          return MediaQuery(
            data: mediaQuery.copyWith(textScaler: clampedTextScaler),
            child: _AppShell(
              showMiniPlayer: showMiniPlayer,
              child: SyncLifecycleBridge(
                child: JsonFeedAutoPublishBridge(
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Keep one router and one sync lifecycle mounted throughout the fade.
class _AnimatedThemeSwitcher extends StatefulWidget {
  final ReederThemeData theme;
  final Duration duration;
  final Widget child;

  const _AnimatedThemeSwitcher({
    required this.theme,
    required this.duration,
    required this.child,
  });

  @override
  State<_AnimatedThemeSwitcher> createState() => _AnimatedThemeSwitcherState();
}

class _AnimatedThemeSwitcherState extends State<_AnimatedThemeSwitcher>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    duration: widget.duration,
    vsync: this,
    value: 1,
  );

  @override
  void didUpdateWidget(_AnimatedThemeSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.theme != oldWidget.theme) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ReederTheme(
      data: widget.theme,
      child: AnimatedContainer(
        duration: widget.duration,
        color: widget.theme.backgroundColor,
        child: FadeTransition(opacity: _controller, child: widget.child),
      ),
    );
  }
}

/// App shell that wraps the router content with a global mini player.
///
/// The mini player slides up from the bottom with a 400ms animation
/// when a podcast episode is playing.
class _AppShell extends ConsumerStatefulWidget {
  final Widget child;
  final bool showMiniPlayer;

  const _AppShell({
    required this.child,
    required this.showMiniPlayer,
  });

  @override
  ConsumerState<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<_AppShell>
    with SingleTickerProviderStateMixin {
  late AnimationController _miniPlayerAnimController;
  late Animation<Offset> _miniPlayerSlide;
  bool _incomingShareStarted = false;

  @override
  void initState() {
    super.initState();
    _miniPlayerAnimController = AnimationController(
      duration: AppDurations.miniPlayerExpand,
      vsync: this,
      value: widget.showMiniPlayer ? 1.0 : 0.0,
    );
    _miniPlayerSlide = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _miniPlayerAnimController,
      curve: Curves.easeInOut,
    ));
    ref.listenManual<int?>(
      sourceListControllerProvider
          .select((state) => state.asData?.value.totalUnreadCount),
      (_, count) => unawaited(IncomingShareService.updateShortcuts(count)),
      fireImmediately: true,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _startIncomingShare());
  }

  Future<void> _startIncomingShare() async {
    if (!mounted || _incomingShareStarted) return;
    _incomingShareStarted = true;
    IncomingShareService.channel.setMethodCallHandler(
      (call) => _handleIncoming(call.method, call.arguments),
    );
    try {
      final initial = await IncomingShareService.channel
          .invokeMethod<Object?>('getInitial');
      if (initial is Map) await _handleIncoming(initial['kind'], initial);
    } on MissingPluginException {
      // Widget tests and unsupported platforms have no native share channel.
    } on PlatformException {
      // A malformed platform payload must not prevent the app from starting.
    }
  }

  Future<void> _handleIncoming(Object? kind, Object? arguments) async {
    if (!mounted) return;
    if (kind == IncomingShareService.reedLink && arguments is Map) {
      final url = reedFeedUrl(arguments['url']);
      if (url == null) return;
      // The app shell is above the router, so use its navigator for the dialog.
      final navigator = ref.read(appRouterProvider).routerDelegate.navigatorKey;
      final context = navigator.currentState?.overlay?.context;
      if (context != null) showAddFeedDialog(context, initialUrl: url);
    } else if (kind == IncomingShareService.share && arguments is Map) {
      final text = arguments['text'];
      if (text is String) await _saveIncomingShare(text);
    } else if (kind == IncomingShareService.openLater) {
      await _openLater();
    } else if (kind == IncomingShareService.openContinueReading) {
      await _openContinueReading();
    } else if (kind == IncomingShareService.openUnread) {
      await _openUnread();
    }
  }

  Future<void> _saveIncomingShare(String text) async {
    final account = await ref.read(accountSwitchProvider.notifier).resolve();
    final result = await IncomingShareService.saveUrl(text, account);
    if (!mounted || result == null) return;
    ref.read(sourceListControllerProvider.notifier).scheduleReload();
    ref.read(appRouterProvider).go('/timeline/tag_${result.laterTagId}');
    final l10n = AppLocalizations.of(context)!;
    ReederToast.show(context, l10n.incomingShareSaved);
  }

  Future<void> _openLater() async {
    final account = await ref.read(accountSwitchProvider.notifier).resolve();
    final tag = await ref.read(tagRepositoryProvider).getLaterTag(
          accountId: account,
        );
    if (tag != null) ref.read(appRouterProvider).go('/timeline/tag_${tag.id}');
  }

  Future<void> _openContinueReading() async {
    final account = await ref.read(accountSwitchProvider.notifier).resolve();
    final positions = await ref.read(continueReadingProvider(account).future);
    if (!mounted ||
        positions.isEmpty ||
        ref.read(accountSwitchProvider) != account) {
      return;
    }
    final position = positions.first;
    ref.read(appRouterProvider).go(
      '/timeline/feed_${position.feedId}/article/${position.id}',
      extra: {'forceReader': position.readerView},
    );
  }

  Future<void> _openUnread() async {
    final account = await ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted || ref.read(accountSwitchProvider) != account) return;
    ref.read(appRouterProvider).go('/timeline/unread');
  }

  @override
  void didUpdateWidget(_AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showMiniPlayer != oldWidget.showMiniPlayer) {
      if (widget.showMiniPlayer) {
        _miniPlayerAnimController.forward();
      } else {
        _miniPlayerAnimController.reverse();
      }
    }
  }

  @override
  void dispose() {
    IncomingShareService.channel.setMethodCallHandler(null);
    _miniPlayerAnimController.dispose();
    super.dispose();
  }

  void _openFullPlayer() {
    ref.read(appRouterProvider).push('/podcast-player');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Main content
        Expanded(child: widget.child),

        // Mini player (slides up from bottom)
        ListenableBuilder(
          listenable: ref.watch(appRouterProvider).routerDelegate,
          builder: (context, child) {
            final routes =
                ref.read(appRouterProvider).routerDelegate.currentConfiguration;
            if (routes.isNotEmpty &&
                routes.last.matchedLocation == '/podcast-player') {
              return const SizedBox.shrink();
            }
            return child!;
          },
          child: SlideTransition(
            position: _miniPlayerSlide,
            child: MiniPlayer(onTap: _openFullPlayer),
          ),
        ),
      ],
    );
  }
}
