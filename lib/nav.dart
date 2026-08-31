import 'package:flutter/material.dart';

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

class _NavTracker extends NavigatorObserver {
  void _add(Route<dynamic>? r) {
    final n = r?.settings.name;
    if (n != null) _liveRoutes.add(n);
  }

  void _remove(Route<dynamic>? r) {
    final n = r?.settings.name;
    if (n != null) _liveRoutes.remove(n);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _add(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _remove(route);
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
