import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/songs_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/song_tile.dart';

/// The Liked-songs tab: every song the listener hearted, newest first.
class LikedSongsBody extends StatelessWidget {
  const LikedSongsBody({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return FutureBuilder<List<SongEntry>>(
      future: c.songs.liked(),
      builder: (context, snap) {
        final liked = snap.data ?? const <SongEntry>[];
        if (liked.isEmpty) {
          return const _Empty(
            icon: Icons.favorite_border_rounded,
            title: 'No liked songs yet',
            line: 'Tap the heart on a song and it lands here.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          itemCount: liked.length,
          itemBuilder: (_, i) => SongTile(song: liked[i]),
        );
      },
    );
  }
}

/// The History tab: songs actually played, grouped under Today / Yesterday /
/// the date.
class HistoryBody extends StatelessWidget {
  const HistoryBody({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return FutureBuilder<List<SongEntry>>(
      future: c.songs.history(),
      builder: (context, snap) {
        final history = snap.data ?? const <SongEntry>[];
        if (history.isEmpty) {
          return const _Empty(
            icon: Icons.history_rounded,
            title: 'Nothing played yet',
            line: 'Songs you listen to gather here, by day.',
          );
        }
        // Flatten into date-header rows + song rows.
        final rows = <Widget>[];
        String? lastLabel;
        for (final s in history) {
          final label = _dayLabel(s.playedAt ?? 0);
          if (label != lastLabel) {
            rows.add(Padding(
              padding: EdgeInsets.only(left: 8, top: lastLabel == null ? 4 : 18, bottom: 6),
              child: Text(label,
                  style: TextStyle(
                      color: Gold.c400.withValues(alpha: 0.8),
                      fontSize: 11,
                      letterSpacing: 1.5)),
            ));
            lastLabel = label;
          }
          rows.add(SongTile(song: s));
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          children: rows,
        );
      },
    );
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  static String _dayLabel(int ms) {
    if (ms == 0) return 'Earlier';
    final now = DateTime.now();
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final days = today.difference(that).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return '$days days ago';
    return '${d.day} ${_months[d.month - 1]}';
  }
}

/// A compact "recently played" list for the Search tab — the newest handful of
/// history songs, Spotify-style. Renders nothing until something's been played.
class RecentlyPlayedList extends StatelessWidget {
  const RecentlyPlayedList({super.key, this.limit = 15});
  final int limit;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return FutureBuilder<List<SongEntry>>(
      future: c.songs.history(),
      builder: (context, snap) {
        final history = snap.data ?? const <SongEntry>[];
        if (history.isEmpty) return const SizedBox.shrink();
        final shown = history.take(limit).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Recently played',
                style: TextStyle(color: Cream.c400, fontSize: 12, letterSpacing: 0.5)),
            const SizedBox(height: 6),
            for (final s in shown) SongTile(song: s),
          ],
        );
      },
    );
  }
}

/// A horizontal carousel of songs (art + title) — the home-screen "vibe" rows.
/// [liked] switches the source between liked songs and recent history.
class SongCarousel extends StatelessWidget {
  const SongCarousel({super.key, required this.title, required this.liked, this.limit = 12});
  final String title;
  final bool liked;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return FutureBuilder<List<SongEntry>>(
      future: liked ? c.songs.liked() : c.songs.history(),
      builder: (context, snap) {
        final songs = (snap.data ?? const <SongEntry>[]).take(limit).toList();
        if (songs.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(liked ? Icons.favorite_rounded : Icons.history_rounded,
                      color: Gold.c400.withValues(alpha: 0.8), size: 14),
                  const SizedBox(width: 6),
                  Text(title, style: TextStyle(color: Cream.c600, fontSize: 12)),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 160,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: songs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => _Card(song: songs[i]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.song});
  final SongEntry song;

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    final url = song.artUrl ?? 'https://i.ytimg.com/vi/${song.videoId}/mqdefault.jpg';
    return GestureDetector(
      onTap: () => c.playSong(song),
      child: SizedBox(
        width: 116,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 116,
                height: 116,
                child: Image.network(url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                        color: AppInk.c600,
                        child: const Icon(Icons.music_note_rounded,
                            color: Cream.c600, size: 22))),
              ),
            ),
            const SizedBox(height: 8),
            Text(song.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c200, fontSize: 12, height: 1.25)),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.line});
  final IconData icon;
  final String title;
  final String line;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Gold.c400.withValues(alpha: 0.5), size: 32),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(color: Cream.c200, fontSize: 15)),
            const SizedBox(height: 6),
            Text(line,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Cream.c600, fontSize: 12.5, height: 1.5)),
          ],
        ),
      ),
    );
  }
}
