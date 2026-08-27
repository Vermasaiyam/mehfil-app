import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../services/greeting.dart';
import '../services/insights.dart' show RecTrack;
import '../services/library_service.dart';
import '../widgets/foreground_ticker.dart';
import '../services/stations_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/now_playing_shelf.dart';
import '../widgets/downloads_card.dart';
import '../widgets/offline_block.dart';
import '../widgets/offline_dialog.dart';
import '../widgets/recap_card.dart';
import 'add_to_playlist_sheet.dart';
import 'download_sheet.dart';
import 'songs_sections.dart';

/// The scrolling part of the landing: a rotating line about listening, and — if
/// the console has set any — a few one-tap stations. The greeting and clock sit
/// above it, in the fixed header.
class HomeIntro extends StatelessWidget {
  const HomeIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final hasLists = context.watch<PlayerController>().savedLists.isNotEmpty;
    // Plain content column — the scrolling is owned by the home tab's
    // CustomScrollView (so the title and search bar can pin above it).
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Downloads — everything available with no connection, in one place.
          // At the very top so it's the first thing offline (when the rest greys
          // out); hides itself when nothing is saved. See DownloadsCard.
          const DownloadsCard(),
          // Spotify's home opens on a 2-column grid of quick-launch shortcuts —
          // your recent playlists, one tap to play. Renders nothing until there
          // are lists to show.
          const _RecentGrid(),
          // Your Recap (Wrapped), right on Home the way Spotify surfaces it.
          // Hides itself until there is enough listening; its own vertical gap
          // travels with it so a hidden card leaves no empty space.
          const RecapCard(),
          const _QuoteLine(),
          // What is running, already open. Renders nothing with an empty
          // queue, which is every visit that is not a browse.
          const NowPlayingShelf(),
          // "On Repeat" — your most-played, as a one-tap mix. Hides itself when
          // there is too little listening to build one.
          const _OnRepeat(),
          const SongCarousel(title: 'Jump back in', liked: false),
          const SongCarousel(title: 'Songs you love', liked: true),
          if (hasLists) const _SavedPlaylists(),
          const _Stations(),
          if (!hasLists) const _EmptyHint(),
        ],
      ),
    );
  }
}

/// The home shortcuts grid — your recent playlists as a 2-column grid of
/// compact tiles, one tap to play, exactly where Spotify's home opens. Hidden
/// until there are lists worth showing.
class _RecentGrid extends StatelessWidget {
  const _RecentGrid();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final lists = c.savedLists
        .where((l) =>
            l.id == PlayerController.mixesId || l.count > 1 || l.pinned)
        .take(6)
        .toList();
    if (lists.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GridView.count(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 2.9,
        children: [for (final l in lists) _RecentTile(list: l)],
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.list});
  final SavedList list;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final active = c.currentListId == list.id;
    final url = (list.artUrl != null && list.artUrl!.isNotEmpty)
        ? list.artUrl
        : (list.tracks.isNotEmpty ? list.tracks.first.thumbnail : null);
    return OfflineBlock(
      blocked: c.offlineRestricted && !c.listPlayableOffline(list),
      message: 'Only your downloads play offline.',
      child: GestureDetector(
      // Tap plays it (or toggles the one already running), like the home cards.
      onTap: () => active ? c.toggle() : c.openSaved(list),
      child: Container(
        decoration: BoxDecoration(
          color: active ? Gold.c400.withValues(alpha: 0.16) : AppInk.c700,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: double.infinity,
              child: (url == null || url.isEmpty)
                  ? _GeneratedCover(label: list.label)
                  : CachedNetworkImage(
                      imageUrl: url,
                      fit: BoxFit.cover,
                      memCacheWidth: 128,
                      fadeInDuration: Duration.zero,
                      placeholder: (_, __) => _GeneratedCover(label: list.label),
                      errorWidget: (_, __, ___) => _GeneratedCover(label: list.label),
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(list.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: active ? Gold.c400 : Cream.c200,
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

/// A cover for a playlist that has no art and no loaded songs yet — a warm dark
/// tile with its initial in gold serif, on the app's own palette (no off-theme
/// colours). No network, so it's free on low-end devices.
class _GeneratedCover extends StatelessWidget {
  const _GeneratedCover({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final trimmed = label.trim();
    final ch = trimmed.isEmpty ? '♪' : trimmed.characters.first.toUpperCase();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppInk.c600, AppInk.c800],
        ),
      ),
      alignment: Alignment.center,
      child: Text(ch,
          style: TextStyle(
              color: Gold.c400.withValues(alpha: 0.85),
              fontSize: 20,
              fontWeight: FontWeight.w700,
              fontFamily: 'Montserrat')),
    );
  }
}

/// "On Repeat" — a generated mix of your most-played songs (services/insights
/// recommendTracks), one tap to play the lot. A featured card near the top, the
/// way Spotify surfaces "Made for you". Hidden until there is enough listening.
/// Loaded once per mount; it refreshes on the next visit / app start.
class _OnRepeat extends StatefulWidget {
  const _OnRepeat();

  @override
  State<_OnRepeat> createState() => _OnRepeatState();
}

class _OnRepeatState extends State<_OnRepeat> {
  Future<List<RecTrack>>? _future;
  int _seenVersion = -1;

  @override
  Widget build(BuildContext context) {
    // Recompute only when the recommendation source actually changes (a
    // cross-device warm resolved) — not on every playback tick.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    if (_seenVersion != version) {
      _seenVersion = version;
      _future = context.read<PlayerController>().recommended();
    }
    return FutureBuilder<List<RecTrack>>(
      future: _future,
      builder: (context, snap) {
        // watch so the playing-song highlight follows the queue.
        final c = context.watch<PlayerController>();
        final all = snap.data ?? const <RecTrack>[];
        // Offline: On Repeat can only offer what's cached, like every other
        // surface — so filter to backed-up songs (and hide if too few remain).
        final recs = c.offlineRestricted
            ? all.where((r) => c.isSongCached(r.videoId)).toList()
            : all;
        if (recs.length < 4) return const SizedBox.shrink();
        final playingHere = c.currentListId == PlayerController.onRepeatId;
        final curId = c.current?.videoId;
        final first = recs.first;
        final art = (first.art != null && first.art!.isNotEmpty)
            ? first.art!
            : (first.videoId.isNotEmpty
                ? 'https://i.ytimg.com/vi/${first.videoId}/mqdefault.jpg'
                : null);
        return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Container(
            decoration: BoxDecoration(
              // Muted, not neon — the old pink→purple fought the warm/ink
              // palette. A deep, restrained violet that still reads as its own
              // featured card.
              gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF3E2F58), Color(0xFF1C1826)]),
              borderRadius: BorderRadius.circular(16),
            ),
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                iconColor: Colors.white,
                collapsedIconColor: Colors.white70,
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                childrenPadding: const EdgeInsets.only(bottom: 6),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: art == null
                        ? const Icon(Icons.repeat_rounded,
                            color: Colors.white70, size: 22)
                        : Opacity(
                            opacity: 0.85,
                            child: CachedNetworkImage(
                              imageUrl: art,
                              fit: BoxFit.cover,
                              memCacheWidth: 128,
                              fadeInDuration: Duration.zero,
                              placeholder: (_, __) => const SizedBox.shrink(),
                              errorWidget: (_, __, ___) =>
                                  const Icon(Icons.repeat_rounded, color: Colors.white70),
                            ),
                          ),
                  ),
                ),
                title: const Text('On Repeat',
                    style: TextStyle(
                        color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                subtitle: Text('${recs.length} songs · your most played',
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85), fontSize: 11.5)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.play_circle_fill_rounded,
                          color: Colors.white, size: 30),
                      onPressed: () => c.playRecommended(),
                    ),
                    const Icon(Icons.expand_more_rounded, color: Colors.white70),
                  ],
                ),
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 264),
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < recs.length; i++)
                            Builder(builder: (context) {
                              final r = recs[i];
                              final t = Track(
                                  videoId: r.videoId,
                                  title: r.title ?? 'Unknown',
                                  artist: r.artist,
                                  artUrl: r.art);
                              return _SongRow(
                                track: t,
                                index: i,
                                active: playingHere && r.videoId == curId,
                                onPlay: () => c.playRecommendedAt(i),
                                onQueue: () {
                                  c.addTrackToQueue(t);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Added to the queue')));
                                },
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shown on a fresh, empty landing — a quiet nudge toward the paste bar above,
/// so the open space feels intentional instead of unfinished.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 36),
      child: Column(
        children: [
          Icon(Icons.library_music_outlined,
              color: Gold.c400.withValues(alpha: 0.55), size: 30),
          const SizedBox(height: 12),
          Text('Your playlists will gather here',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Cream.c200, fontSize: 14)),
          const SizedBox(height: 6),
          Text(
            'Paste a YouTube or Spotify link above, or search a song —\nwhatever you play is saved for next time.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Cream.c600, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}

/// Your saved playlists, right on the landing so it isn't a wall of empty space.
/// Each one opens into its songs — tap a song to play it, or queue it up.
class _SavedPlaylists extends StatelessWidget {
  const _SavedPlaylists();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // A one-track "playlist" is a single song that belongs in Mixes, not a
    // shelf of its own — hide the clutter (including any synced from the older
    // web behaviour). Mixes always shows; an explicitly pinned single stays.
    final lists = c.savedLists
        .where((l) =>
            l.id == PlayerController.mixesId || l.count > 1 || l.pinned)
        .toList();
    if (lists.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your playlists',
              style: TextStyle(color: Cream.c600, fontSize: 12)),
          const SizedBox(height: 8),
          for (final l in lists) PlaylistCard(list: l),
        ],
      ),
    );
  }
}

/// A saved playlist as an expandable card — the header shows its cover, name and
/// controls, and tapping it drops down the songs (loaded on first open) with
/// per-song play/queue/remove, plus Share/Export. Used on Home and in the
/// Library so the "dropdown" is the same wherever a playlist appears.
class PlaylistCard extends StatelessWidget {
  const PlaylistCard({super.key, required this.list, this.onOpen, this.trailingMenu});
  final SavedList list;

  /// Called when a play action actually starts (so a host sheet can close).
  final VoidCallback? onOpen;

  /// An extra control on the header, right of the expand chevron — the Library
  /// passes its pin/rename/remove menu here; Home passes nothing.
  final Widget? trailingMenu;

  @override
  Widget build(BuildContext context) {
    // watch (not read) so the playing-song highlight follows the queue. Notifies
    // are already filtered to meaningful changes, so this isn't per-tick churn.
    final c = context.watch<PlayerController>();
    // Read the LIVE list by id, not the stub captured when this card was built:
    // hydration replaces the saved list with a filled copy, and reading the old
    // reference is why the songs never appeared after loading.
    final live = c.savedLists.firstWhere((e) => e.id == list.id, orElse: () => list);
    final songs = live.tracks;
    final playingHere = c.currentListId == list.id;
    final curId = c.current?.videoId;
    // Offline / too-poor-to-stream: a list with nothing cached is greyed and
    // locked, the rest stay live (Spotify-style). Auto-cache counts, so a list
    // you've played is still reachable even if never downloaded.
    final blocked = c.offlineRestricted && !c.listPlayableOffline(live);
    return OfflineBlock(
      blocked: blocked,
      message: 'Only your downloads play offline.',
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          // No PageStorageKey here: ExpansionTile stores its expanded state (a
          // bool) in PageStorage, and the songs SingleChildScrollView below
          // restores its scroll offset (a double) from the same bucket — a key
          // made them collide, and the scroll view read the bool as a double
          // ("bool is not a subtype of double?"). The tile keeps its expanded
          // state across the hydration rebuild through normal element reuse.
          iconColor: Gold.c400,
          collapsedIconColor: Cream.c600,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.only(bottom: 6),
          // A synced playlist is a stub (a count, no songs) until it's opened —
          // load its songs the first time the card is expanded so they show,
          // WITHOUT playing it, so you can add one song to the queue on its own.
          onExpansionChanged: (open) {
            if (open && songs.isEmpty) c.ensureListTracks(live);
          },
          // The list's own cover, or its first song's when it has none (a mix
          // or a synced list often arrives without one).
          leading: _Thumb(
              label: live.label,
              url: (live.artUrl != null && live.artUrl!.isNotEmpty)
                  ? live.artUrl
                  : (songs.isNotEmpty ? songs.first.thumbnail : null)),
          title: Row(
            children: [
              if (live.pinned) ...[
                Icon(Icons.push_pin, color: Gold.c400, size: 13),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(list.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: playingHere ? Gold.c400 : Cream.c50, fontSize: 14)),
              ),
            ],
          ),
          subtitle: Text('${list.count} songs',
              style: const TextStyle(color: Cream.c400, fontSize: 11.5)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Download toggle, right on the header where Spotify keeps it —
              // no need to expand the card to find "Save offline".
              _OfflineTrailing(list: live),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.play_circle_fill_rounded,
                    color: Cream.c50, size: 30),
                onPressed: () {
                  c.openSaved(live);
                  onOpen?.call();
                },
              ),
              const Icon(Icons.expand_more_rounded, color: Cream.c600),
              if (trailingMenu != null) trailingMenu!,
            ],
          ),
          children: [
            // The songs flow inline in the page's own scroll — no inner capped
            // scroll box. A nested scroller trapped the gesture at its top/bottom
            // (you couldn't scroll the page past a long open playlist), and it's
            // how Spotify shows a playlist too: one scroll, the whole list.
            if (songs.isNotEmpty)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < songs.length; i++)
                    // Inside a reachable list, a song that isn't cached is greyed
                    // and locked while offline — play it once online and it saves.
                    OfflineBlock(
                      blocked: c.offlineRestricted &&
                          !c.isSongCached(songs[i].videoId),
                      message: 'Not saved offline yet.',
                      child: _SongRow(
                        track: songs[i],
                        index: i,
                        active: playingHere && songs[i].videoId == curId,
                        onPlay: () {
                          c.playFromSaved(live, i);
                          onOpen?.call();
                        },
                        onQueue: () => _queued(context, c, songs[i]),
                        // Only a playlist you built (Mixes included) can have
                        // songs removed — a source list's come from its link.
                        onRemove: live.isOwn
                            ? () => c.removeFromOwnList(live.id, songs[i])
                            : null,
                      ),
                    ),
                ],
              )
            else if (c.isHydrating(list.id))
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Center(
                  child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400)),
                ),
              )
            else
              // Not a dead-end any more: load the songs in place (no play, no
              // play-count bump) so you can add one to the queue on its own.
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: TextButton.icon(
                  onPressed: c.online ? () => c.ensureListTracks(live) : null,
                  icon: const Icon(Icons.playlist_add_check_rounded,
                      color: Gold.c400, size: 18),
                  label: Text(c.online ? 'Load its songs' : 'Offline — connect to load',
                      style: TextStyle(color: Gold.c400, fontSize: 12.5)),
                ),
              ),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () => c.shareList(live),
                  icon: const Icon(Icons.ios_share_rounded,
                      color: Gold.c400, size: 16),
                  label: Text('Share',
                      style: TextStyle(color: Gold.c400, fontSize: 12.5)),
                ),
                if (songs.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => downloadFlow(context, songs),
                    icon: const Icon(Icons.save_alt_rounded,
                        color: Gold.c400, size: 16),
                    label: Text('Export',
                        style: TextStyle(color: Gold.c400, fontSize: 12.5)),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }

  void _queued(BuildContext context, PlayerController c, Track t) {
    c.addTrackToQueue(t);
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Added to the queue')));
  }
}

/// The manual "Save offline" toggle, compact, on the playlist card header — the
/// download control Spotify puts on a playlist, so it's found without expanding.
/// Three states: download (tap to save) / saving (spinner) / done (green check,
/// tap to remove). For a not-yet-loaded stub it loads the songs first, then
/// downloads. Separate from the automatic auto-cache and from Export.
class _OfflineTrailing extends StatelessWidget {
  const _OfflineTrailing({required this.list});
  final SavedList list;

  Future<void> _save(BuildContext context, PlayerController c) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!c.online) {
      messenger.showSnackBar(const SnackBar(
          content: Text("You're offline — connect to download.")));
      return;
    }
    var songs = list.tracks;
    if (songs.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Loading its songs…')));
      await c.ensureListTracks(list);
      songs = c.savedLists
          .firstWhere((e) => e.id == list.id, orElse: () => list)
          .tracks;
    }
    if (songs.isEmpty) {
      messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't load its songs to download.")));
      return;
    }
    c.downloadListOffline(list.id, songs);
    messenger.showSnackBar(const SnackBar(content: Text('Downloading for offline…')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final mgr = c.downloads;
    final saving = mgr != null && mgr.forOffline && mgr.listId == list.id && mgr.active;

    if (saving) {
      // A determinate ring showing how much of the playlist is backed up, with
      // the song count under it — not just an endless spinner. Tap to open the
      // per-song list (each song's own download %).
      //
      // ListenableBuilder on the manager: per-song progress fires mgr.notify(),
      // NOT the controller, so without listening here the ring/count sat frozen
      // at 0 the whole download — "saving but the count doesn't move".
      return InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => showDownloadsList(context, mgr),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: ListenableBuilder(
            listenable: mgr,
            builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Gold.c400,
                    backgroundColor: AppInk.c600,
                    value: mgr.overallProgress),
              ),
              const SizedBox(height: 3),
              Text('${mgr.doneCount}/${mgr.items.length}',
                  style: TextStyle(color: Cream.c400, fontSize: 9)),
            ],
          ),
          ),
        ),
      );
    }
    if (c.isListFullyOffline(list)) {
      return IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: 'Downloaded — tap to remove',
        icon: const Icon(Icons.download_done_rounded,
            color: Color(0xFF34D399), size: 22),
        onPressed: () async {
          await c.removeListDownload(list.id, list.tracks);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Removed from downloads')));
          }
        },
      );
    }
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: 'Save offline',
      icon: const Icon(Icons.download_for_offline_outlined,
          color: Gold.c400, size: 22),
      onPressed: () => _save(context, c),
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow(
      {required this.track,
      required this.index,
      required this.onPlay,
      required this.onQueue,
      this.onRemove,
      this.active = false});
  final Track track;
  final int index;
  final VoidCallback onPlay;
  final VoidCallback onQueue;
  final VoidCallback? onRemove;

  /// The song currently playing from this list — highlighted, with a play glyph
  /// where the track number would be.
  final bool active;

  @override
  Widget build(BuildContext context) {
    // This song's OWN cover only — NOT track.thumbnail, which falls back to the
    // playlist's collage for an unresolved import, so every row showed the same
    // playlist picture. Its own art, or its video's; else a neutral placeholder
    // until it resolves.
    final art = (track.artUrl != null && track.artUrl!.isNotEmpty)
        ? track.artUrl!
        : (track.videoId != null && track.videoId!.isNotEmpty
            ? 'https://i.ytimg.com/vi/${track.videoId}/mqdefault.jpg'
            : null);
    return InkWell(
      onTap: onPlay,
      child: Container(
        color: active ? Gold.c400.withValues(alpha: 0.10) : null,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: active
                  ? const Icon(Icons.equalizer_rounded, color: Gold.c400, size: 15)
                  : Text('${index + 1}',
                      style: TextStyle(color: Cream.c600, fontSize: 12)),
            ),
            const SizedBox(width: 8),
            // Per-song cover — small and disk-cached, capped in memory so a long
            // list stays light on low-end devices.
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 36,
                height: 36,
                child: art == null
                    ? Container(
                        color: AppInk.c600,
                        child: const Icon(Icons.music_note_rounded,
                            color: Cream.c600, size: 16))
                    : CachedNetworkImage(
                        imageUrl: art,
                        fit: BoxFit.cover,
                        memCacheWidth: 96,
                        fadeInDuration: Duration.zero,
                        placeholder: (_, __) => Container(color: AppInk.c600),
                        errorWidget: (_, __, ___) => Container(
                            color: AppInk.c600,
                            child: const Icon(Icons.music_note_rounded,
                                color: Cream.c600, size: 16)),
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? Gold.c400 : Cream.c200,
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
            ),
            _SongMenu(track: track, onQueue: onQueue, onRemove: onRemove),
          ],
        ),
      ),
    );
  }
}

/// The per-song "…" menu — a Spotify-style bottom sheet, not a dropdown: it sits
/// on the app's dark surface, opens from the bottom, and (being modal) closes on
/// a tap-away or a scroll of the page behind it. Actions: add to queue,
/// like/unlike, add to a playlist, and (own lists only) remove.
class _SongMenu extends StatelessWidget {
  const _SongMenu({required this.track, required this.onQueue, this.onRemove});
  final Track track;
  final VoidCallback onQueue;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'More',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.more_vert_rounded, color: Cream.c400, size: 20),
      onPressed: () => _open(context),
    );
  }

  void _open(BuildContext context) {
    final c = context.read<PlayerController>();
    final messenger = ScaffoldMessenger.of(context);
    final liked = c.isSongLiked(track.videoId);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: track.thumbnail.isEmpty
                            ? const _GeneratedCover(label: '')
                            : CachedNetworkImage(
                                imageUrl: track.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 128,
                                errorWidget: (_, __, ___) =>
                                    const _GeneratedCover(label: '')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                          if (track.artist != null)
                            Text(track.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Cream.c400, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10, height: 1),
              _row(sheetCtx, Icons.queue_music_rounded, 'Add to queue', () => onQueue()),
              _row(
                  sheetCtx,
                  liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  liked ? 'Remove from liked' : 'Add to liked', () {
                c.toggleLike(track);
                messenger.showSnackBar(SnackBar(
                    content: Text(liked ? 'Removed from liked' : 'Added to liked')));
              }, tint: liked ? Gold.c400 : null),
              _row(sheetCtx, Icons.playlist_add_rounded, 'Add to a playlist',
                  () => showAddToPlaylist(context, track)),
              // Save offline — pin the song in the cache so it plays with no
              // connection (the same save a playlist card offers), or note it's
              // already there.
              if (c.isSongCached(track.videoId))
                _row(sheetCtx, Icons.download_done_rounded, 'Saved offline', () {
                  messenger.showSnackBar(const SnackBar(
                      content: Text('Already saved for offline.')));
                }, tint: const Color(0xFF34D399))
              else
                _row(sheetCtx, Icons.download_for_offline_outlined, 'Save offline',
                    () {
                  if (!c.online) {
                    messenger.showSnackBar(const SnackBar(
                        content: Text('Connect once to save this offline.')));
                    return;
                  }
                  final mgr = c.downloadSongOffline(track);
                  showDownloadsList(context, mgr);
                }),
              // Download — export the audio file to the device (the share sheet),
              // a separate thing from the in-app offline save above.
              _row(sheetCtx, Icons.file_download_outlined, 'Download to device',
                  () => downloadFlow(context, [track])),
              if (onRemove != null)
                _row(sheetCtx, Icons.remove_circle_outline_rounded,
                    'Remove from this playlist', () => onRemove!()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext sheetCtx, IconData icon, String label, VoidCallback onTap,
          {Color? tint}) =>
      InkWell(
        onTap: () {
          Navigator.of(sheetCtx).pop();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          child: Row(
            children: [
              Icon(icon, color: tint ?? Cream.c200, size: 21),
              const SizedBox(width: 16),
              Text(label,
                  style: TextStyle(color: tint ?? Cream.c50, fontSize: 14.5)),
            ],
          ),
        ),
      );
}

class _Thumb extends StatelessWidget {
  const _Thumb({this.url, this.label = ''});
  final String? url;
  final String label;

  @override
  Widget build(BuildContext context) {
    final fallback = _GeneratedCover(label: label);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 42,
        height: 42,
        child: (url == null || url!.isEmpty)
            ? fallback
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                memCacheWidth: 128, // 42px slot; disk-cached, no re-download
                fadeInDuration: Duration.zero,
                placeholder: (_, __) => fallback,
                errorWidget: (_, __, ___) => fallback),
      ),
    );
  }
}

/// A live clock — big serif time and a date line, from the listener's own
/// device, the way the website's top bar reads. Ticks to the minute.
class Clock extends StatefulWidget {
  const Clock({super.key});
  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> with WidgetsBindingObserver, ForegroundTicker {
  DateTime _now = DateTime.now();

  @override
  Duration get tickEvery => const Duration(seconds: 20);
  @override
  void onForegroundTick() {
    if (mounted) setState(() => _now = DateTime.now());
  }

  @override
  void initState() {
    super.initState();
    startTicker();
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _months = [
    'JANUARY', 'FEBRUARY', 'MARCH', 'APRIL', 'MAY', 'JUNE',
    'JULY', 'AUGUST', 'SEPTEMBER', 'OCTOBER', 'NOVEMBER', 'DECEMBER',
  ];

  @override
  Widget build(BuildContext context) {
    final h24 = _now.hour;
    final h = h24 % 12 == 0 ? 12 : h24 % 12;
    final m = _now.minute.toString().padLeft(2, '0');
    final ampm = h24 < 12 ? 'am' : 'pm';
    final date =
        '${_days[_now.weekday - 1]} · ${_now.day} ${_months[_now.month - 1]}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: '$h:$m',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 38, fontFamily: 'Montserrat', fontWeight: FontWeight.w500, height: 1),
              ),
              TextSpan(
                text: ' $ampm',
                style: TextStyle(
                    color: Cream.c400, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w500, height: 1),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(date,
            style: TextStyle(
                color: Gold.c400.withValues(alpha: 0.85),
                fontSize: 10.5,
                letterSpacing: 2)),
      ],
    );
  }
}

/// The greeting from your own clock — reused in the home header.
class GreetingLine extends StatefulWidget {
  const GreetingLine({super.key});
  @override
  State<GreetingLine> createState() => _GreetingLineState();
}

class _GreetingLineState extends State<GreetingLine>
    with WidgetsBindingObserver, ForegroundTicker {
  late Greeting _g;

  @override
  Duration get tickEvery => const Duration(minutes: 1);
  // Re-read every minute so an evening turning to night, or midnight passing,
  // does not leave yesterday's greeting up.
  @override
  void onForegroundTick() => _read();

  @override
  void initState() {
    super.initState();
    _read();
    startTicker();
  }

  void _read() {
    final now = DateTime.now();
    setState(() => _g = greetingFor(now, now.hour));
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_g.hello,
            style: const TextStyle(
                color: Cream.c50, fontSize: 21, fontFamily: 'Montserrat', fontWeight: FontWeight.w500)),
        const SizedBox(height: 4),
        Text(_g.line,
            style: const TextStyle(color: Cream.c400, fontSize: 12.5, height: 1.4)),
      ],
    );
  }
}

class _QuoteLine extends StatefulWidget {
  const _QuoteLine();
  @override
  State<_QuoteLine> createState() => _QuoteLineState();
}

class _QuoteLineState extends State<_QuoteLine>
    with WidgetsBindingObserver, ForegroundTicker {
  int _at = 0;
  int _roll = 3; // seeds the first shuffle without Math.random at construction

  @override
  Duration get tickEvery => const Duration(seconds: 9);
  @override
  void onForegroundTick() => _shuffle();

  @override
  void initState() {
    super.initState();
    _at = DateTime.now().second % quotes.length;
    startTicker();
  }

  void _shuffle() {
    _roll = (_roll * 7 + 3) % (quotes.length - 1); // cheap changing index
    setState(() => _at = nextQuote(_at, _roll));
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = quotes[_at];
    return GestureDetector(
      onTap: _shuffle,
      child: Column(
        children: [
          Text(
            q.text,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Cream.c200,
                fontSize: 15,
                height: q.hi ? 1.8 : 1.5,
                fontFamily: 'Montserrat', fontWeight: FontWeight.w600),
          ),
          if (q.who != null) ...[
            const SizedBox(height: 6),
            Text('— ${q.who}',
                style: const TextStyle(color: Cream.c600, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

class _Stations extends StatefulWidget {
  const _Stations();
  @override
  State<_Stations> createState() => _StationsState();
}

class _StationsState extends State<_Stations> {
  late final Future<List<Station>> _future = StationsService().fetch();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Station>>(
      future: _future,
      builder: (context, snap) {
        final stations = snap.data ?? const <Station>[];
        if (stations.isEmpty) return const SizedBox.shrink();
        final c = context.read<PlayerController>();
        return Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Start with one of these',
                  style: TextStyle(color: Cream.c600, fontSize: 12)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in stations)
                    GestureDetector(
                      onTap: () {
                        if (blockedOffline(context,
                            'Stations load fresh from the internet — connect to play one.')) {
                          return;
                        }
                        c.open(s.list);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppInk.c700,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(s.title,
                                style: const TextStyle(
                                    color: Cream.c50, fontSize: 13)),
                            if (s.subtitle != null)
                              Text(s.subtitle!,
                                  style: const TextStyle(
                                      color: Cream.c400, fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
