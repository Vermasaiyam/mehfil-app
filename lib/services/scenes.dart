import 'dart:async';

import 'package:flutter/foundation.dart';

/// THE ROOMS THE APP SITS IN — the website's `lib/scenes.ts`, in Dart.
///
/// Keep the two tables in step. Every number was MEASURED off the image, not
/// chosen by eye; the comments say what was measured and why it matters, and
/// re-measuring is required if a painting is replaced.
class AppScene {
  const AppScene({
    required this.id,
    required this.asset,
    required this.label,
    required this.opacity,
    required this.solid,
  });

  final String id;
  final String asset;

  /// For a picker, when there is one. Not rendered today.
  final String label;

  /// Equalises PRESENCE, not brightness. The three paintings differ 2.2x in
  /// mean luminance (21.3, 32.5, 46.4), so one opacity made the daylit room
  /// shout and the candlelit one whisper. Each is `0.58 * 21.3 / ownMean`.
  final double opacity;

  /// How far up the painting stays solid before fading, 0–1.
  ///
  /// The baithak barely needs it: its edges already resolve to near-black
  /// (median luminance 2) so it dissolves into AppInk.c900 by itself. The
  /// others do not — median 12 and 26, peaking at 59 and 191 where a window or
  /// lamp meets the frame — and without a deeper fade they read as photographs
  /// pasted over the app.
  final double solid;
}

const List<AppScene> appScenes = [
  AppScene(
    id: 'baithak',
    asset: 'assets/images/cover_image1.webp',
    label: 'The baithak',
    opacity: 0.58,
    solid: 0.58,
  ),
  AppScene(
    id: 'chhat',
    asset: 'assets/images/cover_image2.webp',
    label: 'A rooftop, city below',
    opacity: 0.38,
    solid: 0.48,
  ),
  AppScene(
    id: 'riyaz',
    asset: 'assets/images/cover_image3.webp',
    label: 'The practice room',
    opacity: 0.27,
    solid: 0.38,
  ),
];

/// Long on purpose: this is a room, not a slideshow. Noticing it change should
/// feel like looking up and finding the light has moved.
const Duration kSceneHold = Duration(seconds: 45);
const Duration kSceneFade = Duration(milliseconds: 2500);

/// The app is only ever a phone, where the crop puts the painting's lamplight
/// behind the faintest text. The website applies the same factor below its `md`
/// breakpoint (`--room-dim`), so both tables can hold the measured numbers.
const double kSceneDim = 0.78;

int nextSceneIndex(int current, [int total = -1]) {
  final n = total < 0 ? appScenes.length : total;
  if (n <= 0) return 0;
  return (current + 1) % n;
}

/// ONE rotation for the whole app.
///
/// `ArtworkBackdrop` is built by both the home shell and the player screen, and
/// the home tab stays alive inside an IndexedStack while the player is pushed
/// over it. A timer per widget meant two rotations running free, so the room
/// behind the player could disagree with the room behind the list underneath —
/// visible the moment you popped back. One notifier, one timer, every backdrop
/// reading the same value.
class SceneRotation {
  SceneRotation._();

  static final ValueNotifier<int> room = ValueNotifier<int>(0);
  static Timer? _timer;

  /// Idempotent — every backdrop calls it on build.
  static void start() {
    if (_timer != null || appScenes.length < 2) return;
    _timer = Timer.periodic(
      kSceneHold,
      (_) => room.value = nextSceneIndex(room.value),
    );
  }

  /// Tests only: without this a periodic timer outlives the test and the
  /// framework fails the case for a pending timer.
  @visibleForTesting
  static void stop() {
    _timer?.cancel();
    _timer = null;
    room.value = 0;
  }
}
