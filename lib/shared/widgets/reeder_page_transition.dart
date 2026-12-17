import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';

import '../../core/constants/app_durations.dart';

/// iOS-style page transition for the app.
///
/// Right-to-left slide with a parallax + shadow on the outgoing page, plus the
/// interactive edge-swipe back gesture: dragging from the left edge makes the
/// page follow the finger and either snap back or pop.
///
/// This is Flutter's own [CupertinoRouteTransitionMixin] rather than a
/// hand-rolled transition, for two reasons the hand-rolled version got wrong:
///
/// 1. the drag target has to sit *above* the page content so a gesture starting
///    at the screen edge wins the gesture arena before any horizontal
///    recognizer inside the page (list row swipe actions, article swipe
///    navigation) — otherwise edge swipes are swallowed by the page;
/// 2. driving the transition during the drag requires the route's own
///    `AnimationController`, which is `@protected` and only reachable from a
///    route subclass.
///
/// The app's own timing ([AppDurations.pageTransition]) is kept.
class ReederPage<T> extends Page<T> {
  const ReederPage({
    required this.child,
    this.title,
    this.maintainState = true,
    this.fullscreenDialog = false,
    this.entranceCurve,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  /// The page content.
  final Widget child;

  /// Title used by Cupertino navigation bars.
  final String? title;

  /// Whether the page keeps its state while covered by another route.
  final bool maintainState;

  /// Whether the page is presented as a fullscreen dialog (slides up, no
  /// edge-swipe back).
  final bool fullscreenDialog;

  /// Optional easing before the Cupertino slide, only on push.
  final Curve? entranceCurve;

  @override
  Route<T> createRoute(BuildContext context) => _ReederPageRoute<T>(this);
}

class _ReederPageRoute<T> extends PageRoute<T>
    with CupertinoRouteTransitionMixin<T> {
  _ReederPageRoute(ReederPage<T> page) : super(settings: page);

  @override
  Animation<double> createAnimation() {
    final parent = super.createAnimation();
    final curve = page.entranceCurve;
    if (curve == null) return parent;
    // An edge swipe sets the controller value directly, even on a forward tick.
    final entrance = CurveTween(curve: curve);
    void finishEntrance(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      entrance.curve = Curves.linear;
      parent.removeStatusListener(finishEntrance);
    }
    parent.addStatusListener(finishEntrance);
    return parent.drive(entrance);
  }

  // Navigator replaces settings when the same route gets new parameters.
  ReederPage<T> get page => settings as ReederPage<T>;

  @override
  Widget buildContent(BuildContext context) {
    // Page-level horizontal recognizers (list row swipe actions) take their
    // touch slop from the platform (Android reports ~8dp), while the back
    // gesture recognizer falls back to kTouchSlop (18). The smaller slop wins
    // the gesture arena first, so edge swipes over list rows were swallowed by
    // the row instead of popping the page. Level the field: with equal slops
    // the back gesture resolves first because it is hit-tested above the page
    // content.
    final MediaQueryData media = MediaQuery.of(context);
    if ((media.gestureSettings.touchSlop ?? 0) >= kTouchSlop) {
      return page.child;
    }
    return MediaQuery(
      data: media.copyWith(
        gestureSettings: const DeviceGestureSettings(touchSlop: kTouchSlop),
      ),
      child: page.child,
    );
  }

  @override
  String? get title => page.title;

  @override
  bool get maintainState => page.maintainState;

  @override
  bool get fullscreenDialog => page.fullscreenDialog;

  @override
  String get debugLabel => 'ReederPage';

  // Keep the app's timing instead of Cupertino's 500ms default.
  @override
  Duration get transitionDuration => AppDurations.pageTransition;

  @override
  Duration get reverseTransitionDuration => AppDurations.pageTransition;
}