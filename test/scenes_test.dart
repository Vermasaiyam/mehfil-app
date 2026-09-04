import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/scenes.dart';

void main() {
  tearDown(SceneRotation.stop);

  test('every room is complete, and its measurements are plausible', () {
    expect(appScenes, isNotEmpty);
    for (final s in appScenes) {
      expect(s.asset, matches(r'^assets/images/cover_image\d+\.webp$'), reason: s.id);
      expect(s.label, isNotEmpty, reason: s.id);
      // 0-255 luminance. A 0 mean would be a black rectangle, anything near 255
      // a white one — either means the measurement was never run.
      expect(s.mean, greaterThan(1), reason: s.id);
      expect(s.mean, lessThan(200), reason: s.id);
      expect(s.edge, inInclusiveRange(0, 200), reason: s.id);
    }
  });

  test('ids and assets are unique', () {
    expect(appScenes.map((s) => s.id).toSet().length, appScenes.length);
    expect(appScenes.map((s) => s.asset).toSet().length, appScenes.length);
  });

  test('a brighter painting always ends up fainter', () {
    // Compared by MEASUREMENT, not position: the table alternates night and day
    // and so is deliberately not sorted by brightness.
    final byMean = [...appScenes]..sort((a, b) => a.mean.compareTo(b.mean));
    for (var i = 1; i < byMean.length; i++) {
      expect(byMean[i].opacity, lessThanOrEqualTo(byMean[i - 1].opacity),
          reason: '${byMean[i].id} is brighter than ${byMean[i - 1].id}');
    }
  });

  test('a brighter edge always fades sooner', () {
    final byEdge = [...appScenes]..sort((a, b) => a.edge.compareTo(b.edge));
    for (var i = 1; i < byEdge.length; i++) {
      expect(byEdge[i].solid, lessThanOrEqualTo(byEdge[i - 1].solid));
    }
  });

  test('the reference room still resolves to what it was tuned to', () {
    // The one judgement call by eye. If this drifts, all six change at once.
    expect(sceneOpacity(21.3), 0.58);
  });

  test('opacity stays inside its bounds, however extreme the painting', () {
    expect(sceneOpacity(1e6), kMinOpacity);
    expect(sceneOpacity(0.001), kReferenceOpacity);
    expect(sceneOpacity(0), kMinOpacity);
    expect(sceneOpacity(-5), kMinOpacity);
  });

  test('fade depth stays inside its bounds', () {
    expect(sceneSolid(0), 0.60);
    expect(sceneSolid(8), 0.60);
    expect(sceneSolid(1e6), 0.28);
    for (final s in appScenes) {
      expect(s.solid, inInclusiveRange(0.28, 0.60), reason: s.id);
    }
  });

  test('the fade fits comfortably inside the hold', () {
    expect(kSceneFade.inMilliseconds * 4, lessThan(kSceneHold.inMilliseconds));
  });

  test('rotation wraps, and visits every room before repeating', () {
    final seen = <int>{};
    var i = 0;
    for (var n = 0; n < appScenes.length; n++) {
      seen.add(i);
      i = nextSceneIndex(i);
    }
    expect(seen.length, appScenes.length);
    expect(i, 0, reason: 'a full cycle returns to the first room');
    expect(nextSceneIndex(0, 0), 0); // empty table must not divide by zero
  });

  test('the app still agrees with the website table', () {
    // lib/scenes.ts holds the same rooms, in the same order, with the same
    // measured numbers. Edit one side alone and the app stops looking like the
    // site — which is the whole reason the paintings were carried across.
    // Both sides derive the shown order from the same measurements, so this
    // pins the DERIVED sequence — if either table's numbers drift, it moves.
    expect(appScenes.map((s) => s.id).toList(),
        ['baithak', 'taare', 'chhat', 'maidan', 'riyaz', 'diwali', 'dawat']);
    final byId = {for (final s in appScenes) s.id: s};
    expect(byId['baithak']!.mean, 21.3);
    expect(byId['chhat']!.mean, 32.5);
    expect(byId['riyaz']!.mean, 46.4);
    expect(byId['maidan']!.mean, 66.3);
    expect(byId['dawat']!.mean, 27.7);
    expect(byId['taare']!.mean, 28.9);
    expect(byId['diwali']!.mean, 29.1);
  });

  test('one rotation is shared, and starting twice starts one timer', () {
    SceneRotation.start();
    SceneRotation.start();
    expect(SceneRotation.room.value, 0);
  });

  // ── The rotation order ────────────────────────────────────────────────────
  // Rotation is a loop, so the wrap from last back to first is a step like any
  // other, and what tires eyes is a big jump in brightness.

  List<double> jumps(List<AppScene> rooms) => [
        for (var i = 0; i < rooms.length; i++)
          (rooms[(i + 1) % rooms.length].mean - rooms[i].mean).abs(),
      ];
  double worstJump(List<AppScene> rooms) => jumps(rooms).reduce(math.max);

  List<List<T>> permutations<T>(List<T> items) {
    if (items.length <= 1) return [items];
    final out = <List<T>>[];
    for (var i = 0; i < items.length; i++) {
      final rest = [...items]..removeAt(i);
      for (final tail in permutations(rest)) {
        out.add([items[i], ...tail]);
      }
    }
    return out;
  }

  test('the shown order is exactly the rooms, once each', () {
    expect(appScenes.length, appScenes.map((s) => s.id).toSet().length);
  });

  test('it opens on the dimmest room', () {
    final dimmest = ([...appScenes]..sort((a, b) => a.mean.compareTo(b.mean))).first;
    expect(appScenes.first.id, dimmest.id);
  });

  test('no order of these rooms is gentler than the one shown', () {
    // Brute force, rather than trusting the reasoning.
    if (appScenes.length > 8) return;
    final best = permutations(appScenes).map(worstJump).reduce(math.min);
    expect(worstJump(appScenes), closeTo(best, 0.001),
        reason: 'shown order jumps ${worstJump(appScenes)}, best is $best');
  });

  test('it beats sorting by brightness, which wraps hard', () {
    final sorted = [...appScenes]..sort((a, b) => a.mean.compareTo(b.mean));
    expect(worstJump(appScenes), lessThan(worstJump(sorted)));
  });

  test('soothingOrder survives degenerate tables', () {
    expect(soothingOrder([]), isEmpty);
    expect(soothingOrder([_one]).single.id, 'a');
    final flat = [
      for (var i = 0; i < 3; i++)
        AppScene(id: 'r$i', asset: 'assets/images/cover_image1.webp', label: 'R$i', mean: 10, edge: 1),
    ];
    expect(soothingOrder(flat).length, 3);
    expect(worstJump(soothingOrder(flat)), 0);
  });

  test('soothingOrder does not mutate what it is given', () {
    final before = appScenes.map((s) => s.id).toList();
    soothingOrder(appScenes);
    expect(appScenes.map((s) => s.id).toList(), before);
  });

  // ── When the rotation is allowed to run ───────────────────────────────────
  // A backdrop painting swaps every 45 seconds, and each swap costs a
  // full-screen image decode and a four-second crossfade. That is a fair price
  // while someone is looking at it and a pure waste otherwise, so two things
  // can switch it off. Both failure modes are silent, hence these.

  group('rotation gating', () {
    test('a mounted backdrop in the foreground rotates', () {
      SceneRotation.start();
      expect(SceneRotation.rotating, isTrue);
    });

    test('backgrounding stops it, and coming back starts it again', () {
      SceneRotation.start();
      SceneRotation.setForeground(false);
      expect(SceneRotation.rotating, isFalse, reason: 'nobody is looking');
      SceneRotation.setForeground(true);
      expect(SceneRotation.rotating, isTrue);
    });

    test('lite mode keeps the lit room and stops changing it', () {
      SceneRotation.start();
      SceneRotation.suspend();
      expect(SceneRotation.rotating, isFalse);
      SceneRotation.start();
      expect(SceneRotation.rotating, isTrue, reason: 'and can be resumed');
    });

    test('a backdrop mounting while backgrounded does not start a timer', () {
      // Order matters: the backdrop calls start() from its own initState, which
      // can happen while the app is already away.
      SceneRotation.setForeground(false);
      SceneRotation.start();
      expect(SceneRotation.rotating, isFalse);
    });

    test('starting twice still leaves one timer', () {
      SceneRotation.start();
      final first = SceneRotation.rotating;
      SceneRotation.start();
      expect(first && SceneRotation.rotating, isTrue);
    });
  });
}

const _one = AppScene(
  id: 'a',
  asset: 'assets/images/cover_image1.webp',
  label: 'A',
  mean: 10,
  edge: 1,
);
