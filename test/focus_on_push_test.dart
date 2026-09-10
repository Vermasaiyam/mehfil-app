import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/nav.dart';

/// Opening ANY route while a text box has focus must not hand the focus (and
/// the keyboard) back to that box when the route closes — the "keyboard opens
/// on add to queue" bug, fixed once in the navigator observer for every sheet,
/// dialog and screen in the app.
void main() {
  testWidgets('a popped route does not refocus the text box behind it', (tester) async {
    final node = FocusNode();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [navTracker],
      home: Scaffold(body: TextField(focusNode: node)),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(node.hasFocus, isTrue);

    final ctx = tester.element(find.byType(TextField));
    showModalBottomSheet<void>(context: ctx, builder: (_) => const SizedBox(height: 100));
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse); // dropped as the sheet opened

    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse); // and NOT restored when it closed
  });

  testWidgets('a dialog that wants its own field focused still gets it', (tester) async {
    final behind = FocusNode();
    final inDialog = FocusNode();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [navTracker],
      home: Scaffold(body: TextField(focusNode: behind)),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final ctx = tester.element(find.byType(TextField));
    showDialog<void>(
      context: ctx,
      builder: (_) => Dialog(child: TextField(focusNode: inDialog, autofocus: true)),
    );
    await tester.pumpAndSettle();
    expect(inDialog.hasFocus, isTrue); // the dialog's own box has the keyboard
    expect(behind.hasFocus, isFalse);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    expect(behind.hasFocus, isFalse); // and the box behind stays quiet after
  });

  testWidgets('leaving the app drops a focused box only if its keyboard was already hidden',
      (tester) async {
    final node = FocusNode();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TextField(focusNode: node))));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(node.hasFocus, isTrue);

    // Keyboard up (a bottom inset) → still typing; leaving keeps the box.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    dropStaleFocusOnLeave();
    await tester.pump();
    expect(node.hasFocus, isTrue);

    // Keyboard already dismissed (no inset) → leaving drops the stale focus, so
    // coming back cannot pop the keyboard unasked.
    tester.view.viewInsets = FakeViewPadding.zero;
    dropStaleFocusOnLeave();
    await tester.pump();
    expect(node.hasFocus, isFalse);
  });
}
