import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// LITE MODE: the blur comes off when this phone cannot afford it.
///
/// `BackdropFilter` is the most expensive widget the app uses. Each one forces
/// a saveLayer and re-blurs whatever is behind it EVERY FRAME, whether or not
/// anything changed — and the home screen stacks three full-width ones (the
/// artwork wash and both pinned bars) before a single card is drawn. On a
/// budget Android, where Impeller falls back to GLES, that alone overruns the
/// frame budget and the whole app reads as dropping frames while other apps on
/// the same phone are fine. The library sheet is the one screen with no blur at
/// all, and it is the one screen people said was smooth.
///
/// WHY MEASURED AND NOT GUESSED: the obvious alternative is to read RAM or the
/// core count and call it low-end. The website does that and it is a poor
/// proxy — budget chips ship eight weak cores and report the same 8 a laptop
/// does. Here we can simply watch the real thing. If this device is actually
/// missing frames, it gets the cheap path; if it is not, nothing changes. That
/// also covers the phone made slow by something other than its spec sheet: a
/// hot battery, a low-power mode, fifty tabs of someone else's app.
class Perf {
  Perf._();

  /// True when expensive effects should be skipped. Widgets listen to this.
  ///
  /// Sticky FOR THE SESSION once it turns on: flipping the blur back mid-scroll
  /// because two good frames arrived would be a visible pop, and the flat
  /// version is not a downgrade anyone notices.
  static final ValueNotifier<bool> lite = ValueNotifier<bool>(false);

  static const _key = 'perf_lite';

  static bool _watching = false;
  static int _seen = 0;
  static int _janky = 0;

  /// Ignore the first frames: launch is janky on every device, and judging a
  /// phone by its worst moment would put good hardware on the cheap path.
  static const _warmupFrames = 30;

  /// Enough frames to be a real sample without dragging the decision out —
  /// roughly two and a half seconds of scrolling at 60Hz.
  static const _sampleFrames = 150;

  /// Above this share of dropped frames, the effects are costing more than they
  /// are worth. Deliberately forgiving: a handful of slow frames is normal, and
  /// a phone that is merely busy for a moment should not lose the look.
  static const _jankyShare = 0.18;

  /// Start in the mode this phone ended in last time, then re-measure.
  ///
  /// Persisted so a slow phone does not spend its first three seconds janking
  /// through the measurement on every single launch. Re-measured anyway, so the
  /// decision self-corrects: a device wrongly flagged during one bad launch is
  /// not stuck that way forever.
  static Future<void> start() async {
    if (_watching) return;
    _watching = true;

    // Someone who asked the system to reduce motion has already answered this
    // question; skip the measurement and honour it. Matches widgets/shimmer.dart
    // and the website's reduce-motion rule.
    if (PlatformDispatcher.instance.accessibilityFeatures.disableAnimations) {
      lite.value = true;
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_key) ?? false) lite.value = true;
    } catch (_) {
      // No preferences is not a reason to fail to start; measurement still runs.
    }

    SchedulerBinding.instance.addTimingsCallback(_onFrames);
  }

  static void _onFrames(List<FrameTiming> timings) {
    for (final t in timings) {
      _seen++;
      if (_seen <= _warmupFrames) continue;
      if (isJanky(t.totalSpan.inMicroseconds, budgetMicros())) _janky++;
      if (_seen - _warmupFrames < _sampleFrames) continue;

      SchedulerBinding.instance.removeTimingsCallback(_onFrames);
      final struggling = tooSlow(_janky, _sampleFrames);
      if (struggling) lite.value = true; // sticky: never turned back off here
      unawaited(_remember(struggling));
      return;
    }
  }

  static Future<void> _remember(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {
      // Losing the hint only costs one more measurement next launch.
    }
  }

  /// This display's frame budget. Read from the display rather than assumed to
  /// be 16ms, so a 120Hz phone is judged against 8ms and a 60Hz one is not held
  /// to a standard its panel cannot show.
  static int budgetMicros() {
    final rate = PlatformDispatcher.instance.views.isEmpty
        ? 60.0
        : PlatformDispatcher.instance.views.first.display.refreshRate;
    return (1000000 / (rate > 0 ? rate : 60)).round();
  }

  /// A frame that missed its slot badly enough to be seen.
  ///
  /// TWO budgets, not one. A frame a whisker over budget is normal and
  /// invisible; one that takes twice the budget is a frame the display did not
  /// get, which is exactly what "frame drops" means to the person holding the
  /// phone.
  static bool isJanky(int totalSpanMicros, int budgetMicros) =>
      totalSpanMicros > budgetMicros * 2;

  /// Whether that many dropped frames out of [sampled] means the effects should
  /// come off. Pure, so the rule is testable without a GPU.
  static bool tooSlow(int janky, int sampled) =>
      sampled > 0 && janky / sampled > _jankyShare;

  /// Test seam — resets the decision and the counters.
  @visibleForTesting
  static void resetForTest() {
    _watching = false;
    _seen = 0;
    _janky = 0;
    lite.value = false;
  }
}
