import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:mehfil_app/models/ad_config.dart';
import 'package:mehfil_app/services/ads_service.dart';
import 'package:mehfil_app/widgets/ads.dart';

/// THE PROMISE THIS FILE KEEPS: with ads off — which is how the app ships —
/// every one of these widgets takes up no room at all. Not an empty box, not
/// padding: nothing, so no screen moves by a pixel.
///
/// And when an admin turns one on, it appears only where it was ticked, at
/// every width a phone or tablet can be.

/// A service with a config set by hand, and no Firebase anywhere near it.
class _Ads extends AdsService {
  _Ads(this._cfg);
  final AdsConfig _cfg;
  @override
  AdsConfig get config => _cfg;
}

/// Every width the owner's rule covers: small phone, normal phone, tablet, desktop.
const _widths = [320.0, 390.0, 768.0, 1440.0];

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required AdsConfig cfg,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AdsService>.value(
      value: _Ads(cfg),
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pump();
}

AdsConfig _on(Map<String, Object?> doc) =>
    AdsConfig.parse({'enabled': true, ...doc});

void main() {
  group('off is invisible', () {
    testWidgets('every format takes zero space with the master switch off',
        (tester) async {
      // Each format turned ON in its own section, but the master OFF — the
      // state an admin can leave behind, and still nothing may show.
      final cfg = AdsConfig.parse({
        'enabled': false,
        'banner': {'enabled': true, 'appScreens': ['home']},
        'corner': {'enabled': true},
        'listCard': {'enabled': true, 'appScreens': ['home'], 'everyRows': 2},
        'playerStrip': {'enabled': true},
        'searchEmpty': {'enabled': true},
      });
      for (final width in _widths) {
        await _pump(
          tester,
          Column(
            children: const [
              AdBannerSlot(screen: 'home'),
              AdListCard(screen: 'home', row: 1),
              AdPlayerStrip(),
              AdSearchEmpty(),
            ],
          ),
          cfg: cfg,
          width: width,
        );
        for (final type in const [
          AdBannerSlot, AdListCard, AdPlayerStrip, AdSearchEmpty
        ]) {
          expect(tester.getSize(find.byType(type)), Size.zero,
              reason: '$type at ${width}px with ads off');
        }
      }
    });

    testWidgets('a wrapped screen is the screen itself when off', (tester) async {
      const child = SizedBox(key: Key('page'), height: 400);
      await _pump(tester, const AdBannerWrap(screen: 'home', child: child),
          cfg: AdsConfig.off);
      // No Column inserted around it: the tree is exactly what it was.
      expect(find.byType(Column), findsNothing);
      expect(tester.getSize(find.byKey(const Key('page'))).height, 400);
    });
  });

  group('on, and only where it was ticked', () {
    testWidgets('the banner shows on a ticked screen and nowhere else',
        (tester) async {
      final cfg = _on({
        'banner': {'enabled': true, 'appScreens': ['home']}
      });
      for (final width in _widths) {
        await _pump(tester, const AdBannerSlot(screen: 'home'),
            cfg: cfg, width: width);
        expect(find.text('Sponsored'), findsOneWidget,
            reason: 'home at ${width}px');
        // 320×50 on a phone, 728×90 from a tablet up — never wider than the screen.
        final size = tester.getSize(find.byType(AdCreative));
        expect(size.width, lessThanOrEqualTo(width));
        expect(size.height, width >= 768 ? 90 : 50);

        await _pump(tester, const AdBannerSlot(screen: 'library'),
            cfg: cfg, width: width);
        expect(find.text('Sponsored'), findsNothing,
            reason: 'library at ${width}px was not ticked');
      }
    });

    testWidgets('only the built-in creatives the admin kept are drawn',
        (tester) async {
      // All three by default...
      await _pump(
        tester,
        const AdBannerSlot(screen: 'home'),
        cfg: _on({
          'banner': {'enabled': true, 'appScreens': ['home']}
        }),
      );
      expect(find.text('Want your own app?'), findsOneWidget);

      // ...and with only "Coming soon" kept, that is what shows, on every
      // format, with no trace of the others.
      final only = AdsConfig.parse({
        'enabled': true,
        'house': ['coming-soon'],
        'banner': {'enabled': true, 'appScreens': ['home']},
        'searchEmpty': {'enabled': true},
      });
      await _pump(
        tester,
        const Column(children: [AdBannerSlot(screen: 'home'), AdSearchEmpty()]),
        cfg: only,
      );
      expect(find.text('Coming soon'), findsNWidgets(2));
      expect(find.text('Want your own app?'), findsNothing);

      // Keep none and a format with no pictures of its own takes no room.
      await _pump(
        tester,
        const AdBannerSlot(screen: 'home'),
        cfg: AdsConfig.parse({
          'enabled': true,
          'house': <String>[],
          'banner': {'enabled': true, 'appScreens': ['home']},
        }),
      );
      expect(tester.getSize(find.byType(AdBannerSlot)), Size.zero);
    });

    testWidgets('a format set to website-only takes no room in the app',
        (tester) async {
      await _pump(
        tester,
        const AdBannerSlot(screen: 'home'),
        cfg: _on({
          'banner': {'enabled': true, 'app': false, 'appScreens': ['home']}
        }),
      );
      expect(tester.getSize(find.byType(AdBannerSlot)), Size.zero);
    });

    testWidgets('a creative can be drawn with no button at all',
        (tester) async {
      await _pump(
        tester,
        const AdSearchEmpty(),
        cfg: _on({
          'searchEmpty': {
            'enabled': true,
            'items': [
              {
                'kind': 'builtin',
                'title': 'Coming soon',
                'cta': 'Tell me more',
                'showCta': false,
              }
            ],
          }
        }),
      );
      expect(find.text('Coming soon'), findsOneWidget);
      expect(find.text('Tell me more'), findsNothing);
    });

    testWidgets('the opening popup offers its button once, not twice',
        (tester) async {
      final ads = _Ads(_on({'popup': {'enabled': true}}));
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<AdsService>.value(
          value: ads,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => maybeShowAdPopup(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle(const Duration(seconds: 4));
      // The poster carries the words; the dialog carries the one button.
      expect(find.text('Want your own app?'), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
    });

    testWidgets('the sponsored row appears every N rows only', (tester) async {
      final cfg = _on({
        'listCard': {'enabled': true, 'appScreens': ['home'], 'everyRows': 3}
      });
      for (final row in [0, 1, 3, 4]) {
        await _pump(tester, AdListCard(screen: 'home', row: row), cfg: cfg);
        expect(find.text('Sponsored'), findsNothing, reason: 'row $row');
      }
      for (final row in [2, 5]) {
        await _pump(tester, AdListCard(screen: 'home', row: row), cfg: cfg);
        expect(find.text('Sponsored'), findsOneWidget, reason: 'row $row');
      }
    });

    testWidgets('a video that has not loaded shows the card, not a hole',
        (tester) async {
      // No network in a widget test, so the controller never initialises —
      // exactly the case this guards: the slot must still be an ad.
      await _pump(
        tester,
        const AdBannerSlot(screen: 'home'),
        cfg: _on({
          'banner': {
            'enabled': true,
            'appScreens': ['home'],
            'items': [
              {
                'kind': 'video',
                'url': 'https://cdn.example.com/clip.mp4',
                'title': 'Diwali offer',
              }
            ],
          }
        }),
      );
      expect(find.text('Diwali offer'), findsOneWidget);
      expect(find.text('Sponsored'), findsOneWidget);
    });

    testWidgets('the corner reel closes for the session and stays closed',
        (tester) async {
      final ads = _Ads(_on({'corner': {'enabled': true}}));
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<AdsService>.value(
          value: ads,
          child: const MaterialApp(
            home: Scaffold(
              body: Stack(children: [AdCornerReel(bottomInset: 140)]),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(AdCreative), findsOneWidget);
      // The reel sits ABOVE whatever is docked at the bottom — the mini player
      // and the tab bar — so it can never cover a transport control.
      final reel = tester.getRect(find.byType(AdCreative));
      expect(reel.bottom, lessThanOrEqualTo(900 - 140));

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(find.byType(AdCreative), findsNothing);
    });

    testWidgets(
        'opening the corner reel fullscreen suspends Spotlight; closing it resumes',
        (tester) async {
      final ads = _Ads(_on({'corner': {'enabled': true}}));
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<AdsService>.value(
          value: ads,
          child: const MaterialApp(
            home: Scaffold(
              body: Stack(children: [AdCornerReel(bottomInset: 140)]),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(ads.backgroundVideoSuspended, isFalse);

      // Tapping the corner card opens its fullscreen modal (format: 'corner'),
      // which has its own sound — Spotlight's active reel must pause for as
      // long as it's up, or both play audio in parallel.
      await tester.tap(find.byType(AdCreative).first);
      await tester.pump();
      await tester.pump();
      expect(ads.backgroundVideoSuspended, isTrue);

      // Two ✕ now exist — the corner card's own, and the fullscreen modal's
      // on top of it; the modal's is the one that was added last.
      await tester.tap(find.byTooltip('Close').last);
      await tester.pump();
      expect(ads.backgroundVideoSuspended, isFalse);
    });

    testWidgets('the reel can be dragged, but never out of sight',
        (tester) async {
      final ads = _Ads(_on({'corner': {'enabled': true}}));
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<AdsService>.value(
          value: ads,
          child: const MaterialApp(
            home: Scaffold(
              body: Stack(children: [AdCornerReel(bottomInset: 140)]),
            ),
          ),
        ),
      );
      await tester.pump();
      final before = tester.getRect(find.byType(AdCreative));

      // Drag it up and to the left: it follows.
      await tester.drag(find.byType(AdCreative), const Offset(-120, -200));
      await tester.pump();
      final moved = tester.getRect(find.byType(AdCreative));
      expect(moved.left, lessThan(before.left));
      expect(moved.top, lessThan(before.top));

      // Now shove it far past every edge in turn: it stops at the gap, so it
      // can never be half off the screen or down on the mini player.
      for (final shove in const [
        Offset(-900, -900), Offset(900, -900),
        Offset(900, 900), Offset(-900, 900),
      ]) {
        await tester.drag(find.byType(AdCreative), shove);
        await tester.pump();
        final r = tester.getRect(find.byType(AdCreative));
        expect(r.left, greaterThanOrEqualTo(12 - 0.01), reason: '$shove');
        expect(r.right, lessThanOrEqualTo(390 - 12 + 0.01), reason: '$shove');
        expect(r.top, greaterThanOrEqualTo(12 - 0.01), reason: '$shove');
        expect(r.bottom, lessThanOrEqualTo(900 - 140 - 12 + 0.01),
            reason: '$shove');
      }
    });
  });
}
