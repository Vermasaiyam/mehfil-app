import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/widgets/sheet_frame.dart';

/// A bottom sheet's content never takes more than 88% of the screen: past that
/// it scrolls inside the frame, a scrollbar shows, and the bottom fade says
/// there is more until the end is reached. Short content shows no fade.
void main() {
  Widget host(Widget child, {double height = 600}) => MediaQuery(
        data: MediaQueryData(size: Size(360, height)),
        child: MaterialApp(
          home: Scaffold(
            body: Align(alignment: Alignment.bottomCenter, child: child),
          ),
        ),
      );

  testWidgets('tall content is capped and scrolls, with the fade until the end', (t) async {
    await t.pumpWidget(host(SheetFrame(
      child: Column(children: [for (var i = 0; i < 40; i++) SizedBox(height: 50, child: Text('row $i'))]),
    )));
    await t.pumpAndSettle();
    final frame = t.getSize(find.byType(SheetFrame));
    expect(frame.height, lessThanOrEqualTo(600 * 0.88 + 0.5));
    expect(find.byType(Scrollbar), findsOneWidget);
    // The fade is up while rows continue below the edge…
    final fade = find.byType(AnimatedOpacity);
    expect(t.widget<AnimatedOpacity>(fade).opacity, 1);
    // …and gone once the last row is scrolled into view.
    final scroll = find.byType(SingleChildScrollView);
    await t.drag(scroll, const Offset(0, -5000));
    await t.pumpAndSettle();
    expect(t.widget<AnimatedOpacity>(fade).opacity, 0);
    expect(find.text('row 39'), findsOneWidget);
  });

  testWidgets('short content fits, no fade', (t) async {
    await t.pumpWidget(host(const SheetFrame(child: SizedBox(height: 80, child: Text('hi')))));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(SheetFrame)).height, lessThan(200));
    expect(t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 0);
  });
}
