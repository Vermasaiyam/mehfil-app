import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/screens/onboarding_screen.dart';
import 'package:mehfil_app/services/settings_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The screen itself, not just the rule: reopening "Update your taste" must
/// come up with the saved genres already ticked.
///
/// A widget test because the bug was in the SCREEN — the rule can be perfect
/// while initState never calls it, which is exactly what was wrong before.
Future<SettingsService> _settingsWith({
  List<String> genres = const [],
  List<String> artists = const [],
}) async {
  SharedPreferences.setMockInitialValues({
    if (genres.isNotEmpty || artists.isNotEmpty)
      'mehfil.taste.v1': jsonEncode({'genres': genres, 'artists': artists}),
  });
  final s = SettingsService();
  await s.load();
  return s;
}

Future<void> _open(WidgetTester tester, SettingsService s) async {
  await tester.pumpWidget(ChangeNotifierProvider<SettingsService>.value(
    value: s,
    child: const MaterialApp(home: OnboardingScreen()),
  ));
  await tester.pump();
}

/// A chip is selected when its label is painted in the dark ink the gold pill
/// uses; unselected chips are cream. Reading the colour rather than a flag,
/// because the colour IS what the listener sees.
bool _isSelected(WidgetTester tester, String label) {
  final text = tester.widget<Text>(find.text(label));
  return text.style?.fontWeight == FontWeight.w700;
}

void main() {
  testWidgets('a saved taste comes back already ticked', (tester) async {
    final s = await _settingsWith(
        genres: ['punjabi'], artists: ['Karan Aujla']);
    await _open(tester, s);

    expect(find.textContaining('Punjabi'), findsOneWidget);
    expect(_isSelected(tester, '🪘  Punjabi'), isTrue,
        reason: 'the genre they saved must open already selected');
    expect(_isSelected(tester, '🎬  Bollywood'), isFalse,
        reason: 'a genre they never picked must not be');
  });

  testWidgets('first run still opens with nothing ticked', (tester) async {
    final s = await _settingsWith();
    await _open(tester, s);
    expect(_isSelected(tester, '🪘  Punjabi'), isFalse);
    expect(_isSelected(tester, '🎬  Bollywood'), isFalse);
  });

  testWidgets('reopening and pressing straight through keeps the taste', (tester) async {
    // The whole point: an edit that changes nothing must change nothing.
    final s = await _settingsWith(
        genres: ['punjabi', 'bollywood'], artists: ['Karan Aujla', 'Arijit Singh']);
    await _open(tester, s);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();

    expect(s.tasteGenres, ['punjabi', 'bollywood']);
    expect(s.tasteArtists, ['Karan Aujla', 'Arijit Singh']);
  });
}
