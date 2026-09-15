
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:provider/provider.dart';

import '../main.dart' show audioHandler;
import '../models/track.dart';
import '../nav.dart';
import '../services/art_color.dart';
import '../services/lyrics_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'playlist_share_sheet.dart' show showLyricsShareSheet;
import '../widgets/artwork.dart';
import 'player_screen.dart' show PlayerSeekBar;

/// LYRICS, THE WAY SPOTIFY DOES THEM.
///
/// Three pieces, all painted in the artwork's own colour (ArtColor):
///  - [LyricsCard]   — on the player screen, under the controls: the line being
///                     sung and the next few, live; tap to open, SHARE to pick.
///  - [LyricsScreen] — full screen: big lines that light up as they are sung
///                     and scroll to stay centred, tap a line to jump, the seek
///                     bar and a play/pause button along the bottom. A share
///                     button turns it into SELECT LYRICS: tap up to five lines,
///                     then SHARE.
///  - the share sheet — a card with the cover, the song and the chosen lines,
///                     sent as an image (plus the song's link) or copied as text.
/// Lyrics themselves come from the existing LyricsService (cached per song), so
/// the card and the screen never fetch twice.

/// The lyrics for what is playing, with the recording's length so the synced
/// entry matches the audio (the engine's duration when the track has none).
Future<Lyrics?> lyricsFor(PlayerController c, Track track) => c.lyrics.forSong(
      track.title,
      track.artist,
      durationSec: track.seconds ?? c.handler.player.duration?.inSeconds,
    );

/// A beat of look-ahead so a line lights as it begins, not a beat late.
const _lookAhead = Duration(milliseconds: 250);

/// Put the line being sung on screen — including when it has not been BUILT.
///
/// A list builds only what is visible, so a line deep into a song has no
/// context to scroll to, and asking to scroll to it does nothing at all: coming
/// back to the lyrics halfway through a song left them at the first line, which
/// is the one place the listener is not. So jump first to roughly where that
/// line lives (its share of the song, against the scrollable length), and once
/// THAT frame is built — by which time the real line exists — ease it exactly
/// into place. [animate] false for arriving on a screen, true for following
/// along, where a jump would be a lurch.
void showLyricLine(
  ScrollController scroll,
  GlobalKey key,
  int index,
  int total, {
  bool animate = true,
  double alignment = 0.25,
}) {
  if (!scroll.hasClients || index < 0 || total <= 0) return;
  final pos = scroll.position;
  final render = key.currentContext?.findRenderObject();
  if (render == null || !render.attached) {
    // Not built: land roughly where the line lives, then refine next frame.
    final max = pos.maxScrollExtent;
    if (max <= 0) return;
    scroll.jumpTo(
        (max * (index / total) - pos.viewportDimension * alignment).clamp(0.0, max));
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => showLyricLine(scroll, key, index, total, animate: false, alignment: alignment));
    return;
  }
  // THIS LIST, AND NOTHING ABOVE IT. Scrollable.ensureVisible scrolls every
  // enclosing scrollable, and on the song screen the lyrics sit inside the page
  // — so following the song dragged the whole player up out of sight. Asking
  // the nearest viewport for the offset and moving our own controller keeps the
  // page exactly where the listener left it.
  final target = RenderAbstractViewport.of(render)
      .getOffsetToReveal(render, alignment)
      .offset
      .clamp(pos.minScrollExtent, pos.maxScrollExtent);
  if (animate) {
    scroll.animateTo(target,
        duration: const Duration(milliseconds: 420), curve: Curves.easeOut);
  } else {
    scroll.jumpTo(target);
  }
}

// ── the card on the player screen ────────────────────────────────────────────

class LyricsCard extends StatefulWidget {
  const LyricsCard({super.key, required this.track});
  final Track track;

  @override
  State<LyricsCard> createState() => _LyricsCardState();
}

class _LyricsCardState extends State<LyricsCard> {
  Future<Lyrics?>? _lyrics;
  Future<Color>? _color;
  String _for = '';

  // The lyrics scroll INSIDE the card, not down the page. A page long enough to
  // hold a whole song buries the player and puts the pull-past-the-top that
  // closes this screen a hundred lines away — so the words get their own panel
  // that follows the song, the way every music app shows them, and the screen
  // under it keeps the height and the gestures it had.
  final _scroll = ScrollController();
  final _activeKey = GlobalKey();
  int _followed = -1;

  void _load(PlayerController c) {
    final key = '${widget.track.artist}|${widget.track.title}|${widget.track.thumbnail}';
    if (key == _for) return;
    _for = key;
    _lyrics = lyricsFor(c, widget.track);
    _color = ArtColor.forUrl(widget.track.thumbnail);
    _followed = -1;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    _load(c);
    return FutureBuilder<Lyrics?>(
      future: _lyrics,
      builder: (context, snap) {
        final lyrics = snap.data;
        final waiting = snap.connectionState != ConnectionState.done;
        return FutureBuilder<Color>(
          future: _color,
          builder: (context, cs) {
            final color = cs.data ?? ArtColor.fallback;
            // STILL LOOKING, and NOTHING FOUND, both say so. A song whose lyrics
            // nobody has written is the commonest case there is, and showing
            // nothing at all for it left the player looking like the lyrics had
            // failed to load — or like the feature was missing on this song.
            if (waiting) return _panel(color, child: _note('Looking for the lyrics…'));
            if (lyrics == null || lyrics.isEmpty) {
              return _panel(color,
                  child: _note('No lyrics for this song yet.',
                      detail: 'Lyrics are written by listeners, so covers, remixes and '
                          'very new songs often have none.'));
            }
            // THE WHOLE SONG, not a glimpse of it. The card used to show five
            // lines and hide the rest behind a tap; the words are the reason
            // this card exists, so they are all here, and the screen this sits
            // on scrolls through them. Tap anywhere for the full-screen player,
            // where a line can be tapped to jump to it.
            return GestureDetector(
              onTap: () => openLyrics(context),
              child: _panel(
                color,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('LYRICS',
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.8),
                                fontSize: 10,
                                letterSpacing: 2.4,
                                fontWeight: FontWeight.w700)),
                        const Spacer(),
                        _Pill(
                          icon: Icons.open_in_full_rounded,
                          label: 'FULL SCREEN',
                          onTap: () => openLyrics(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      // Tall enough to read a verse at a time, never so tall it
                      // swallows the screen on a small phone.
                      height:
                          (MediaQuery.sizeOf(context).height * 0.42).clamp(240.0, 420.0),
                      child: lyrics.synced
                          ? StreamBuilder<int>(
                              // Only when the SUNG LINE CHANGES, not on every
                              // tick of the clock: rebuilding every line five
                              // times a second to move one highlight is work
                              // nobody sees.
                              stream: audioHandler.player.positionStream
                                  .map((p) => activeLyricLine(lyrics.lines, p + _lookAhead))
                                  .distinct(),
                              builder: (context, ps) {
                                final active = ps.data ?? -1;
                                if (active >= 0 && active != _followed) {
                                  final arriving = _followed < 0;
                                  _followed = active;
                                  WidgetsBinding.instance.addPostFrameCallback((_) =>
                                      showLyricLine(_scroll, _activeKey, active,
                                          lyrics.lines.length,
                                          animate: !arriving));
                                }
                                return _allLines(lyrics.lines, active);
                              },
                            )
                          : _plainLines(lyrics.plain ?? ''),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _Pill(
                        icon: Icons.ios_share_rounded,
                        label: 'SHARE',
                        onTap: () => openLyrics(context, select: true),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _panel(Color color, {required Widget child}) => Container(
        width: double.infinity,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: child,
      );

  /// The quiet states: looking, and nothing to find.
  Widget _note(String title, {String? detail}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('LYRICS',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 10,
                  letterSpacing: 2.4,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Text(title,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w700)),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(detail,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.62), fontSize: 12.5, height: 1.4)),
          ],
        ],
      );

  /// Every line of a synced song. The one being sung is bright, the rest are
  /// dim — the same reading as the full screen, without taking the screen over.
  Widget _allLines(List<LyricLine> lines, int active) => ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.zero,
        itemCount: lines.length,
        itemBuilder: (context, i) {
          final blank = lines[i].text.trim().isEmpty;
          return Padding(
            key: i == active ? _activeKey : null,
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              blank ? '♪' : lines[i].text,
              style: TextStyle(
                color:
                    Colors.white.withValues(alpha: active < 0 ? 0.8 : (i == active ? 1 : 0.55)),
                fontSize: blank ? 14 : 17,
                height: 1.35,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        },
      );

  /// A song with words but no timings: all of them, evenly lit.
  Widget _plainLines(String plain) {
    final lines = plain.split('\n');
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.zero,
      itemCount: lines.length,
      itemBuilder: (context, i) {
        final blank = lines[i].trim().isEmpty;
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(blank ? '♪' : lines[i],
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: blank ? 14 : 17,
                  height: 1.35,
                  fontWeight: FontWeight.w700)),
        );
      },
    );
  }
}

/// A small outlined chip — "FULL SCREEN" and "SHARE" on the lyrics card.
class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.7)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 5),
            Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

/// Open the full lyrics screen (once — a double tap must not stack two).
void openLyrics(BuildContext context, {bool select = false}) {
  final c = context.read<PlayerController>();
  openOnce('lyrics', () => Navigator.of(context).push(LyricsScreen.route(c, select: select)));
}

// ── the full screen ──────────────────────────────────────────────────────────

class LyricsScreen extends StatefulWidget {
  const LyricsScreen({super.key, this.select = false});
  final bool select;

  static Route<void> route(PlayerController c, {bool select = false}) => MaterialPageRoute(
        settings: const RouteSettings(name: 'lyrics'),
        fullscreenDialog: true,
        builder: (_) => ChangeNotifierProvider.value(value: c, child: LyricsScreen(select: select)),
      );

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  static const maxPick = 5;

  Lyrics? _lyrics;
  bool _loading = true;
  Color _color = ArtColor.fallback;
  String _for = '';
  late bool _selecting = widget.select;
  final Set<int> _picked = {};
  bool _hintSeen = false;
  int _activeLine = -1;
  final _activeKey = GlobalKey();
  final _scroll = ScrollController();

  Future<void> _load(PlayerController c) async {
    final t = c.current;
    if (t == null) return;
    final key = '${t.artist}|${t.title}|${t.thumbnail}';
    if (key == _for) return;
    _for = key;
    setState(() {
      _loading = true;
      _picked.clear();
      // A new song starts a new follow: the next highlight lands rather than
      // eases from wherever the last song had got to.
      _activeLine = -1;
    });
    final color = ArtColor.forUrl(t.thumbnail);
    final lyrics = await lyricsFor(c, t);
    final tone = await color;
    if (!mounted || key != _for) return;
    setState(() {
      _lyrics = lyrics;
      _color = tone;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The lines a listener can pick or read: the sung ones (no ♪ markers) for a
  /// synced song, the text's lines for a plain one.
  List<String> get _texts {
    final l = _lyrics;
    if (l == null) return const [];
    if (l.synced) return l.lines.map((e) => e.text).toList();
    return (l.plain ?? '').split('\n');
  }

  void _togglePick(int i) {
    setState(() {
      _hintSeen = true;
      if (_picked.contains(i)) {
        _picked.remove(i);
      } else if (_picked.length < maxPick) {
        _picked.add(i);
      } else {
        rootMessenger.showSnackBar(const SnackBar(
            content: Text('Five lines is the most a card can hold — tap one to unpick it.'),
            duration: Duration(seconds: 2)));
      }
    });
  }

  void _share(PlayerController c) {
    final t = c.current;
    if (t == null || _picked.isEmpty) return;
    final texts = _texts;
    final lines = (_picked.toList()..sort()).map((i) => texts[i].trim()).where((s) => s.isNotEmpty).toList();
    showLyricsShareSheet(context, t, lines);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    _load(c);
    final track = c.current;
    final textColor = Colors.white;
    final dim = Colors.white.withValues(alpha: 0.55);

    return Scaffold(
      backgroundColor: _color,
      body: SafeArea(
        child: Column(
          children: [
            _header(context, track, textColor, dim),
            if (_selecting && !_hintSeen)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration:
                      BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                  child: const Text(
                      'Tap to select up to 5 lines to share. Tap again to change your selection.',
                      style: TextStyle(color: Color(0xFF1B1B1B), fontSize: 12.5, height: 1.35)),
                ),
              ),
            Expanded(child: _body(c, textColor, dim)),
            _footer(c, textColor),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Track? track, Color text, Color dim) {
    if (_selecting) {
      return Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back_rounded, color: text),
          onPressed: () {
            if (widget.select) {
              Navigator.of(context).maybePop();
            } else {
              setState(() {
                _selecting = false;
                _picked.clear();
              });
            }
          },
        ),
        Expanded(
          child: Column(children: [
            Text('Select Lyrics',
                style: TextStyle(color: text, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('${_picked.length} / $maxPick lines selected',
                style: TextStyle(color: dim, fontSize: 11.5)),
          ]),
        ),
        const SizedBox(width: 48),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(children: [
        if (track != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Artwork(track: track, size: 44),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(track?.title ?? 'Lyrics',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: text, fontSize: 14.5, fontWeight: FontWeight.w700)),
            if ((track?.artist ?? '').isNotEmpty)
              Text(track!.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: dim, fontSize: 12)),
          ]),
        ),
        IconButton(
          tooltip: 'Close',
          icon: Icon(Icons.close_rounded, color: text),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ]),
    );
  }

  Widget _body(PlayerController c, Color text, Color dim) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: text.withValues(alpha: 0.8)));
    }
    final lyrics = _lyrics;
    if (lyrics == null || lyrics.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text(
              'No lyrics found for this song.\nLyrics are community-contributed, so covers and remixes often have none.',
              textAlign: TextAlign.center,
              style: TextStyle(color: dim, fontSize: 14, height: 1.5)),
        ),
      );
    }
    final texts = _texts;
    final synced = lyrics.synced;

    Widget lines(int active) => ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 40),
          itemCount: texts.length,
          itemBuilder: (context, i) {
            final t = texts[i];
            final blank = t.trim().isEmpty;
            final picked = _picked.contains(i);
            final lit = _selecting ? picked : (synced ? i == active : true);
            return GestureDetector(
              key: !_selecting && synced && i == active ? _activeKey : null,
              behavior: HitTestBehavior.opaque,
              onTap: blank
                  ? null
                  : _selecting
                      ? () => _togglePick(i)
                      : synced
                          ? () => c.seek(lyrics.lines[i].time)
                          : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  blank ? '♪' : t,
                  style: TextStyle(
                    color: lit ? text : dim,
                    fontSize: blank ? 18 : 24,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            );
          },
        );

    if (!synced || _selecting) return lines(-1);

    // Synced: follow the song, keeping the sung line centred.
    return StreamBuilder<Duration>(
      stream: audioHandler.player.positionStream,
      builder: (context, snap) {
        final active = activeLyricLine(lyrics.lines, (snap.data ?? Duration.zero) + _lookAhead);
        if (active != _activeLine && active >= 0) {
          // Opening mid-song lands ON the line being sung rather than at the
          // top; after that it eases from line to line.
          final arriving = _activeLine < 0;
          _activeLine = active;
          WidgetsBinding.instance.addPostFrameCallback((_) => showLyricLine(
              _scroll, _activeKey, active, texts.length,
              animate: !arriving, alignment: 0.32));
        }
        return lines(active);
      },
    );
  }

  Widget _footer(PlayerController c, Color text) {
    if (_selecting) {
      final can = _picked.isNotEmpty;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: can ? () => _share(c) : null,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.35),
              foregroundColor: const Color(0xFF1B1B1B),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const StadiumBorder(),
            ),
            child: const Text('SHARE',
                style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.6, fontSize: 13)),
          ),
        ),
      );
    }
    final hasLyrics = !(_lyrics?.isEmpty ?? true);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      child: Column(children: [
        PlayerSeekBar(tint: text),
        const SizedBox(height: 4),
        Row(children: [
          SizedBox(
            width: 48,
            child: hasLyrics
                ? IconButton(
                    tooltip: 'Share lyrics',
                    icon: Icon(Icons.ios_share_rounded, color: text),
                    onPressed: () => setState(() => _selecting = true),
                  )
                : null,
          ),
          // PREVIOUS AND NEXT, so the song can be changed from here. Reading
          // the words is exactly where somebody decides this is not the one,
          // and until now that meant closing the lyrics to reach the player.
          IconButton(
            tooltip: 'Previous',
            icon: Icon(Icons.skip_previous_rounded, color: text, size: 30),
            onPressed: c.prev,
          ),
          Expanded(
            child: Center(
              child: GestureDetector(
                onTap: c.toggle,
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: StreamBuilder<bool>(
                    stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
                    builder: (context, snap) => Icon(
                      (snap.data ?? false) ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: const Color(0xFF1B1B1B),
                      size: 34,
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next',
            icon: Icon(Icons.skip_next_rounded, color: text, size: 30),
            onPressed: c.next,
          ),
          // LIKE, where the song is. Reading the words is exactly when someone
          // decides they love a song, and until now the only heart was back on
          // the player screen behind a close.
          SizedBox(
            width: 48,
            child: IconButton(
              tooltip: c.isCurrentLiked ? 'Remove from liked' : 'Add to liked',
              icon: Icon(
                c.isCurrentLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: c.isCurrentLiked ? Gold.c400 : text,
              ),
              onPressed: c.toggleLikeCurrent,
            ),
          ),
        ]),
      ]),
    );
  }
}
