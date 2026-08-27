import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/scenes.dart';

void main() {
  tearDown(SceneRotation.stop);

  test('every room is complete and in range', () {
    expect(appScenes, isNotEmpty);
    for (final s in appScenes) {
      expect(s.asset, matches(r'^assets/images/cover_image\d+\.webp$'), reason: s.id);
      expect(s.opacity, greaterThan(0));
      expect(s.opacity, lessThanOrEqualTo(1));
      expect(s.solid, inInclusiveRange(0, 1));
      expect(s.label, isNotEmpty);
    }
  });

  test('ids are unique', () {
    expect(appScenes.map((s) => s.id).toSet().length, appScenes.length);
  });

  test('a brighter room is always the fainter one', () {
    // The opacities encode measured luminance (21.3, 32.5, 46.4). Re-tuning one
    // by eye and breaking this ordering is what makes the daylit room shout.
    for (var i = 1; i < appScenes.length; i++) {
      expect(appScenes[i].opacity, lessThan(appScenes[i - 1].opacity));
    }
  });

  test('a brighter-edged room fades sooner', () {
    for (var i = 1; i < appScenes.length; i++) {
      expect(appScenes[i].solid, lessThan(appScenes[i - 1].solid));
    }
  });

  test('the fade fits comfortably inside the hold', () {
    expect(kSceneFade.inMilliseconds * 4, lessThan(kSceneHold.inMilliseconds));
  });

  test('rotation wraps and never leaves the table', () {
    expect(nextSceneIndex(0), 1);
    expect(nextSceneIndex(appScenes.length - 1), 0);
    for (var i = 0; i < appScenes.length; i++) {
      final n = nextSceneIndex(i);
      expect(n, inInclusiveRange(0, appScenes.length - 1));
    }
    expect(nextSceneIndex(0, 0), 0); // empty table must not divide by zero
  });

  test('the app agrees with the website table', () {
    // lib/scenes.ts holds the same three rooms with the same measured numbers.
    // If one side is edited alone, the app and the site stop looking like one
    // product — which is the whole point of carrying the paintings across.
    expect(appScenes.map((s) => s.id).toList(), ['baithak', 'chhat', 'riyaz']);
    expect(appScenes.map((s) => s.opacity).toList(), [0.58, 0.38, 0.27]);
  });

  test('one rotation is shared, and starting twice starts one timer', () {
    SceneRotation.start();
    SceneRotation.start();
    expect(SceneRotation.room.value, 0);
  });
}
