import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../main.dart' show audioHandler;
import '../models/track.dart';
import '../nav.dart';
import '../services/art_color.dart';
import '../services/lyrics_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/artwork.dart';
import '../widgets/sheet_frame.dart';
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

  void _load(PlayerController c) {
    final key = '${widget.track.artist}|${widget.track.title}|${widget.track.thumbnail}';
    if (key == _for) return;
    _for = key;
    _lyrics = lyricsFor(c, widget.track);
    _color = ArtColor.forUrl(widget.track.thumbnail);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    _load(c);
    return FutureBuilder<Lyrics?>(
      future: _lyrics,
      builder: (context, snap) {
        final lyrics = snap.data;
        // Nothing to show → nothing at all: no empty box under the controls.
        if (lyrics == null || lyrics.isEmpty) return const SizedBox.shrink();
        return FutureBuilder<Color>(
          future: _color,
          builder: (context, cs) {
            final color = cs.data ?? ArtColor.fallback;
            return GestureDetector(
              onTap: () => openLyrics(context),
              child: Container(
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('LYRICS',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 10,
                            letterSpacing: 2.4,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    if (lyrics.synced)
                      StreamBuilder<Duration>(
                        stream: audioHandler.player.positionStream,
                        builder: (context, ps) {
                          final active = activeLyricLine(
                              lyrics.lines, (ps.data ?? Duration.zero) + _lookAhead);
                          return _preview(lyrics.lines, active);
                        },
                      )
                    else
                      _plainPreview(lyrics.plain ?? ''),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _SharePill(onTap: () => openLyrics(context, select: true)),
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

  /// The line being sung and the four after it; before the first line, the
  /// opening lines — so the card is never blank over an intro.
  Widget _preview(List<LyricLine> lines, int active) {
    final sung = lines.where((l) => l.text.trim().isNotEmpty).toList();
    if (sung.isEmpty) return const SizedBox.shrink();
    // Position within the sung-only list, so ♪ markers never take a row.
    final activeLine = active < 0 ? null : lines[active];
    final start = activeLine == null ? 0 : sung.indexOf(activeLine).clamp(0, sung.length - 1);
    final shown = sung.skip(start).take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < shown.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(shown[i].text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: i == 0 && activeLine != null ? 1 : 0.72),
                  fontSize: 17,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                )),
          ),
      ],
    );
  }

  Widget _plainPreview(String plain) {
    final lines = plain.split('\n').where((l) => l.trim().isNotEmpty).take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 17,
                    height: 1.3,
                    fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }
}

class _SharePill extends StatelessWidget {
  const _SharePill({required this.onTap});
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
            const Icon(Icons.ios_share_rounded, size: 12, color: Colors.white),
            const SizedBox(width: 5),
            Text('SHARE',
                style: TextStyle(
                    color: Colors.white, fontSize: 10.5, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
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
    showLyricsShareSheet(context, c, t, lines, _color);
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
          _activeLine = active;
          WidgetsBinding.instance.addPostFrameCallback((_) => _center());
        }
        return lines(active);
      },
    );
  }

  void _center() {
    final ctx = _activeKey.currentContext;
    if (ctx == null || !mounted) return;
    Scrollable.ensureVisible(ctx,
        alignment: 0.4, duration: const Duration(milliseconds: 420), curve: Curves.easeOut);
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
          const SizedBox(width: 48),
        ]),
      ]),
    );
  }
}

// ── the share sheet ──────────────────────────────────────────────────────────

Future<void> showLyricsShareSheet(
    BuildContext context, PlayerController c, Track track, List<String> lines, Color color) {
  return openOnce(
      'lyricsShare',
      () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => ChangeNotifierProvider.value(
                value: c, child: _LyricsShareSheet(track: track, lines: lines, color: color)),
          ));
}

class _LyricsShareSheet extends StatefulWidget {
  const _LyricsShareSheet({required this.track, required this.lines, required this.color});
  final Track track;
  final List<String> lines;
  final Color color;

  @override
  State<_LyricsShareSheet> createState() => _LyricsShareSheetState();
}

class _LyricsShareSheetState extends State<_LyricsShareSheet> {
  final _cardKey = GlobalKey();
  bool _sharing = false;

  String get _text {
    final who = (widget.track.artist ?? '').isNotEmpty ? ' — ${widget.track.artist}' : '';
    return '${widget.lines.join('\n')}\n\n${widget.track.title}$who';
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final c = context.read<PlayerController>();
    String? path;
    try {
      await WidgetsBinding.instance.endOfFrame;
      final obj = _cardKey.currentContext?.findRenderObject();
      if (obj is RenderRepaintBoundary) {
        final image = await obj.toImage(pixelRatio: 3.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes != null) {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}/mehfil-lyrics.png');
          await file.writeAsBytes(bytes.buffer.asUint8List());
          path = file.path;
        }
      }
    } catch (_) {/* best-effort — the text still goes */}
    final link = await c.linkForCurrent();
    if (mounted) Navigator.of(context).maybePop();
    await SharePlus.instance.share(ShareParams(
      text: '$_text\nListen on Mehfil — $link',
      files: path != null ? [XFile(path)] : null,
    ));
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text));
    if (mounted) Navigator.of(context).maybePop();
    rootMessenger.showSnackBar(const SnackBar(content: Text('Lyrics copied.')));
  }

  @override
  Widget build(BuildContext context) {
    return SheetFrame(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Share lyrics',
              style: TextStyle(color: Cream.c50, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          // Captured at its own full width regardless of the screen (FittedBox).
          FittedBox(
            child: RepaintBoundary(
              key: _cardKey,
              child: Container(
                width: 340,
                padding: const EdgeInsets.all(22),
                decoration:
                    BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(16)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Artwork(track: widget.track, size: 52)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(widget.track.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                        if ((widget.track.artist ?? '').isNotEmpty)
                          Text(widget.track.artist!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.7), fontSize: 12)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 18),
                  for (final l in widget.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(l,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              height: 1.25,
                              fontWeight: FontWeight.w800)),
                    ),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Icon(Icons.graphic_eq_rounded, size: 14, color: Colors.white),
                    const SizedBox(width: 6),
                    Text('Mehfil',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ]),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _sharing ? null : _share,
                style: FilledButton.styleFrom(
                    backgroundColor: Cream.c50,
                    foregroundColor: AppInk.c900,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: const StadiumBorder()),
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(_sharing ? 'Preparing…' : 'Share'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _copy,
                style: OutlinedButton.styleFrom(
                    foregroundColor: Cream.c200,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: const StadiumBorder()),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy text'),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
