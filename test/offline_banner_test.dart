import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:mehfil_app/services/network_quality.dart';
import 'package:mehfil_app/widgets/offline_banner.dart';

/// A banner nobody can see must take up no room at all.
///
/// THE BUG THIS EXISTS TO PREVENT: this widget sat inside a `SafeArea` in the
/// shell, and a `SafeArea` pads whether or not its child has any size. Online —
/// which is nearly always — the banner collapsed to nothing but the padding
/// above it stayed, so the page began with a status-bar-tall strip of the
/// Scaffold's flat ink and the backdrop could never reach the top of the
/// screen. That strip is invisible in code review and obvious on a phone.
// The banner grades from NetworkQualityService now (offline / very poor / poor),
// so the fake just fixes the reported quality.
class _Fake extends NetworkQualityService {
  _Fake(this._q);
  final NetworkQuality _q;
  @override
  NetworkQuality get quality => _q;
}

Future<double> _height(WidgetTester tester, {required bool offline}) async {
  final svc = _Fake(offline ? NetworkQuality.offline : NetworkQuality.good);
  await tester.pumpWidget(
    MediaQuery(
      // A notch, so the inset is not zero and the mistake has somewhere to hide.
      data: const MediaQueryData(padding: EdgeInsets.only(top: 47)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: ChangeNotifierProvider<NetworkQualityService>.value(
          value: svc,
          child: const Align(alignment: Alignment.topLeft, child: OfflineBanner()),
        ),
      ),
    ),
  );
  // Not pumpAndSettle: the base service runs a periodic decay timer that never
  // settles. Pump past the banner's 250ms AnimatedSize instead; addTearDown
  // disposes the service so its timer isn't left pending at teardown.
  await tester.pump(const Duration(milliseconds: 300));
  final h = tester.getSize(find.byType(OfflineBanner)).height;
  svc.dispose(); // cancel the base service's decay timer before the test ends
  return h;
}

void main() {
  testWidgets('online, the banner reserves nothing — not even the notch', (t) async {
    expect(await _height(t, offline: false), 0);
  });

  testWidgets('offline, it clears the notch itself', (t) async {
    // Its own padding carries the inset now, so it is never under the status
    // bar even though nothing outside it reserves that room.
    expect(await _height(t, offline: true), greaterThan(47));
  });
}
