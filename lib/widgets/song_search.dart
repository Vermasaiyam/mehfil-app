import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../services/song_index.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'song_menu.dart';

/// Search every song from every playlist this device has opened — the website's
/// "search your songs", on-device. Tapping a hit plays it (jumping into its
/// list if it isn't the one already loaded).
class SongSearch extends StatefulWidget {
  const SongSearch({super.key});
  @override
  State<SongSearch> createState() => _SongSearchState();
}

class _SongSearchState extends State<SongSearch> {
  final _input = TextEditingController();
  List<IndexedSong> _results = const [];
  String _query = '';

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run(String q) async {
    final results = await context.read<PlayerController>().searchSongs(q);
    if (!mounted) return;
    setState(() {
      _query = q.trim();
      _results = results;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _input,
          onChanged: _run,
          style: const TextStyle(color: Cream.c50, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Search your songs',
            hintStyle: const TextStyle(color: Cream.c600, fontSize: 13),
            prefixIcon: const Icon(Icons.search_rounded, color: Cream.c600, size: 20),
            filled: true,
            fillColor: AppInk.c700,
            isDense: true,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
        if (_query.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (_results.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'Nothing matched. Only playlists you have opened can be searched.',
                style: TextStyle(color: Cream.c600, fontSize: 12, height: 1.4),
              ),
            )
          else
            for (final s in _results)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  context.read<PlayerController>().openIndexed(s);
                  Navigator.of(context).maybePop();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.play_arrow_rounded,
                            color: Cream.c200, size: 18),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Cream.c50, fontSize: 13)),
                            Text(
                              [s.artist, s.listTitle].where((e) => e != null && e.isNotEmpty).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c600, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      // The full song menu on a search hit too.
                      SongMenu(
                          track: Track(
                              videoId: s.videoId, title: s.title, artist: s.artist)),
                    ],
                  ),
                ),
              ),
        ],
      ],
    );
  }
}
