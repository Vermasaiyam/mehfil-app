import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// One source of truth for "is the phone online". Drives the offline banner and
/// every offline guard, so they never disagree.
class ConnectivityService extends ChangeNotifier {
  ConnectivityService() {
    _init();
  }

  bool _online = true;
  bool get online => _online;
  bool get offline => !_online;

  StreamSubscription<List<ConnectivityResult>>? _sub;

  Future<void> _init() async {
    try {
      _apply(await Connectivity().checkConnectivity());
      // The plugin's event channel can deliver an error, and an unhandled
      // stream error is reported as a crash. Not knowing the connection is the
      // state this service already defaults to: online, blocking nothing.
      _sub = Connectivity()
          .onConnectivityChanged
          .listen(_apply, onError: (_) => _online = true);
    } catch (_) {
      _online = true; // if we can't tell, don't block anything.
    }
  }

  void _apply(List<ConnectivityResult> results) {
    final online = results.any((r) => r != ConnectivityResult.none);
    if (online != _online) {
      _online = online;
      notifyListeners();
    }
  }

  /// Re-read connectivity now, rather than waiting for the next change event.
  /// Android's connectivity stream coalesces/defers callbacks under Doze, so a
  /// transition that happened while the app was backgrounded for a long time may
  /// never be delivered — leaving [online] stuck on a stale value. Called on
  /// resume so a reopened app doesn't wrongly think it's offline (which blocks
  /// search, open, radio and the home shelves → the "nothing works" symptom).
  Future<void> refresh() async {
    try {
      _apply(await Connectivity().checkConnectivity());
    } catch (_) {/* if we can't tell, leave the last known value */}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
