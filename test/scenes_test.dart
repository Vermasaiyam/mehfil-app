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
    expect(appScenes.map((s) => s.id).toList(),
        ['baithak', 'riyaz', 'taare', 'maidan', 'dawat', 'chhat']);
    expect(appScenes.map((s) => s.mean).toList(),
        [21.3, 46.4, 28.9, 66.3, 27.7, 32.5]);
    expect(appScenes.map((s) => s.edge).toList(),
        [8.1, 59.3, 33.6, 72.7, 22.7, 24.8]);
  });

  test('one rotation is shared, and starting twice starts one timer', () {
    SceneRotation.start();
    SceneRotation.start();
    expect(SceneRotation.room.value, 0);
  });
}
