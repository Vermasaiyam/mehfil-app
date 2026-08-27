import 'package:flutter/material.dart';

import '../theme.dart';

/// The pitch — what Mehfil gives you that the paid apps don't. Shown to guests
/// on the "You" sheet, right under Log in. Every line is a real feature the app
/// already has; this is positioning, not a promise.
class WhyMehfil extends StatelessWidget {
  const WhyMehfil({super.key});

  static const _points = <(IconData, String)>[
    (Icons.block_rounded, 'No ads. Not one.'),
    (Icons.movie_outlined, 'Audio and video in one place'),
    (Icons.download_rounded, 'Download a whole playlist in one go'),
    (Icons.library_music_outlined,
        'YouTube, Spotify, Apple, JioSaavn, Gaana & Deezer — one library'),
    (Icons.groups_rounded, 'Jam with your friends, live'),
    (Icons.travel_explore_rounded, "Search the world's music"),
    (Icons.offline_pin_rounded, 'Offline backup — free'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Gold.c400.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: Gold.c400, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Every app’s premium — free, in one place',
                    style: const TextStyle(
                        color: Cream.c50, fontSize: 14.5, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final (icon, text) in _points)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: Gold.c400, size: 17),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(text,
                        style: const TextStyle(
                            color: Cream.c200, fontSize: 12.5, height: 1.35)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
