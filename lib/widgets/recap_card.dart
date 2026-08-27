import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../screens/recap_screen.dart';
import '../services/stats_service.dart';
import '../theme.dart';

/// The Spotify-Wrapped-style entry point: a card that opens Mehfil Recap — your
/// top songs and artists, played back as a swipeable story. Surfaced on Home and
/// the "You" sheet so it isn't buried under Insights. Hidden until there is
/// enough listening for a real recap (the same 5-song floor Recap itself uses).
class RecapCard extends StatelessWidget {
  const RecapCard({super.key});

  @override
  Widget build(BuildContext context) {
    final songs = context.watch<StatsService>().stats.songs;
    if (songs < 5) return const SizedBox.shrink();

    // A little breathing room above and below — but only when the card actually
    // shows, so a hidden recap leaves no empty gap on Home.
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 16),
      child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        if (tappedTwice('recap')) return;
        Navigator.of(context).push(MaterialPageRoute(
          settings: const RouteSettings(name: 'recap'),
          builder: (_) => const RecapScreen(),
        ));
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF4A2E6E), Color(0xFF1C1826)],
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Gold.c400.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.auto_awesome_rounded, color: Gold.c400, size: 22),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Your Recap',
                      style: TextStyle(
                          color: Cream.c50, fontSize: 16, fontWeight: FontWeight.w700)),
                  SizedBox(height: 3),
                  Text('Your top songs & artists, wrapped up',
                      style: TextStyle(color: Cream.c200, fontSize: 12.5)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Cream.c200, size: 24),
          ],
        ),
      ),
      ),
    );
  }
}
