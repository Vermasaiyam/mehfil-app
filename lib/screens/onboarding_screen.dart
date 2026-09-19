import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/taste_genres.dart';
import '../services/settings_service.dart';
import '../theme.dart';
import '../services/market.dart';

/// First-run personalization: pick a few genres, then a few artists, so the
/// otherwise-empty home lands full of songs the listener actually likes. Fully
/// skippable — skipping just shows popular songs and they can pick later.
/// Captures the taste and pops; the home fills itself from it (see HomeIntro).
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
        settings: const RouteSettings(name: 'onboarding'),
        fullscreenDialog: true,
        builder: (_) => const OnboardingScreen(),
      );

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0; // 0 = genres, 1 = artists
  final _genres = <String>{};
  final _artists = <String>{};

  /// REOPENED TO EDIT → START FROM WHAT IS ALREADY SAVED.
  ///
  /// Settings offers this screen as "Update your taste", but it opened with
  /// nothing ticked, so updating one genre meant remembering and re-ticking
  /// every other — and pressing Done on the empty picker replaced a full taste
  /// with an empty one. First run is unaffected: there is nothing saved, so the
  /// picker is empty exactly as before.
  ///
  /// Reads the service rather than the account directly, so a taste set on the
  /// website or another phone (adopted into settings on launch — see main.dart)
  /// is what shows up here too.
  @override
  void initState() {
    super.initState();
    final set = context.read<SettingsService>();
    final saved = tasteForEditing(set.tasteGenres, set.tasteArtists);
    _genres.addAll(saved.genres);
    _artists.addAll(saved.artists);
  }

  /// Every artist across the picked genres, in genre order, de-duplicated —
  /// what the second step offers.
  List<String> get _artistChoices {
    final seen = <String>{};
    final out = <String>[];
    for (final id in _genres) {
      for (final a in genreById(id, market())?.artists ?? const <String>[]) {
        if (seen.add(a)) out.add(a);
      }
    }
    return out;
  }

  void _next() {
    if (_step == 0) {
      // Drop any picked artists no longer offered (a genre was deselected).
      _artists.removeWhere((a) => !_artistChoices.contains(a));
      setState(() => _step = 1);
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    final nav = Navigator.of(context);
    await context
        .read<SettingsService>()
        .setTaste(_genres.toList(), _artists.toList());
    if (nav.canPop()) nav.pop();
  }

  Future<void> _skip() async {
    final nav = Navigator.of(context);
    await context.read<SettingsService>().markTasteSkipped();
    if (nav.canPop()) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final onGenres = _step == 0;
    final canGo = onGenres ? _genres.isNotEmpty : _artists.isNotEmpty;
    return Scaffold(
      backgroundColor: AppInk.c900,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top bar: back (step 2) + Skip.
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 8, 0),
              child: Row(
                children: [
                  if (!onGenres)
                    IconButton(
                      onPressed: () => setState(() => _step = 0),
                      icon: const Icon(Icons.arrow_back_rounded, color: Cream.c200),
                    )
                  else
                    const SizedBox(width: 48),
                  const Spacer(),
                  TextButton(
                    onPressed: _skip,
                    child: const Text('Skip',
                        style: TextStyle(color: Cream.c400, fontSize: 14)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Text(
                onGenres ? 'What do you love?' : 'Pick your artists',
                style: const TextStyle(
                    color: Cream.c50,
                    fontSize: 26,
                    fontFamily: 'Montserrat',
                    fontWeight: FontWeight.w800),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                onGenres
                    ? 'Choose a few — we\'ll fill your home with music you\'ll like.'
                    : 'Tap the ones you listen to. Add as many as you want.',
                style: const TextStyle(color: Cream.c400, fontSize: 14),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: onGenres
                      ? [for (final g in genresFor(market())) _chip('${g.emoji}  ${g.label}', _genres.contains(g.id), () {
                          setState(() => _genres.contains(g.id) ? _genres.remove(g.id) : _genres.add(g.id));
                        })]
                      : [for (final a in _artistChoices) _chip(a, _artists.contains(a), () {
                          setState(() => _artists.contains(a) ? _artists.remove(a) : _artists.add(a));
                        })],
                ),
              ),
            ),
            // Continue / Finish.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: canGo ? _next : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: Gold.c400,
                    foregroundColor: AppInk.c900,
                    disabledBackgroundColor: AppInk.c600,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  ),
                  child: Text(
                    onGenres ? 'Continue' : 'Finish',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? Gold.c400 : AppInk.c600,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: selected ? Gold.c400 : Colors.white.withValues(alpha: 0.06)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppInk.c900 : Cream.c200,
            fontSize: 14,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
