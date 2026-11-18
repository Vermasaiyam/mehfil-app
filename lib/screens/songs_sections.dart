import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../models/track.dart';
import '../services/songs_service.dart';
import '../services/stations_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/branded_footer.dart';
import '../widgets/offline_dialog.dart';
import 'playlist_share_sheet.dart' show showLikedShareSheet;
import '../widgets/song_menu.dart';
import '../widgets/blocked_block.dart';
import '../widgets/song_tile.dart';
import 'download_sheet.dart';
import 'home_intro.dart' show PlaylistCover;
import 'main_shell.dart' show MiniBar;
import 'playlist_detail_screen.dart';
import '../nav.dart';

/// The Liked-songs list as its own screen — opened from the Liked shortcut in
/// the home grid. Just the [LikedSongsBody] under a back button.
class LikedSongsScreen extends StatelessWidget {
  const LikedSongsScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
        settings: const RouteSettings(name: 'liked'),
        builder: (_) => const LikedSongsScreen(),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    return Scaffold(
      backgroundColor: AppInk.c800,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Cream.c50),
        title: const Text('Liked Songs',
            style: TextStyle(
                color: Cream.c50,
                fontSize: 18,
                fontFamily: 'Montserrat',
                fontWeight: FontWeight.w700)),
        // Share lives on the header card (like the playlist detail screen), so
        // there's no duplicate share button in the app bar.
      ),
      body: const SafeArea(top: false, child: LikedSongsBody()),
      // Keep the now-playing mini bar visible here too — this full-screen route
      // would otherwise cover the shell's own bar.
      bottomNavigationBar: c.tracks.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                child: MiniBar(controller: c),
              ),
            ),
    );
  }
}

/// The Liked-songs tab: every song the listener hearted, newest first. Long-press
/// to multi-select and download.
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
        List<Track> tracks() => [for (final s in liked) s.toTrack()];
        // The gold button mirrors the list's state, like the playlist cards: a
        // Pause when Liked Songs is the playing list, and it toggles rather than
        // restarting from the top. The play/pause glyph itself rides the playback
        // stream inside the header, so it stays in sync with a pause from the mini
        // bar, the lock screen or anywhere else.
        final active = c.currentListId == PlayerController.likedId;
        return SelectableSongs(
          songs: liked,
          header: _LikedHeader(
            count: liked.length,
            active: active,
            shuffleOn: c.shuffle,
            onPlay: () => active
                ? c.toggle()
                : (c.shuffle ? c.playLikedShuffled(tracks()) : c.playLiked(tracks())),
            // Spotify toggle: on → shuffle-play from a random song; off → clear.
            onShuffle: () =>
                c.shuffle ? c.toggleShuffle() : c.playLikedShuffled(tracks()),
          ),
          footer: const BrandedFooter(message: 'Every song you have hearted lives here.'),
        );
      },
    );
  }
}

/// The Spotify-style detail header over Liked Songs: a gradient card with a
/// hearted cover, the title and count, and the big Play / Shuffle buttons.
class _LikedHeader extends StatelessWidget {
  const _LikedHeader(
      {required this.count,
      required this.onPlay,
      required this.onShuffle,
      this.active = false,
      this.shuffleOn = false});

  /// Whether Liked Songs is the currently-playing list — the glyph then follows
  /// the playback stream (Pause while it plays, Play when paused).
  final bool active;

  /// Whether shuffle is on, so the button shows gold like Spotify's green.
  final bool shuffleOn;
  final int count;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Gold.c400.withValues(alpha: 0.30), AppInk.c800],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Gold.c400, Color(0xFF7A5CFF)],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Liked Songs',
                        style: TextStyle(
                            color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text('$count ${count == 1 ? 'song' : 'songs'}',
                        style: const TextStyle(color: Cream.c400, fontSize: 12.5)),
                  ],
                ),
              ),
              // Share Liked Songs as a playlist, right on the card — one link
              // carries every liked song so the recipient gets them all.
              IconButton(
                tooltip: 'Share liked songs',
                icon: const Icon(Icons.ios_share_rounded, color: Cream.c200),
                onPressed: () async {
                  final messenger = rootMessenger;
                  final liked = await context.read<PlayerController>().songs.liked();
                  if (liked.isEmpty) {
                    messenger.showSnackBar(const SnackBar(
                        content: Text('Like a few songs first, then share them.')));
                    return;
                  }
                  if (!context.mounted) return;
                  showLikedShareSheet(context, [for (final s in liked) s.toTrack()]);
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              IconButton(
                tooltip: shuffleOn ? 'Shuffle on' : 'Shuffle',
                onPressed: onShuffle,
                icon: Icon(Icons.shuffle_rounded,
                    color: shuffleOn ? Gold.c400 : Cream.c200, size: 24),
              ),
              const Spacer(),
              GestureDetector(
                onTap: onPlay,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: Gold.c400, shape: BoxShape.circle),
                  child: StreamBuilder<bool>(
                    stream:
                        audioHandler.playbackState.map((s) => s.playing).distinct(),
                    builder: (context, snap) {
                      final showPause = active && (snap.data ?? false);
                      return Icon(
                          showPause ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: AppInk.c900,
                          size: 30);
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The History tab: songs actually played, grouped under Today / Yesterday /
/// the date. Long-press to multi-select and download.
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
        return SelectableSongs(
            songs: history,
            groupByDate: true,
            onRemoveFromHistory: c.removeFromHistory,
            footer: const BrandedFooter(message: 'Everything you have played, newest first.'));
      },
    );
  }
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _dayLabel(int ms) {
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

/// A song list you can long-press into a multi-select, then download the picks.
/// Handles History's date headers when [groupByDate] is on.
class SelectableSongs extends StatefulWidget {
  const SelectableSongs(
      {super.key,
      required this.songs,
      this.groupByDate = false,
      this.header,
      this.footer,
      this.onRemoveFromHistory});

  /// When set (the History view), each row's menu offers "Remove from history".
  final void Function(String videoId)? onRemoveFromHistory;
  final List<SongEntry> songs;
  final bool groupByDate;

  /// An optional card that scrolls above the list (Liked Songs' gradient header).
  final Widget? header;

  /// An optional block that scrolls BELOW the last song — the branded sign-off
  /// in Liked and History. Opt-in, so the song lists that are embedded inside
  /// other scrollables do not suddenly grow a footer.
  final Widget? footer;

  @override
  State<SelectableSongs> createState() => _SelectableSongsState();
}

class _SelectableSongsState extends State<SelectableSongs> {
  final Set<String> _sel = {};
  // Songs swiped away this session — hidden immediately so the list (fed by an
  // async future that refetches a frame later) can't re-mount a just-dismissed
  // Dismissible with the same key ("a dismissed Dismissible is still in the
  // tree" assertion). The async removal catches up underneath.
  final Set<String> _removed = {};
  bool get _selecting => _sel.isNotEmpty;

  @override
  void didUpdateWidget(covariant SelectableSongs old) {
    super.didUpdateWidget(old);
    // Once the list itself no longer has a song, its hide is spent — so a song
    // removed and later played again shows up like any other.
    _removed.removeWhere((id) => !widget.songs.any((s) => s.videoId == id));
  }

  /// Remove from history with a 5-second Undo (menu item and swipe alike). The
  /// row hides at once; the REAL removal — a tombstone that syncs to the
  /// account — only happens when the snackbar closes without Undo, so undoing
  /// costs nothing and needs no un-sync. A second removal commits the first:
  /// Undo always means the latest one.
  void _removeSoft(SongEntry s) {
    final onRemove = widget.onRemoveFromHistory;
    if (onRemove == null) return;
    setState(() => _removed.add(s.videoId));
    rootMessenger.hideCurrentSnackBar();
    const window = Duration(seconds: 5);
    final bar = rootMessenger.showSnackBar(SnackBar(
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Removed from history', maxLines: 1, overflow: TextOverflow.ellipsis),
          SizedBox(height: 8),
          // How long Undo has left, draining as the seconds go.
          _CountdownLine(window),
        ],
      ),
      duration: window,
      action: SnackBarAction(label: 'Undo', textColor: Gold.c400, onPressed: () {}),
    ));
    if (bar == null) return onRemove(s.videoId); // no messenger to wait on
    bar.closed.then((reason) {
      if (reason == SnackBarClosedReason.action) {
        if (mounted) setState(() => _removed.remove(s.videoId));
      } else {
        onRemove(s.videoId);
      }
    });
  }

  void _toggle(String id) => setState(() {
        _sel.contains(id) ? _sel.remove(id) : _sel.add(id);
      });

  void _selectAll() =>
      setState(() => _sel.addAll(widget.songs.map((e) => e.videoId)));

  void _clear() => setState(_sel.clear);

  Future<void> _download() async {
    final picks = widget.songs
        .where((s) => _sel.contains(s.videoId))
        .map((s) => s.toTrack())
        .toList();
    _clear();
    await downloadFlow(context, picks);
  }

  Widget _tile(SongEntry s) {
    final tile = SongTile(
      song: s,
      selecting: _selecting,
      selected: _sel.contains(s.videoId),
      onSelectToggle: () => _toggle(s.videoId),
      onLongPress: () => _toggle(s.videoId),
      onRemoveFromHistory: widget.onRemoveFromHistory == null ? null : () => _removeSoft(s),
    );
    final onRemove = widget.onRemoveFromHistory;
    // History rows swipe left to remove (the menu's "Remove from history" stays
    // too). Not while multi-selecting, where a drag is a scroll.
    if (onRemove == null || _selecting) return tile;
    return Dismissible(
      key: ValueKey('hist:${s.videoId}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _removeSoft(s),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 22),
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Cream.c50),
      ),
      child: tile,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    if (widget.header != null) rows.add(widget.header!);
    // Drop anything swiped away this session — see [_removed].
    final songs = _removed.isEmpty
        ? widget.songs
        : widget.songs.where((s) => !_removed.contains(s.videoId)).toList();
    if (widget.groupByDate) {
      String? last;
      for (final s in songs) {
        final label = _dayLabel(s.playedAt ?? 0);
        if (label != last) {
          rows.add(Padding(
            padding: EdgeInsets.only(left: 8, top: last == null ? 4 : 18, bottom: 6),
            child: Text(label,
                style: TextStyle(
                    color: Gold.c400.withValues(alpha: 0.8),
                    fontSize: 11,
                    letterSpacing: 1.5)),
          ));
          last = label;
        }
        rows.add(_tile(s));
      }
    } else {
      rows.addAll(songs.map(_tile));
    }
    if (widget.footer != null) rows.add(widget.footer!);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
            children: rows,
          ),
        ),
        if (_selecting) _SelectBar(
          count: _sel.length,
          onSelectAll: _selectAll,
          onDownload: _download,
          onCancel: _clear,
        ),
      ],
    );
  }
}

class _SelectBar extends StatelessWidget {
  const _SelectBar(
      {required this.count,
      required this.onSelectAll,
      required this.onDownload,
      required this.onCancel});
  final int count;
  final VoidCallback onSelectAll;
  final VoidCallback onDownload;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        decoration: BoxDecoration(
          color: AppInk.c700,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Row(
          children: [
            Text('$count selected',
                style: const TextStyle(color: Cream.c50, fontSize: 13)),
            const Spacer(),
            TextButton(
                onPressed: onSelectAll,
                child: Text('All', style: TextStyle(color: Cream.c400, fontSize: 12.5))),
            IconButton(
              tooltip: 'Cancel',
              onPressed: onCancel,
              icon: const Icon(Icons.close_rounded, color: Cream.c400, size: 20),
            ),
            FilledButton.icon(
              onPressed: onDownload,
              style: FilledButton.styleFrom(
                backgroundColor: Cream.c50,
                foregroundColor: AppInk.c900,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A horizontal row of the listener's saved playlists — art + name, tap to play.
/// Renders nothing when there are none.
class PlaylistCarousel extends StatelessWidget {
  const PlaylistCarousel({super.key, this.limit = 12});
  final int limit;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final lists = c.savedLists.take(limit).toList();
    if (lists.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.queue_music_rounded,
                  color: Gold.c400.withValues(alpha: 0.8), size: 14),
              const SizedBox(width: 6),
              Text('Your playlists', style: TextStyle(color: Cream.c600, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 158,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: lists.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final l = lists[i];
                // Cover auto-forms from the songs when the list has no art of
                // its own (Mixes), via the shared PlaylistCover.
                final active = c.currentListId == l.id;
                final cover = PlaylistCover(list: l, memCacheWidth: 320);
                return GestureDetector(
                  onTap: () =>
                      Navigator.of(context).push(PlaylistDetailScreen.route(l)),
                  child: SizedBox(
                    width: 118,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: 118,
                            height: 118,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                cover,
                                if (active)
                                  Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.4),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: Gold.c400, width: 2),
                                    ),
                                    child: Icon(
                                        c.playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: Gold.c400, size: 30),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(l.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: active ? Gold.c400 : Cream.c200,
                                fontSize: 12,
                                height: 1.25)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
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
class SongCarousel extends StatefulWidget {
  const SongCarousel({super.key, required this.title, required this.liked, this.limit = 12});
  final String title;
  final bool liked;
  final int limit;

  @override
  State<SongCarousel> createState() => _SongCarouselState();
}

class _SongCarouselState extends State<SongCarousel> {
  Future<List<SongEntry>>? _future;
  int _sig = -1;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // Refetch only when the SOURCE actually changes — the liked VERSION for the
    // liked row (so a new like, or an equal-count sync swap, shows), the
    // recommendation version for history — NOT on every notify, which fired each
    // playback tick and made a fresh future flicker the shelf to empty and back
    // (why a new like looked like it "didn't appear").
    final sig = widget.liked ? c.likedVersion : c.recVersion;
    if (sig != _sig) {
      _sig = sig;
      _future = widget.liked ? c.songs.liked() : c.songs.history();
    }
    final liked = widget.liked;
    final title = widget.title;
    final limit = widget.limit;
    return FutureBuilder<List<SongEntry>>(
      future: _future,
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
    final c = context.watch<PlayerController>();
    final url = song.art;
    // The song playing now: gold ring + title, a Pause over the art, and a tap
    // toggles rather than restarting.
    final active = c.current?.videoId == song.videoId;
    return BlockedBlock(
      track: song.toTrack(),
      onAllowed: () => c.playSong(song),
      child: GestureDetector(
      onTap: () => active ? c.toggle() : c.playSong(song),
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
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.cover,
                        memCacheWidth: 320, // ~116px slot, disk-cached
                        fadeInDuration: Duration.zero,
                        placeholder: (_, __) => Container(color: AppInk.c600),
                        errorWidget: (_, __, ___) => Container(
                            color: AppInk.c600,
                            child: const Icon(Icons.music_note_rounded,
                                color: Cream.c600, size: 22))),
                    if (active)
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Gold.c400, width: 2),
                        ),
                        child: Icon(
                            c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Gold.c400, size: 30),
                      ),
                    // Filing a song you have just spotted, without playing it
                    // first. Always drawn, never on hover: a phone has none.
                    Positioned(
                      top: 4,
                      right: 4,
                      // The full song menu (queue, playlists, offline, download,
                      // remove) — the same one every song surface shows, opened
                      // from this compact overlay button.
                      child: GestureDetector(
                        onTap: () => SongMenu.open(context, song.toTrack()),
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: AppInk.c900.withValues(alpha: 0.7),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.more_vert_rounded,
                              color: Cream.c200, size: 15),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(song.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: active ? Gold.c400 : Cream.c200, fontSize: 12, height: 1.25)),
          ],
        ),
      ),
      ),
    );
  }
}

/// "Browse all" — the console-set stations as a grid of colourful category
/// cards, the way Spotify fills its Search page. One tap plays the station.
/// Renders nothing until stations are configured (same as the home strip).
class BrowseAllGrid extends StatefulWidget {
  const BrowseAllGrid({super.key});
  @override
  State<BrowseAllGrid> createState() => _BrowseAllGridState();
}

class _BrowseAllGridState extends State<BrowseAllGrid> {
  late final Future<List<Station>> _future = StationsService().fetch();

  // Deep, warm tones that sit on ink without fighting the cream palette — the
  // Spotify "category card" look, tuned to this theme. Picked by index.
  static const _palette = [
    Color(0xFF5B3A29), Color(0xFF2E4A4A), Color(0xFF4A2E43),
    Color(0xFF3A4A2E), Color(0xFF2E3A5B), Color(0xFF5B4A2E),
  ];

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Station>>(
      future: _future,
      builder: (context, snap) {
        final stations = snap.data ?? const <Station>[];
        if (stations.isEmpty) return const SizedBox.shrink();
        final c = context.read<PlayerController>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Browse all',
                style: TextStyle(color: Cream.c50, fontSize: 16, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            GridView.count(
              padding: EdgeInsets.zero, // else it inherits MediaQuery safe-area insets
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.6,
              children: [
                for (var i = 0; i < stations.length; i++)
                  _BrowseCard(
                    station: stations[i],
                    color: _palette[i % _palette.length],
                    onTap: () {
                      if (blockedOffline(context,
                          'Stations load fresh from the internet — connect to play one.')) {
                        return;
                      }
                      c.open(stations[i].list);
                    },
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _BrowseCard extends StatelessWidget {
  const _BrowseCard(
      {required this.station, required this.color, required this.onTap});
  final Station station;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Text(station.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    height: 1.15)),
            // The tilted note in the corner — Spotify's category-card motif.
            Positioned(
              right: -8,
              bottom: -6,
              child: Transform.rotate(
                angle: 0.4,
                child: Icon(Icons.music_note_rounded,
                    color: Colors.black.withValues(alpha: 0.22), size: 46),
              ),
            ),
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

/// A thin white line that drains from full to empty over [duration] — the
/// time left to press Undo, seen rather than guessed.
class _CountdownLine extends StatelessWidget {
  const _CountdownLine(this.duration);
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: duration,
      builder: (_, left, __) => ClipRRect(
        borderRadius: BorderRadius.circular(1),
        child: LinearProgressIndicator(
          value: left,
          minHeight: 2,
          color: Cream.c50,
          backgroundColor: Colors.white12,
        ),
      ),
    );
  }
}
