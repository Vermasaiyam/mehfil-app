import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

DateTime? _lastPushAt;
String? _lastPushName;

/// The named routes currently in the stack, kept in step by [navTracker].
///
/// This is what stops the stack growing without bound. Toggling audio → video →
/// audio, or opening a new song while the player is already up, used to push a
/// second (third, fourth…) copy of the same screen; the time debounce below
/// only ever caught same-frame double-taps, not this. A screen already in the
/// stack is now brought back to the front instead of stacked again.
final Set<String> _liveRoutes = {};

/// Register on `MaterialApp(navigatorObservers: [navTracker])` so [_liveRoutes]
/// tracks pushes and pops from every source — buttons, deep links, system back.
final NavigatorObserver navTracker = _NavTracker();

/// The app's ONE snackbar host (see [SnackHost] below). Every toast goes
/// through [rootMessenger], never `ScaffoldMessenger.of(context)`: that resolves
/// to the per-route messenger, whose Scaffolds sit UNDER a modal sheet/dialog —
/// so a "sent"/"copied"/validation toast fired from an open sheet was hidden
/// behind it.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
const rootMessenger = RootMessenger();

/// Toasts/banners currently up. The host Scaffold's Material would swallow every
/// tap meant for the app beneath it, so the host only takes pointer events while
/// something is actually showing (see [SnackHost]).
final _toastsUp = ValueNotifier<int>(0);

/// The app-wide messenger: the root [ScaffoldMessengerState] behind
/// [scaffoldMessengerKey], with the in-flight count kept for [SnackHost]. Safe
/// to call before the app has mounted (then it does nothing).
class RootMessenger {
  const RootMessenger();
  ScaffoldMessengerState? get _s => scaffoldMessengerKey.currentState;

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showSnackBar(SnackBar bar) {
    final c = _s?.showSnackBar(bar);
    _track(c?.closed);
    return c;
  }

  ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
      showMaterialBanner(MaterialBanner banner) {
    final c = _s?.showMaterialBanner(banner);
    _track(c?.closed);
    return c;
  }

  void hideCurrentSnackBar() => _s?.hideCurrentSnackBar();
  void removeCurrentSnackBar() => _s?.removeCurrentSnackBar();
  void clearSnackBars() => _s?.clearSnackBars();
  void hideCurrentMaterialBanner() => _s?.hideCurrentMaterialBanner();

  void _track(Future<void>? closed) {
    if (closed == null) return;
    _toastsUp.value++;
    closed.whenComplete(() => _toastsUp.value--);
  }
}

/// True while anything sits above the home shell — a screen, a sheet, a dialog.
/// The snackbar host lifts toasts clear of the shell's docked bar only when the
/// shell itself is on top. Kept by [navTracker].
final aboveHome = ValueNotifier<bool>(false);

/// Height of the shell's docked bottom bar (mini player + tabs), measured by
/// MainShell each build, so toasts float above it instead of covering the tabs.
final shellBarHeight = ValueNotifier<double>(0);

class _NavTracker extends NavigatorObserver {
  int _depth = 0;

  void _add(Route<dynamic>? r) {
    final n = r?.settings.name;
    if (n != null) _liveRoutes.add(n);
  }

  void _remove(Route<dynamic>? r) {
    final n = r?.settings.name;
    if (n != null) _liveRoutes.remove(n);
  }

  void _setDepth(int d) {
    _depth = d;
    // Observer callbacks can land mid-build; publish after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => aboveHome.value = _depth > 1);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // THE KEYBOARD FIX, for every route at once. Opening anything — a sheet, a
    // dialog, a screen — while a text box has focus leaves that box as its
    // scope's remembered child; when the route pops, Flutter hands focus back
    // to it and the keyboard slides up over whatever you just did ("add to
    // queue", a liked song, a closed player). Eleven screens have text boxes
    // and two dozen places open routes, so the one place that sees every push
    // drops the focus — and its place in the scope's history
    // (previouslyFocusedChild) — before the new route takes it. A route that
    // wants its own field focused (an autofocus dialog) still gets it: that
    // happens after this, when the route builds.
    FocusManager.instance.primaryFocus
        ?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    _add(route);
    _setDepth(_depth + 1);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    _setDepth(_depth - 1);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    _setDepth(_depth - 1);
  }
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _remove(oldRoute);
    _add(newRoute);
  }
}

/// Whether a screen with this route name is currently somewhere in the stack.
bool isRouteLive(String name) => _liveRoutes.contains(name);

/// Push [route] unless it would duplicate a screen. Two guards: a same-frame
/// double-tap (the time window below), and a named screen already somewhere in
/// the stack — that one is popped back to instead of pushed again, so the same
/// screen can never appear twice and the stack cannot grow without bound.
/// Named routes only; an unnamed route is always pushed.
Future<T?> pushOnce<T>(BuildContext context, Route<T> route) {
  return pushOnceNav(Navigator.of(context), route);
}

/// Same guard, driven off a [NavigatorState] (e.g. a global navigatorKey).
Future<T?> pushOnceNav<T>(NavigatorState nav, Route<T> route) {
  final name = route.settings.name;
  if (_isDuplicate(name)) return Future.value(null);
  if (name != null && _liveRoutes.contains(name)) {
    // Already open — bring it to the front rather than stack another copy.
    nav.popUntil((r) => r.settings.name == name);
    return Future.value(null);
  }
  return nav.push(route);
}

/// Run [open] (a modal sheet / dialog) unless the same [tag] just opened within
/// the debounce window — stops a double-tap from stacking two sheets/dialogs.
Future<T?> openOnce<T>(String tag, Future<T?> Function() open) {
  if (_isDuplicate(tag)) return Future.value(null);
  return open();
}

/// True when [tag] was triggered within the debounce window — i.e. this is an
/// accidental double-tap and the action should be skipped. For guarding a whole
/// flow that isn't a single push/modal (e.g. the download journey).
bool tappedTwice(String tag) => _isDuplicate(tag);

bool _isDuplicate(String? name) {
  if (name == null) return false;
  final now = DateTime.now();
  if (name == _lastPushName &&
      _lastPushAt != null &&
      now.difference(_lastPushAt!) < const Duration(milliseconds: 700)) {
    return true;
  }
  _lastPushName = name;
  _lastPushAt = now;
  return false;
}

/// Hosts every snackbar in a transparent Scaffold ABOVE the Navigator, so a toast
/// floats over a modal bottom sheet / dialog instead of behind it (the feedback
/// sheet's "write something first" / send error, the queue sheet's "added",
/// "link copied", sign-in errors…). The route Scaffolds attach to the inner,
/// unused ScaffoldMessenger, else each would draw the toast a second time. The
/// host is lifted clear of the keyboard, and of the shell's docked bar while the
/// shell is the top route. With nothing showing it ignores pointers, so the app
/// beneath stays fully interactive; only a toast/banner itself is tappable.
class SnackHost extends StatelessWidget {
  const SnackHost({super.key, required this.viewInsetBottom, required this.child});
  final double viewInsetBottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      ScaffoldMessenger(child: child),
      Positioned.fill(
        child: ValueListenableBuilder<bool>(
          valueListenable: aboveHome,
          builder: (_, above, __) => ValueListenableBuilder<double>(
            valueListenable: shellBarHeight,
            builder: (_, bar, __) {
              final lift = above ? 0.0 : bar;
              return Padding(
                padding: EdgeInsets.only(bottom: viewInsetBottom + lift),
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: lift > 0, // the bar already spans the nav inset
                  child: ValueListenableBuilder<int>(
                    valueListenable: _toastsUp,
                    // Nothing showing → invisible to touch (Material would
                    // otherwise eat every tap). A toast/banner up → ONLY the
                    // toast is tappable; the rest of the screen still belongs
                    // to the app (see _HitOnlyToasts).
                    builder: (_, up, host) => IgnorePointer(ignoring: up == 0, child: host),
                    child: _HitOnlyToasts(
                      hostKey: _hostKey,
                      child: Scaffold(
                        key: _hostKey,
                        backgroundColor: Colors.transparent,
                        resizeToAvoidBottomInset: false,
                        body: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ]);
  }
}

final GlobalKey _hostKey = GlobalKey(debugLabel: 'snackHost');

/// LET THE APP SCROLL WHILE A TOAST IS UP.
///
/// The host Scaffold fills the screen, and its Material takes every hit, so the
/// moment a toast appeared the whole screen went deaf: no scrolling, no taps,
/// until the toast left ("when the snackbar comes, the scrolling does not
/// occur"). Only the toast (or banner) itself should be tappable — its action,
/// its swipe-to-dismiss — and everything around it should fall through to the
/// app. So a hit is accepted only when it lands inside a SnackBar's or
/// MaterialBanner's own box; elsewhere this render object reports no hit and
/// the pointer reaches whatever is beneath.
class _HitOnlyToasts extends SingleChildRenderObjectWidget {
  const _HitOnlyToasts({required this.hostKey, super.child});
  final GlobalKey hostKey;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitOnlyToasts(hostKey);

  @override
  void updateRenderObject(BuildContext context, _RenderHitOnlyToasts renderObject) {
    renderObject.hostKey = hostKey;
  }
}

class _RenderHitOnlyToasts extends RenderProxyBox {
  _RenderHitOnlyToasts(this.hostKey);
  GlobalKey hostKey;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_overToast(localToGlobal(position))) return false;
    return super.hitTest(result, position: position);
  }

  /// Whether [global] lies inside any SnackBar / MaterialBanner the host shows.
  /// Walks the host's (tiny) element tree — only while a toast is up.
  bool _overToast(Offset global) {
    final ctx = hostKey.currentContext;
    if (ctx == null) return false;
    var hit = false;
    void visit(Element e) {
      if (hit) return;
      if (e.widget is SnackBar || e.widget is MaterialBanner) {
        final box = e.renderObject;
        if (box is RenderBox && box.hasSize && box.attached) {
          hit = (box.localToGlobal(Offset.zero) & box.size).contains(global);
        }
        return;
      }
      e.visitChildElements(visit);
    }
    ctx.visitChildElements(visit);
    return hit;
  }
}

/// Call when the app is LEAVING the foreground (`AppLifecycleState.inactive`).
///
/// Android's back key hides the keyboard but leaves the text box focused, and
/// Flutter is never told — so on the way back into the app the still-focused
/// box brings the keyboard up again, unprompted (the other half of the
/// "keyboard opens by itself" report; route pops are handled in the
/// NavigatorObserver). Leaving is the moment to notice: a focused box with NO
/// keyboard showing (no bottom inset) is dropped, and its place in the scope's
/// history with it. A box whose keyboard IS up is left alone, so someone who
/// switches apps mid-typing comes back to exactly where they were.
void dropStaleFocusOnLeave() {
  final focused = FocusManager.instance.primaryFocus;
  if (focused == null || focused is FocusScopeNode) return;
  final views = WidgetsBinding.instance.platformDispatcher.views;
  final keyboardUp = views.isNotEmpty && views.first.viewInsets.bottom > 0;
  if (keyboardUp) return;
  focused.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
}

/// A request, from outside the shell (a notification tap, a link), to land on a
/// bottom tab: 3 is Spotlight. The shell takes it and clears it, and also checks
/// once it has built, so a tap that launched the app from cold still lands.
final ValueNotifier<int?> tabRequest = ValueNotifier<int?>(null);

/// Bumped when the app is opened again after being swiped away while the
/// process lived on — a new visit, treated like a cold start by the shell.
final ValueNotifier<int> visitStarted = ValueNotifier<int>(0);
