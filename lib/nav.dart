import 'package:flutter/material.dart';

DateTime? _lastPushAt;
String? _lastPushName;

/// Push [route] unless it's an accidental duplicate — a fast double-tap fires
/// two pushes of the same screen before the first has settled, opening it
/// twice. We ignore a second push of the same named route within a short
/// window. Named routes only (an unnamed route is never debounced), so distinct
/// screens are unaffected.
///
/// ponytail: time+name debounce; "already on top" misses same-frame taps.
Future<T?> pushOnce<T>(BuildContext context, Route<T> route) {
  if (_isDuplicate(route.settings.name)) return Future.value(null);
  return Navigator.of(context).push(route);
}

/// Same guard, driven off a [NavigatorState] (e.g. a global navigatorKey).
Future<T?> pushOnceNav<T>(NavigatorState nav, Route<T> route) {
  if (_isDuplicate(route.settings.name)) return Future.value(null);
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
