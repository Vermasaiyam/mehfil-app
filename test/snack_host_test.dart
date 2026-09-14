import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/nav.dart';

/// A toast fired while a modal bottom sheet is open must be drawn ABOVE the
/// sheet (it used to land in the home Scaffold, hidden behind the barrier), and
/// exactly once — the route Scaffolds must not draw a second copy.
void main() {
  Widget app() => MaterialApp(
        scaffoldMessengerKey: scaffoldMessengerKey,
        navigatorObservers: [navTracker],
        builder: (context, child) =>
            SnackHost(viewInsetBottom: 0, child: child ?? const SizedBox()),
        home: const Scaffold(
          bottomNavigationBar: SizedBox(height: 60),
          body: Center(child: Text('home')),
        ),
      );

  testWidgets('toast shows once, above an open bottom sheet', (tester) async {
    await tester.pumpWidget(app());
    final ctx = tester.element(find.text('home'));
    showModalBottomSheet<void>(
      context: ctx,
      builder: (_) => const SizedBox(height: 300, child: Text('sheet')),
    );
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);

    rootMessenger.showSnackBar(const SnackBar(content: Text('toast')));
    await tester.pumpAndSettle();
    expect(find.text('toast'), findsOneWidget); // not duplicated per Scaffold

    // Tapping where the toast is must hit the toast, not the sheet/barrier:
    // i.e. it is on top. A tap on the barrier would have closed the sheet.
    await tester.tap(find.byType(SnackBar), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);
    // Let the toast close, so the host goes idle again (shared state).
    rootMessenger.clearSnackBars();
    await tester.pumpAndSettle();
  });

  testWidgets('an idle host lets taps through to the app', (tester) async {
    var hit = false;
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: scaffoldMessengerKey,
      builder: (context, child) =>
          SnackHost(viewInsetBottom: 0, child: child ?? const SizedBox()),
      home: Scaffold(
        body: Center(
            child: TextButton(onPressed: () => hit = true, child: const Text('tap'))),
      ),
    ));
    await tester.tap(find.text('tap'));
    expect(hit, isTrue);
  });

  testWidgets('with a toast up, the rest of the screen still scrolls and taps',
      (tester) async {
    var hit = false;
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: scaffoldMessengerKey,
      builder: (context, child) =>
          SnackHost(viewInsetBottom: 0, child: child ?? const SizedBox()),
      home: Scaffold(
        body: ListView(
          children: [
            TextButton(onPressed: () => hit = true, child: const Text('tap')),
            for (var i = 0; i < 40; i++) SizedBox(height: 80, child: Text('row $i')),
          ],
        ),
      ),
    ));
    rootMessenger.showSnackBar(const SnackBar(
        content: Text('toast'), duration: Duration(minutes: 1)));
    await tester.pumpAndSettle();
    expect(find.text('toast'), findsOneWidget);

    // A drag in the middle of the screen — well clear of the toast — scrolls.
    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('row 5')).dy, lessThan(200));
    // …and a tap there reaches the app.
    await tester.drag(list, const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('tap'));
    expect(hit, isTrue);
    // The toast itself still takes its own taps (it is on top).
    await tester.tap(find.byType(SnackBar), warnIfMissed: false);
    rootMessenger.clearSnackBars();
    await tester.pumpAndSettle();
  });
}
