import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../main.dart' show authService;
import '../models/track.dart';
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'home_intro.dart' show PlaylistCover;
import '../widgets/artist_row.dart' show ArtistAvatar;
import '../nav.dart';
import '../widgets/sheet_frame.dart';

/// The "Share this playlist" sheet — Spotify's beautiful share card. It shows a
/// rendered card (cover collage, name, owner, first songs, the Mehfil wordmark)
/// and a Share button that shoots the card to a PNG and hands it, with the link,
/// to the OS share sheet (WhatsApp, Stories, Copy link, …).
Future<void> showPlaylistShareSheet(BuildContext context, SavedList list) {
  return _openShareSheet(
    context,
    fileName: 'mehfil-playlist',
    // Re-read the live list each frame so a cover/name edit shows on the card.
    card: (ctx) {
      final live = ctx
          .watch<PlayerController>()
          .savedLists
          .firstWhere((e) => e.id == list.id, orElse: () => list);
      return _ShareCard(list: live);
    },
    storyCard: (_) => _StoryCard(
        cover: list.tracks.isNotEmpty ? list.tracks.first.thumbnail : null,
        title: list.title,
        subtitle: 'Playlist',
        footerRight: 'Playlist'),
    images: [for (final t in list.tracks.take(4)) t.thumbnail],
    copyLink: (c) async => c.linkForList(list),
    onShare: (c, path) => c.shareList(list, imagePath: path),
  );
}

/// Liked Songs, shared as a playlist through the SAME card sheet — a cover
/// collage of the liked songs, and a Share that carries every song in one link
/// (the bundle transport), so the recipient gets them all.
Future<void> showLikedShareSheet(BuildContext context, List<Track> tracks) {
  final list = SavedList(
    id: 'mehfil:liked-share',
    title: 'Liked Songs',
    tracks: tracks,
    savedAt: 0,
    source: 'own',
  );
  return _openShareSheet(
    context,
    fileName: 'mehfil-liked',
    card: (_) => _ShareCard(list: list),
    storyCard: (_) => _StoryCard(
        cover: tracks.isNotEmpty ? tracks.first.thumbnail : null,
        title: 'Liked Songs',
        subtitle: '${tracks.length} ${tracks.length == 1 ? 'song' : 'songs'}',
        footerRight: 'Liked'),
    images: [for (final t in tracks.take(4)) t.thumbnail],
    copyLink: (c) async => (await c.likedShareUrl()) ?? c.linkForApp(),
    onShare: (c, path) => c.shareLikedSongs(imagePath: path),
  );
}

/// The same beautiful card, for a single SONG — cover, title, artist, wordmark.
Future<void> showSongShareSheet(BuildContext context, Track track) =>
    _show(context, _songShareSheet(track));

/// The song share as a SIDE PANEL for Theater's landscape/fullscreen view —
/// YouTube's pattern: the video slides left, this opens on the right — instead
/// of a bottom sheet, which a landscape phone has no height for. [onClose]
/// slides it away (also called once the share has been handed to the OS).
Widget songSharePanel(PlayerController c, Track track, {required VoidCallback onClose}) =>
    ChangeNotifierProvider.value(
        value: c, child: _songShareSheet(track, panel: true, onClose: onClose));

_ShareSheet _songShareSheet(Track track, {bool panel = false, VoidCallback? onClose}) =>
    _ShareSheet(
      fileName: 'mehfil-song',
      card: (_) => _SongShareCard(track: track),
      storyCard: (_) => _StoryCard(
          cover: track.thumbnail,
          title: track.title,
          subtitle: track.artist,
          footerRight: 'Now playing'),
      images: [track.thumbnail],
      copyLink: (c) async => c.linkForTrack(track),
      onShare: (c, path) => c.shareTrack(track, imagePath: path),
      panel: panel,
      onClose: onClose,
    );

/// The same card, for LYRICS — the cover, the song and the lines somebody
/// picked, in Mehfil's own colours (every share wears one theme, the way
/// Spotify's do). Card or Story, like the rest.
Future<void> showLyricsShareSheet(BuildContext context, Track track, List<String> lines) {
  return _openShareSheet(
    context,
    fileName: 'mehfil-lyrics',
    card: (_) => _LyricsShareCard(track: track, lines: lines),
    storyCard: (_) => _LyricsStoryCard(track: track, lines: lines),
    images: [track.thumbnail],
    copyLink: (c) async => c.linkForTrack(track),
    onShare: (c, path) => c.shareLyrics(track, lines, imagePath: path),
  );
}

/// And for Mehfil itself — a branded card people can post to bring others in.
Future<void> showAppShareSheet(BuildContext context) {
  return _openShareSheet(
    context,
    fileName: 'mehfil',
    card: (_) => const _AppShareCard(),
    storyCard: (_) => const _StoryCard(
        assetCover: 'assets/images/logo.png',
        title: 'Mehfil',
        subtitle: 'A quieter way to listen.',
        footerRight: 'mehfilmusic.vercel.app'),
    copyLink: (c) async => c.linkForApp(),
    onShare: (c, path) => c.shareApp(imagePath: path),
  );
}

/// The same beautiful card, for an ARTIST — a circular avatar, the name, a few
/// of their songs, the wordmark. Shared with the /?artist= link.
Future<void> showArtistShareSheet(BuildContext context, String name,
    {String? art, List<Track> songs = const []}) {
  return _openShareSheet(
    context,
    fileName: 'mehfil-artist',
    card: (_) => _ArtistShareCard(name: name, art: art, songs: songs),
    storyCard: (_) => _StoryCard(
        cover: art, title: name, subtitle: 'Artist', footerRight: 'Artist'),
    images: [if (art != null && art.isNotEmpty) art, for (final t in songs.take(4)) t.thumbnail],
    copyLink: (c) async => c.linkForArtist(name),
    onShare: (c, path) => c.shareArtist(name, imagePath: path),
  );
}

/// A jam room's code, as a card people can join from.
Future<void> showJamShareSheet(BuildContext context, String code) {
  return _openShareSheet(
    context,
    fileName: 'mehfil-jam',
    card: (_) => _JamShareCard(code: code),
    storyCard: (_) => _JamStoryCard(code: code),
    copyLink: (c) async => c.linkForJam(code),
    onShare: (c, path) => c.shareJam(code, imagePath: path),
  );
}

/// The whole library — the first few lists named — as one card.
Future<void> showAllPlaylistsShareSheet(BuildContext context) {
  return _openShareSheet(
    context,
    fileName: 'mehfil-playlists',
    card: (ctx) => _AllPlaylistsShareCard(
        lists: ctx.watch<PlayerController>().savedLists),
    storyCard: (ctx) {
      final lists = ctx.watch<PlayerController>().savedLists;
      return _StoryCard(
        cover: lists.isNotEmpty && lists.first.tracks.isNotEmpty
            ? lists.first.tracks.first.thumbnail
            : null,
        title: 'My playlists',
        subtitle: '${lists.length} ${lists.length == 1 ? 'playlist' : 'playlists'}',
        footerRight: 'Playlists',
      );
    },
    copyLink: (c) async => c.buildShareAllUrl(),
    onShare: (c, path) => c.shareAllPlaylists(imagePath: path),
  );
}

/// One sheet for all three: shows the [card], and a Share button that captures
/// it to a PNG and hands it (with the link) to the OS via [onShare]. Falls back
/// to a text-only share if the capture fails.
Future<void> _openShareSheet(
  BuildContext context, {
  required String fileName,
  required Widget Function(BuildContext) card,
  required Future<void> Function(PlayerController, String? imagePath) onShare,
  Future<String> Function(PlayerController)? copyLink,
  List<String> images = const [],
  // The 9:16 story version of this card. Present on every share, so the sheet
  // shows a Card / Story toggle — Spotify-style — for all share kinds.
  Widget Function(BuildContext)? storyCard,
}) {
  return _show(
    context,
    _ShareSheet(
        fileName: fileName,
        card: card,
        storyCard: storyCard,
        onShare: onShare,
        copyLink: copyLink,
        images: images),
  );
}

Future<void> _show(BuildContext context, _ShareSheet sheet) {
  final c = context.read<PlayerController>();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ChangeNotifierProvider.value(value: c, child: sheet),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet(
      {required this.fileName,
      required this.card,
      required this.onShare,
      this.storyCard,
      this.copyLink,
      this.images = const [],
      this.panel = false,
      this.onClose});
  final String fileName;

  /// Laid out as a side panel (Theater, landscape): full height, a title row
  /// with a close button instead of a drag handle, no rounded top.
  final bool panel;

  /// Dismisses this sheet — the panel's close; a bottom sheet pops itself.
  final VoidCallback? onClose;
  final Widget Function(BuildContext) card;

  /// The 9:16 story variant of [card]; when present the sheet offers a toggle.
  final Widget Function(BuildContext)? storyCard;
  final Future<void> Function(PlayerController, String? imagePath) onShare;

  /// Builds the plain web link to copy, when this kind supports one.
  final Future<String> Function(PlayerController)? copyLink;

  /// Cover URLs to warm into cache before the card is captured — otherwise the
  /// boundary is snapped while the art is still a placeholder and a grey box
  /// gets baked into the shared image.
  final List<String> images;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;
  bool _story = false; // Card (false) or Story (true) format

  @override
  void initState() {
    super.initState();
    // Warm the cover(s) right away so the preview — and the captured PNG — show
    // the real art instead of the placeholder.
    WidgetsBinding.instance.addPostFrameCallback((_) => _precache());
  }

  Future<void> _precache() async {
    for (final url in widget.images) {
      if (url.isEmpty || !mounted) continue;
      try {
        await precacheImage(CachedNetworkImageProvider(url), context)
            .timeout(const Duration(seconds: 5));
      } catch (_) {/* leave the branded fallback for this one */}
    }
    if (mounted) setState(() {}); // rebuild the card now the cache is warm
  }

  Future<void> _copy() async {
    final builder = widget.copyLink;
    if (builder == null) return;
    final messenger = rootMessenger;
    final c = context.read<PlayerController>();
    try {
      final link = await builder(c);
      await Clipboard.setData(ClipboardData(text: link));
      messenger.showSnackBar(const SnackBar(content: Text('Link copied')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't copy the link")));
    }
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final c = context.read<PlayerController>();
    String? path;
    try {
      // Make sure the art is in cache before snapping the boundary.
      await _precache();
      await WidgetsBinding.instance.endOfFrame;
      final obj = _cardKey.currentContext?.findRenderObject();
      if (obj is RenderRepaintBoundary) {
        final image = await obj.toImage(pixelRatio: 3.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes != null) {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}/${widget.fileName}.png');
          await file.writeAsBytes(bytes.buffer.asUint8List());
          path = file.path;
        }
      }
    } catch (_) {/* best-effort — fall back to a text-only share */}
    if (mounted) _close();
    await widget.onShare(c, path);
  }

  void _close() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    // Scrolls rather than overflows: a landscape phone has less height than the
    // card + buttons need, and the card itself scales down to the width it has
    // (FittedBox) — captured at its own full size regardless, so the shared
    // image is never a scaled-down one.
    final pad = EdgeInsets.fromLTRB(20, panel ? 6 : 10, 20, 20);
    final column = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (panel)
              Row(children: [
                const Expanded(
                  child: Text('Share',
                      style: TextStyle(
                          color: Cream.c50,
                          fontSize: 16,
                          fontFamily: 'Montserrat',
                          fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: _close,
                  icon: const Icon(Icons.close_rounded, color: Cream.c200),
                ),
              ])
            else
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
            const SizedBox(height: 14),
            // Card / Story format toggle — offered on every share, Spotify-style.
            if (widget.storyCard != null) ...[
              _FormatToggle(
                story: _story,
                onChanged: (v) => setState(() => _story = v),
              ),
              const SizedBox(height: 14),
            ],
            // The card that becomes the shared image (the selected format).
            FittedBox(
              fit: BoxFit.scaleDown,
              child: RepaintBoundary(
                key: _cardKey,
                child: _story && widget.storyCard != null
                    ? widget.storyCard!(context)
                    : widget.card(context),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Gold.c400,
                  foregroundColor: AppInk.c900,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _sharing ? null : _share,
                icon: _sharing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppInk.c900))
                    : const Icon(Icons.ios_share_rounded, size: 20),
                label: Text(_sharing ? 'Preparing…' : 'Share',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ),
            ),
            if (widget.copyLink != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Cream.c200,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: _sharing ? null : _copy,
                  icon: const Icon(Icons.link_rounded, size: 20),
                  label: const Text('Copy link',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ],
        );
    if (panel) {
      return Material(
          color: AppInk.c800, child: SingleChildScrollView(padding: pad, child: column));
    }
    // Capped and scrollable, with the frame's scrollbar and edge fade; the
    // handle is the column's own (it doubles as the Card/Story header row).
    return SheetFrame(handle: false, padding: pad, child: column);
  }
}

/// A branded stand-in for cover art that hasn't loaded — a music glyph on the
/// card's own gradient, so a missing image reads as intentional, not the ugly
/// empty grey box that used to get baked into the shared PNG.
Widget _coverFallback(double size) => Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A2F6A), Color(0xFF1A1530)],
        ),
      ),
      child: Icon(Icons.music_note_rounded,
          color: Colors.white.withValues(alpha: 0.5), size: size * 0.42),
    );

/// The share card itself — a self-contained image of the playlist.
class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.list});
  final SavedList list;

  @override
  Widget build(BuildContext context) {
    final songs = list.tracks;
    final owner = authService.user?.name ?? 'You';
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 96,
                  height: 96,
                  child: PlaylistCover(list: list, memCacheWidth: 320),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(list.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w800,
                            height: 1.15)),
                    const SizedBox(height: 6),
                    Text('Playlist · $owner',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (final t in songs.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: CachedNetworkImage(
                        imageUrl: t.thumbnail,
                        width: 36,
                        height: 36,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => _coverFallback(36),
                        errorWidget: (_, __, ___) => _coverFallback(36),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                          if ((t.artist ?? '').isNotEmpty)
                            Text(t.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.7), fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _logoMark(18),
              const SizedBox(width: 6),
              const Text('MEHFIL',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2)),
              const Spacer(),
              Text('${list.count} songs',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5)),
            ],
          ),
        ],
      ),
    );
  }
}

/// The share card for an ARTIST — a circular avatar, the name, a few of their
/// songs, the wordmark. Same width and frame as the playlist card.
class _ArtistShareCard extends StatelessWidget {
  const _ArtistShareCard({required this.name, this.art, this.songs = const []});
  final String name;
  final String? art;
  final List<Track> songs;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ArtistAvatar(name: name, art: art, size: 84),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w800,
                            height: 1.15)),
                    const SizedBox(height: 6),
                    Text('Artist',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (final t in songs.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: CachedNetworkImage(
                        imageUrl: t.thumbnail,
                        width: 36,
                        height: 36,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => _coverFallback(36),
                        errorWidget: (_, __, ___) => _coverFallback(36),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 16),
          const _Wordmark(right: 'Artist'),
        ],
      ),
    );
  }
}

/// The share card for a single SONG — one big cover, the title and artist, the
/// wordmark. Same width and frame as the playlist card so they feel like a set.
class _SongShareCard extends StatelessWidget {
  const _SongShareCard({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: CachedNetworkImage(
              imageUrl: track.thumbnail,
              width: 220,
              height: 220,
              fit: BoxFit.cover,
              placeholder: (_, __) => _coverFallback(220),
              errorWidget: (_, __, ___) => _coverFallback(220),
            ),
          ),
          const SizedBox(height: 16),
          Text(track.title,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  height: 1.15)),
          if ((track.artist ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(track.artist!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13)),
          ],
          const SizedBox(height: 16),
          const _Wordmark(right: 'Now playing'),
        ],
      ),
    );
  }
}

/// The share card for LYRICS — the cover and song up top, the picked lines
/// large beneath, the wordmark below. Same width, frame and gradient as every
/// other card, so a shared lyric is recognisably Mehfil.
class _LyricsShareCard extends StatelessWidget {
  const _LyricsShareCard({required this.track, required this.lines});
  final Track track;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedNetworkImage(
                  imageUrl: track.thumbnail,
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => _coverFallback(52),
                  errorWidget: (_, __, ___) => _coverFallback(52),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w700,
                            height: 1.2)),
                    if ((track.artist ?? '').isNotEmpty)
                      Text(track.artist!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72), fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Text(l,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      height: 1.3,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 14),
          const _Wordmark(right: 'Lyrics'),
        ],
      ),
    );
  }
}

/// The 9:16 story version of the lyrics card — the lines are the hero, with a
/// small cover and the song above them. Same gradient and wordmark as every
/// other story.
class _LyricsStoryCard extends StatelessWidget {
  const _LyricsStoryCard({required this.track, required this.lines});
  final Track track;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 300,
      height: 533, // 9:16
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 40),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedNetworkImage(
                  imageUrl: track.thumbnail,
                  width: 46,
                  height: 46,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => _coverFallback(46),
                  errorWidget: (_, __, ___) => _coverFallback(46),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w700,
                            height: 1.2)),
                    if ((track.artist ?? '').isNotEmpty)
                      Text(track.artist!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.7), fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          const Spacer(),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(l,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      height: 1.3,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w800)),
            ),
          const Spacer(),
          const _Wordmark(right: 'Lyrics'),
        ],
      ),
    );
  }
}

/// A generic 9:16 story card for Instagram / WhatsApp status — full-bleed, a big
/// cover (or a branded gradient when there's none), a title, an optional
/// subtitle and the wordmark. Captured at 3× → a 1080×1920 PNG. One card for
/// every share kind (song, playlist, artist, app, jam, all-playlists).
class _StoryCard extends StatelessWidget {
  const _StoryCard({
    this.cover,
    this.assetCover,
    required this.title,
    this.subtitle,
    this.footerRight = 'Now playing',
  });
  final String? cover;

  /// A bundled asset (the Mehfil logo) used as the hero when there's no network
  /// cover — for the Mehfil-invite card, so the logo blends into the gradient.
  final String? assetCover;
  final String title;
  final String? subtitle;
  final String footerRight;

  @override
  Widget build(BuildContext context) {
    final hasCover = cover != null && cover!.isNotEmpty;
    return Container(
      width: 300,
      height: 533, // 9:16
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 44),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Spacer(),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: assetCover != null
                ? Image.asset(assetCover!, width: 230, height: 230, fit: BoxFit.cover)
                : hasCover
                    ? CachedNetworkImage(
                        imageUrl: cover!,
                        width: 230,
                        height: 230,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => _coverFallback(230),
                        errorWidget: (_, __, ___) => _coverFallback(230),
                      )
                    : _coverFallback(230),
          ),
          const SizedBox(height: 26),
          Text(title,
              maxLines: 3,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  height: 1.15)),
          if ((subtitle ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(subtitle!,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 14)),
          ],
          const Spacer(),
          _Wordmark(right: footerRight),
        ],
      ),
    );
  }
}

/// The Card / Story segmented toggle at the top of the share sheet.
class _FormatToggle extends StatelessWidget {
  const _FormatToggle({required this.story, required this.onChanged});
  final bool story;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, bool selected, VoidCallback onTap) => Expanded(
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: selected ? Gold.c400 : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: Text(label,
                  style: TextStyle(
                      color: selected ? AppInk.c900 : Cream.c200,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          chip('Card', !story, () => onChanged(false)),
          chip('Story', story, () => onChanged(true)),
        ],
      ),
    );
  }
}

/// The share card for Mehfil itself — the wordmark and a line about what it is.
class _AppShareCard extends StatelessWidget {
  const _AppShareCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 30),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The Mehfil logo as the hero — its dark-purple ground blends into the
          // card's indigo gradient; a soft gold glow lifts it off the panel.
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                    color: Gold.c400.withValues(alpha: 0.28),
                    blurRadius: 28,
                    spreadRadius: -4),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset('assets/images/logo.png', width: 92, height: 92),
            ),
          ),
          const SizedBox(height: 14),
          const Text('MEHFIL',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  letterSpacing: 4)),
          const SizedBox(height: 10),
          const Text('A quieter way to listen.',
              style: TextStyle(
                  color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Paste a playlist. Press play. No feed,\nno account, no next-video roulette.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72), fontSize: 12, height: 1.4)),
        ],
      ),
    );
  }
}

/// The Mehfil logo as a small rounded tile — sits before the MEHFIL wordmark on
/// every share card and story, so the brand mark is always present.
Widget _logoMark(double size) => ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: Image.asset('assets/images/logo.png',
          width: size, height: size, fit: BoxFit.cover),
    );

/// The MEHFIL footer row shared by the song card — wordmark left, a note right.
class _Wordmark extends StatelessWidget {
  const _Wordmark({this.right = ''});
  final String right;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _logoMark(18),
        const SizedBox(width: 6),
        const Text('MEHFIL',
            style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontFamily: 'Montserrat',
                fontWeight: FontWeight.w800,
                letterSpacing: 2)),
        const Spacer(),
        if (right.isNotEmpty)
          Text(right,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5)),
      ],
    );
  }
}

/// The jam card — the wordmark and the big room code to join.
class _JamShareCard extends StatelessWidget {
  const _JamShareCard({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 30),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _logoMark(22),
              const SizedBox(width: 8),
              const Text('MEHFIL',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w800,
                      letterSpacing: 3)),
            ],
          ),
          const SizedBox(height: 12),
          Text('Listen together — join my jam',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
          const SizedBox(height: 18),
          // The QR sits in the middle — a friend scans it with any camera /
          // Google Lens and it opens Mehfil to join — with the code written
          // BELOW it for anyone typing it in by hand.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(14)),
            child: QrImageView(
              data: context.read<PlayerController>().linkForJam(code),
              version: QrVersions.auto,
              size: 168,
              gapless: true,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 18),
          Text(code,
              style: const TextStyle(
                  color: Gold.c400,
                  fontSize: 40,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8)),
          const SizedBox(height: 8),
          Text('Scan the code, or enter it in Mehfil',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 11.5)),
        ],
      ),
    );
  }
}

/// The jam STORY card (9:16) — the QR big in the middle, the code below, so a
/// posted status is join-by-scan too. Mirrors the square [_JamShareCard].
class _JamStoryCard extends StatelessWidget {
  const _JamStoryCard({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 300,
      height: 533, // 9:16
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 44),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const _Wordmark(right: 'Jam'),
          const Spacer(),
          Text('Listen together — join my jam',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 14)),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: QrImageView(
              data: context.read<PlayerController>().linkForJam(code),
              version: QrVersions.auto,
              size: 200,
              gapless: true,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 20),
          Text(code,
              style: const TextStyle(
                  color: Gold.c400,
                  fontSize: 44,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  letterSpacing: 9)),
          const SizedBox(height: 8),
          Text('Scan the code, or enter it in Mehfil',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12)),
          const Spacer(),
        ],
      ),
    );
  }
}

/// The whole-library card — a cover, "My playlists", the first few names.
class _AllPlaylistsShareCard extends StatelessWidget {
  const _AllPlaylistsShareCard({required this.lists});
  final List<SavedList> lists;

  @override
  Widget build(BuildContext context) {
    final n = lists.length;
    final shown = lists.take(4).toList();
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2350), Color(0xFF120E20)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (shown.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: PlaylistCover(list: shown.first, memCacheWidth: 240),
                  ),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('My playlists',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('$n on Mehfil',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
          if (shown.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (final l in shown)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('•  ${l.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
              ),
          ],
          const SizedBox(height: 16),
          _Wordmark(right: '$n ${n == 1 ? 'playlist' : 'playlists'}'),
        ],
      ),
    );
  }
}
