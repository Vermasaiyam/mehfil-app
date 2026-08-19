import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:mehfil_app/services/connectivity_service.dart';
import 'package:mehfil_app/widgets/offline_banner.dart';

/// A banner nobody can see must take up no room at all.
///
/// THE BUG THIS EXISTS TO PREVENT: this widget sat inside a `SafeArea` in the
/// shell, and a `SafeArea` pads whether or not its child has any size. Online —
/// which is nearly always — the banner collapsed to nothing but the padding
/// above it stayed, so the page began with a status-bar-tall strip of the
/// Scaffold's flat ink and the backdrop could never reach the top of the
/// screen. That strip is invisible in code review and obvious on a phone.
class _Fake extends ConnectivityService {
  _Fake(this._offline);
  final bool _offline;
  @override
  bool get offline => _offline;
  @override
  bool get online => !_offline;
}

Future<double> _height(WidgetTester tester, {required bool offline}) async {
  await tester.pumpWidget(
    MediaQuery(
      // A notch, so the inset is not zero and the mistake has somewhere to hide.
      data: const MediaQueryData(padding: EdgeInsets.only(top: 47)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: ChangeNotifierProvider<ConnectivityService>.value(
          value: _Fake(offline),
          child: const Align(alignment: Alignment.topLeft, child: OfflineBanner()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.getSize(find.byType(OfflineBanner)).height;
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
