import 'dart:async';

import 'package:flutter/widgets.dart';

/// A periodic timer that only runs while the app is in the foreground.
///
/// Decorative ticks — a clock, a rotating quote, a greeting that flips at
/// midnight — have no reason to fire while the app is backgrounded, where they
/// would just wake the CPU for a repaint no one sees. This mixin cancels the
/// timer on background and restarts it (with one immediate tick to catch up) on
/// return.
///
/// Use: `with WidgetsBindingObserver, ForegroundTicker`, set [tickEvery] and
/// [onForegroundTick], then call [startTicker] in initState and [stopTicker] in
/// dispose.
mixin ForegroundTicker<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  Timer? _ticker;

  Duration get tickEvery;
  void onForegroundTick();

  void startTicker() {
    WidgetsBinding.instance.addObserver(this);
    _resumeTicker();
  }

  void _resumeTicker() => _ticker ??= Timer.periodic(tickEvery, (_) => onForegroundTick());

  void _pauseTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      onForegroundTick(); // catch up on whatever changed while away
      _resumeTicker();
    } else {
      _pauseTicker();
    }
  }

  void stopTicker() {
    _pauseTicker();
    WidgetsBinding.instance.removeObserver(this);
  }
}
