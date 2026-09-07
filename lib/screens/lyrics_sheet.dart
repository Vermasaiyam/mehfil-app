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
  // Key on the currently-sung line so it can be scrolled to its exact centre
  // (a fraction-of-scroll-extent estimate never lands on the right line).
  final _activeKey = GlobalKey();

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
    // Pass the recording's length so LRCLIB returns the same-length entry — the
    // timings only line up with the audio when the matched recording does. Fall
    // back to the engine's actual duration when the track carries no length
    // (a JioSaavn/search hit), so the same-length match still happens.
    final durationSec = track.seconds ?? c.handler.player.duration?.inSeconds;
    final l = await c.lyrics
        .forSong(track.title, track.artist, durationSec: durationSec);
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
      // A FIXED height (not a maxHeight that wraps content), so the sheet stays
      // one size as the highlighted line moves — the scroll region absorbs the
      // change instead of the whole sheet growing/shrinking to fit the active line.
      height: MediaQuery.of(context).size.height * 0.8,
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
          Expanded(child: _body()),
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

    // Synced: highlight and follow. Every line is built (a song is short enough)
    // so the active line's key always resolves and can be centred exactly.
    return StreamBuilder<Duration>(
      stream: audioHandler.player.positionStream,
      builder: (context, snap) {
        // A small look-ahead so a line lights up as it is about to be sung, not
        // a beat late — matches the website's +0.25s.
        final pos = (snap.data ?? Duration.zero) + const Duration(milliseconds: 250);
        var active = -1;
        for (var i = 0; i < lyrics.lines.length; i++) {
          if (lyrics.lines[i].time <= pos) {
            // Skip the blank/♪ marker lines LRC files put over an instrumental
            // intro (and between verses): highlight only the last actually-sung
            // line, so lyrics don't crawl line-by-line through a long intro.
            if (lyrics.lines[i].text.trim().isNotEmpty) active = i;
          } else {
            break;
          }
        }
        if (active != _activeLine && active >= 0) {
          _activeLine = active;
          WidgetsBinding.instance.addPostFrameCallback((_) => _center());
        }
        return SingleChildScrollView(
          controller: _scroll,
          child: Column(
            children: [
              for (var i = 0; i < lyrics.lines.length; i++)
                _line(context, lyrics.lines[i], on: i == active),
            ],
          ),
        );
      },
    );
  }

  Widget _line(BuildContext context, LyricLine line, {required bool on}) =>
      GestureDetector(
        key: on ? _activeKey : null,
        onTap: () => context.read<PlayerController>().seek(line.time),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            line.text.isEmpty ? '♪' : line.text,
            textAlign: TextAlign.center,
            // Constant font SIZE (weight + colour change only, like the website)
            // so the active line doesn't change the list's height as it moves.
            style: TextStyle(
              color: on ? Cream.c50 : Cream.c600,
              fontSize: 15,
              fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              height: 1.4,
            ),
          ),
        ),
      );

  // Centre the active line exactly (alignment 0.5), without fighting a manual
  // scroll mid-animation. Its key resolves because every line is built above.
  void _center() {
    final ctx = _activeKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx,
        alignment: 0.5,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}
