import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// THE ROOMS THE APP SITS IN — the website's `lib/scenes.ts`, in Dart.
///
/// Keep the two tables in step; a test asserts they still agree. Each room
/// carries the two numbers MEASURED off its own image and the tuning is DERIVED
/// from them — nothing here is set by eye. Across six paintings, mean luminance
/// spans 2.7x and edge luminance 9x, so one opacity left the daylit maidan
/// shouting over the text and the candlelit baithak invisible.
///
/// To add a room: `python3 tools/measure-scene.py design/cover_imageN.png N` in
/// the website repo, then paste the two numbers into both tables.

class AppScene {
  const AppScene({
    required this.id,
    required this.asset,
    required this.label,
    required this.mean,
    required this.edge,
  });

  final String id;
  final String asset;

  /// For a picker, when there is one.
  final String label;

  /// Measured mean luminance, 0-255. Drives opacity.
  final double mean;

  /// Measured 90th-percentile luminance around the image's edge ring, 0-255.
  /// Drives how far the painting fades before it meets AppInk.c900. p90 rather
  /// than max, so one blown-out candle wick does not decide the whole fade.
  final double edge;

  /// How present this room is. See [sceneOpacity].
  double get opacity => sceneOpacity(mean);

  /// How far up it stays solid, 0-1. See [sceneSolid].
  double get solid => sceneSolid(edge);
}

/// The baithak, tuned by eye against real text — the one judgement call every
/// other room is scaled against.
const double kReferenceMean = 21.3;
const double kReferenceOpacity = 0.58;

/// Below this a room is no longer a room, just a smudge.
const double kMinOpacity = 0.15;

/// A painting three times brighter gets a third of the opacity, so every room
/// lands where the baithak landed.
double sceneOpacity(double mean) {
  if (!(mean > 0)) return kMinOpacity;
  final raw = kReferenceOpacity * kReferenceMean / mean;
  return (raw.clamp(kMinOpacity, kReferenceOpacity) * 100).round() / 100;
}

/// How far up the painting stays solid before fading, 0-1.
///
/// A room whose edges are already near-black needs almost no fade — it
/// dissolves into AppInk.c900 by itself. One with a lit window or a lamp at the
/// frame needs a deep one or it reads as a photograph pasted over the app.
/// Halving in edge brightness buys 8 more points of solid, a curve fitted to
/// the three rooms that were first tuned by hand.
double sceneSolid(double edge) {
  final e = math.max(edge, 1.0);
  final raw = 60 - 8 * (math.log(e / 8) / math.ln2);
  return raw.clamp(28.0, 60.0) / 100;
}

/// The rooms, in the order the files are numbered. NOT the order they are shown
/// in — [appScenes] decides that, from the measurements.
const List<AppScene> _rooms = [
  AppScene(
    id: 'baithak',
    asset: 'assets/images/cover_image1.webp',
    label: 'The baithak',
    mean: 21.3,
    edge: 8.1,
  ),
  AppScene(
    id: 'chhat',
    asset: 'assets/images/cover_image2.webp',
    label: 'A rooftop, city below',
    mean: 32.5,
    edge: 24.8,
  ),
  AppScene(
    id: 'riyaz',
    asset: 'assets/images/cover_image3.webp',
    label: 'The practice room',
    mean: 46.4,
    edge: 59.3,
  ),
  AppScene(
    id: 'maidan',
    asset: 'assets/images/cover_image4.webp',
    label: 'Golden hour on the maidan',
    mean: 66.3,
    edge: 72.7,
  ),
  AppScene(
    id: 'dawat',
    asset: 'assets/images/cover_image5.webp',
    label: 'A rooftop dawat',
    mean: 27.7,
    edge: 22.7,
  ),
  AppScene(
    id: 'taare',
    asset: 'assets/images/cover_image6.webp',
    label: 'Counting stars',
    mean: 28.9,
    edge: 33.6,
  ),
  AppScene(
    id: 'diwali',
    asset: 'assets/images/cover_image7.webp',
    label: 'Diwali on the ghat',
    mean: 29.1,
    edge: 18.0,
  ),
];

/// THE GENTLEST CYCLE THROUGH THE ROOMS.
///
/// Rotation is a LOOP, so every room has two neighbours and the jump from the
/// last back to the first counts as much as any other. What tires eyes is a big
/// jump in brightness, so the order that matters is the one whose largest single
/// step is as small as possible.
///
/// Sorting by brightness is the obvious answer and it is wrong: it climbs
/// gently then falls off a cliff at the wrap, dimmest straight after brightest.
/// Alternating dark and bright — which this used to do, so consecutive rooms
/// felt distinct — is worse still, and is exactly the flicker being avoided.
///
/// So: sort by brightness, deal the rooms alternately onto two paths, and walk
/// up one and back down the other. The cycle rises and falls once instead of
/// sawtoothing. For the six rooms today that is a worst step of 33.8 against
/// 45.0 sorted-and-wrapped and 38.6 alternating — and 33.8 is the true optimum,
/// confirmed against all 720 possible orders in the tests.
///
/// It also starts on the dimmest room, which is the right thing to open on.
List<AppScene> soothingOrder(List<AppScene> rooms) {
  final sorted = [...rooms]..sort((a, b) => a.mean.compareTo(b.mean));
  final up = <AppScene>[];
  final down = <AppScene>[];
  for (var i = 0; i < sorted.length; i++) {
    (i.isEven ? up : down).add(sorted[i]);
  }
  return [...up, ...down.reversed];
}

/// The rooms in the order they are actually shown.
final List<AppScene> appScenes = soothingOrder(_rooms);

/// Long on purpose: this is a room, not a slideshow. Noticing it change should
/// feel like looking up and finding the light has moved.
const Duration kSceneHold = Duration(seconds: 45);
/// The cross-fade itself.
///
/// Four seconds, not two and a half: the slower the dissolve, the less there is
/// for an eye to catch. At this length the change is something you notice having
/// happened rather than something you watch happen.
const Duration kSceneFade = Duration(milliseconds: 4000);

/// The app is only ever a phone, where the crop puts the painting's lamplight
/// behind the faintest text. The website applies the same factor below its `md`
/// breakpoint (`--room-dim`), so both tables can hold the measured numbers.
const double kSceneDim = 0.62;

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

  /// Whether a backdrop is mounted and wants rotation at all.
  static bool _wanted = false;

  /// Whether the app is on screen. A rotation nobody can see is a CPU wakeup
  /// every 45s, and it queues a four-second crossfade to play the moment
  /// someone comes back — motion they did not ask for, on a phone they had put
  /// down. Fed from main.dart's lifecycle observer, which already exists;
  /// SceneRotation deliberately does not reach for WidgetsBinding itself, so it
  /// stays testable without a binding.
  static bool _foreground = true;

  /// Idempotent — every backdrop calls it on build.
  static void start() {
    _wanted = true;
    _apply();
  }

  /// Keep the room that is lit and stop changing it.
  ///
  /// Lite mode's answer, matching the website: the painting IS the app's
  /// identity, so it stays, but a weak phone should not spend a full-screen
  /// image decode and a four-second crossfade on it every 45 seconds.
  static void suspend() {
    _wanted = false;
    _apply();
  }

  /// The app came to the front, or left it.
  static void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _apply();
  }

  static void _apply() {
    if (_wanted && _foreground && appScenes.length >= 2) {
      _timer ??= Timer.periodic(
        kSceneHold,
        (_) => room.value = nextSceneIndex(room.value),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Whether the rotation timer is actually running. Exposed so the gating can
  /// be tested — getting it wrong is invisible, and the failure mode is a timer
  /// quietly waking the CPU forever.
  @visibleForTesting
  static bool get rotating => _timer != null;

  /// Tests only: without this a periodic timer outlives the test and the
  /// framework fails the case for a pending timer.
  @visibleForTesting
  static void stop() {
    _timer?.cancel();
    _timer = null;
    _wanted = false;
    _foreground = true;
    room.value = 0;
  }
}
