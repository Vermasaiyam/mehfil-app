import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../nav.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/artist_row.dart' show ArtistAvatar;
import 'artist_screen.dart';
import 'player_screen.dart';

/// Shows YouTube matches for a plain search term so the listener picks which
/// song to play — instead of the app guessing the first result. Dismiss the
/// sheet to stop the search.
Future<void> showSearchResults(BuildContext context, String query) {
  final c = context.read<PlayerController>();
  return openOnce('search', () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => ChangeNotifierProvider.value(
          value: c,
          child: SafeArea(top: false, child: _SearchResultsSheet(query: query)),
        ),
      ));
}

class _SearchResultsSheet extends StatefulWidget {
  const _SearchResultsSheet({required this.query});
  final String query;

  @override
  State<_SearchResultsSheet> createState() => _SearchResultsSheetState();
}

class _SearchResultsSheetState extends State<_SearchResultsSheet> {
  List<Track>? _results;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final c = context.read<PlayerController>();
    // Kick off BOTH at once. JioSaavn is a single fast JSON call and usually
    // returns first, so results show quickly (the YouTube scrape was the slow
    // part people reported). Fall back to YouTube only when JioSaavn has nothing
    // — starting them together means that fallback adds no extra wait.
    final saavnF = c.searchJioSaavn(widget.query);
    final ytF = c.searchYouTube(widget.query);
    final saavn = await saavnF;
    if (!mounted) return;
    if (saavn.isNotEmpty) {
      setState(() => _results = saavn);
      return;
    }
    final yt = await ytF;
    if (mounted) setState(() => _results = yt);
  }

  void _play(Track t) {
    final c = context.read<PlayerController>();
    final nav = Navigator.of(context);
    // Close the list at once and open the player; playback starts underneath.
    nav.pop();
    pushOnceNav(nav, PlayerScreen.route());
    c.playSearchResult(t);
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      decoration: const BoxDecoration(
        color: AppInk.c800,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2))),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text('Results for “${widget.query}”',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c50, fontSize: 16, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
              ),
              // Dismissing the sheet stops the search — this is the explicit stop.
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Stop', style: TextStyle(color: Cream.c400, fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Spotify-style: the artists present in the results as circular chips,
          // above the songs. Tapping one opens that artist's songs.
          if (results != null && results.isNotEmpty) _ArtistChips(results: results),
          if (results == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400)),
              ),
            )
          else if (results.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text('Nothing found. Try different words.',
                    style: TextStyle(color: Cream.c600, fontSize: 13)),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: results.length,
                itemBuilder: (_, i) => _ResultRow(track: results[i], onTap: () => _play(results[i])),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 48,
                height: 48,
                child: CachedNetworkImage(
                    imageUrl: track.thumbnail,
                    fit: BoxFit.cover,
                    memCacheWidth: 144, // 48px slot; disk-cached, no re-download
                    fadeInDuration: Duration.zero,
                    placeholder: (_, __) => Container(color: AppInk.c600),
                    errorWidget: (_, __, ___) => Container(
                        color: AppInk.c600,
                        child: const Icon(Icons.music_note_rounded,
                            color: Cream.c600, size: 18))),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c50, fontSize: 13.5, height: 1.2)),
                  if ((track.artist ?? '').isNotEmpty)
                    Text(track.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c600, fontSize: 11.5)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.play_arrow_rounded, color: Cream.c400, size: 22),
          ],
        ),
      ),
    );
  }
}

/// The artists found in the song results, as circular chips — Spotify shows
/// these above the songs when you search. Derived from the results (distinct
/// artists, first-seen order), each with one of that artist's covers. Tapping
/// closes the sheet and opens the artist's songs.
class _ArtistChips extends StatelessWidget {
  const _ArtistChips({required this.results});
  final List<Track> results;

  List<({String name, String? art})> _artists() {
    final seen = <String>{};
    final out = <({String name, String? art})>[];
    for (final t in results) {
      final a = t.artist?.trim();
      if (a == null || a.isEmpty) continue;
      if (seen.add(a.toLowerCase())) out.add((name: a, art: t.thumbnail));
      if (out.length >= 6) break;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final artists = _artists();
    if (artists.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 8),
          child: Text('Artists',
              style: TextStyle(
                  color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          height: 102,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: artists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, i) {
              final a = artists[i];
              return InkWell(
                borderRadius: BorderRadius.circular(40),
                onTap: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  pushOnceNav(nav, ArtistScreen.route(a.name));
                },
                child: SizedBox(
                  width: 74,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ArtistAvatar(name: a.name, art: a.art, size: 66),
                      const SizedBox(height: 6),
                      Text(a.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Cream.c400, fontSize: 11)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
