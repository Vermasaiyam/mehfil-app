import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/lyrics_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// Lyrics that follow the song — each line lights up as it is sung, and tapping
/// a line jumps there. Matches the website's Lyrics panel.
class LyricsSheet extends StatefulWidget {
  const LyricsSheet({super.key});

  @override
  State<LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<LyricsSheet> {
  Lyrics? _lyrics;
  bool _loading = true;
  String? _forKey;
  final _scroll = ScrollController();
  int _activeLine = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fetch();
  }

  Future<void> _fetch() async {
    final c = context.read<PlayerController>();
    final track = c.current;
    if (track == null) return;
    final key = '${track.artist}|${track.title}';
    if (key == _forKey) return;
    _forKey = key;
    setState(() => _loading = true);
    final l = await c.lyrics.forSong(track.title, track.artist);
    if (mounted) {
      setState(() {
        _lyrics = l;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-fetch if the track changed while open.
    _fetch();

    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 16),
          Flexible(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(40),
              child: CircularProgressIndicator(color: Gold.c400)));
    }
    final lyrics = _lyrics;
    if (lyrics == null || lyrics.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text('No lyrics found for this one.',
              style: TextStyle(color: Cream.c400)),
        ),
      );
    }
    if (!lyrics.synced) {
      return SingleChildScrollView(
        child: Text(lyrics.plain ?? '',
            style: TextStyle(color: Cream.c200, height: 1.7, fontSize: 15)),
      );
    }

    // Synced: highlight and follow.
    return StreamBuilder<Duration>(
      stream: audioHandler.player.positionStream,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        var active = -1;
        for (var i = 0; i < lyrics.lines.length; i++) {
          if (lyrics.lines[i].time <= pos) {
            active = i;
          } else {
            break;
          }
        }
        if (active != _activeLine && active >= 0) {
          _activeLine = active;
          WidgetsBinding.instance.addPostFrameCallback((_) => _center(active, lyrics.lines.length));
        }
        return ListView.builder(
          controller: _scroll,
          itemCount: lyrics.lines.length,
          itemBuilder: (context, i) {
            final line = lyrics.lines[i];
            final on = i == active;
            return GestureDetector(
              onTap: () => context.read<PlayerController>().seek(line.time),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  line.text.isEmpty ? '♪' : line.text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: on ? Cream.c50 : Cream.c600,
                    fontSize: on ? 18 : 15,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    height: 1.4,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _center(int index, int total) {
    if (!_scroll.hasClients) return;
    final target = (_scroll.position.maxScrollExtent) * (index / total);
    _scroll.animateTo(target,
        duration: const Duration(milliseconds: 400), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}
