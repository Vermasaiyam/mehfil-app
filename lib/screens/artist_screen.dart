import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../nav.dart';
import '../services/own_lists.dart' show sameSong;
import '../state/player_controller.dart';
import 'playlist_share_sheet.dart' show showArtistShareSheet;
import 'queue_sheet.dart';
import '../theme.dart';
import '../widgets/artwork.dart';
import '../widgets/artist_row.dart' show ArtistAvatar;
import '../widgets/blocked_block.dart';
import '../widgets/song_menu.dart';
import 'main_shell.dart' show MiniBar;

/// An artist's songs, Spotify-style: a circular header, Play + Shuffle, then the
/// songs fetched live from JioSaavn by the artist's name. Opened from an artist
/// circle on the home or search screens.
class ArtistScreen extends StatefulWidget {
  const ArtistScreen({super.key, required this.name});
  final String name;

  static Route<void> route(String name) => MaterialPageRoute(
        settings: RouteSettings(name: 'artist:$name'),
        builder: (_) => ArtistScreen(name: name),
      );

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  final _scroll = ScrollController();
  final List<Track> _all = []; // accumulated across pages
  final Set<String> _seen = {}; // songTitleKey — dedupe across pages
  List<Track>? _tracks; // null while the FIRST load is in flight
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 0;
  int _req = 0; // bumped by _load; a stale _loadMore checks this and bails

  // Search-within-artist: filter THIS artist's own catalogue by the query. On
  // opening the box the whole catalogue is paged in (bounded), so the search is
  // global across the artist's songs — and, because it's the artist's catalogue,
  // it never returns other artists' songs.
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _searchQuery = '';
  // Songs by this artist that are on YouTube but not JioSaavn — fetched on search
  // and filtered to ones the artist is actually named in, so the result set isn't
  // limited to JioSaavn's (Indian-heavy) catalogue.
  List<Track> _ytResults = [];
  Timer? _ytDebounce;
  int _ytReq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _ytDebounce?.cancel();
    super.dispose();
  }

  /// The songs to show: the whole catalogue, or those matching the query — the
  /// artist's JioSaavn catalogue filtered, PLUS any YouTube-only matches (deduped
  /// by title). Always this artist's songs, never other artists'.
  List<Track> get _visible {
    final all = _tracks ?? const <Track>[];
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return all;
    final out = <Track>[];
    final seen = <String>{};
    for (final t in [
      ...all.where((t) =>
          t.title.toLowerCase().contains(q) || (t.artist ?? '').toLowerCase().contains(q)),
      ..._ytResults,
    ]) {
      final k = songTitleKey(t.title);
      if (k.isEmpty || !seen.add(k)) continue;
      out.add(t);
    }
    return out;
  }

  /// True while the catalogue is still paging in for a search (so a not-yet-found
  /// deep cut shows a spinner rather than "no match").
  bool get _searchBusy => _searchQuery.trim().isNotEmpty && _hasMore;

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchCtrl.clear();
        _searchQuery = '';
        _ytResults = [];
        _ytDebounce?.cancel();
      }
    });
    if (_searching) {
      _searchFocus.requestFocus();
      unawaited(_loadAll()); // page in the whole catalogue so the search is global
    }
  }

  /// Set the query and debounce a YouTube search for this artist's songs that
  /// aren't on JioSaavn — kept to results the artist is actually named in.
  void _onQueryChanged(String v) {
    setState(() => _searchQuery = v);
    _ytDebounce?.cancel();
    final q = v.trim();
    if (q.isEmpty) {
      if (_ytResults.isNotEmpty) setState(() => _ytResults = []);
      return;
    }
    _ytDebounce = Timer(const Duration(milliseconds: 400), () => _searchYouTube(q));
  }

  Future<void> _searchYouTube(String q) async {
    final req = ++_ytReq;
    final hits = await context.read<PlayerController>().searchYouTube('${widget.name} $q');
    if (!mounted || req != _ytReq) return;
    // Keep only results the artist is actually named in, so a general YouTube
    // match for the query alone (a different artist) never sneaks in.
    final mine = hits
        .where((t) => titleNamesArtist('${t.title} ${t.artist ?? ''}', widget.name))
        .toList();
    setState(() => _ytResults = mine);
  }

  /// Page through the rest of the artist's catalogue (bounded) so a search sees
  /// every song, not just the first page.
  Future<void> _loadAll() async {
    var guard = 0;
    while (_searching && _hasMore && !_loadingMore && mounted && guard < 15) {
      await _loadMore();
      guard++;
    }
  }

  void _onScroll() {
    // Load the next page as the list nears the bottom (infinite scroll). Paused
    // while searching — _loadAll is paging the whole catalogue in instead.
    if (_searchQuery.trim().isNotEmpty) return;
    if (!_hasMore || _loadingMore || _loading) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  /// Fetch the artist's FIRST page. JioSaavn occasionally returns nothing on a
  /// transient blip (a rate limit / a dropped request), which read as "no songs"
  /// for an artist that clearly has them — so on an empty result while online we
  /// retry ONCE after a short beat before giving up. Pull-to-refresh and the
  /// Retry button re-run this too.
  Future<void> _load() async {
    final req = ++_req; // supersede any in-flight _loadMore
    setState(() {
      _loading = true;
      _loadingMore = false;
      _page = 0;
      _hasMore = true;
      _all.clear();
      _seen.clear();
    });
    final c = context.read<PlayerController>();
    var out = await c.searchArtistSongs(widget.name);
    if (out.isEmpty && c.online) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      out = await c.searchArtistSongs(widget.name);
    }
    if (!mounted || req != _req) return;
    setState(() {
      _addUnique(out);
      _tracks = List.of(_all);
      _hasMore = out.isNotEmpty; // no first page → nothing more to page through
      _loading = false;
    });
    // Remember this artist (with a real cover) so it joins the home artists row.
    unawaited(c.recordArtistView(widget.name, art: _all.isNotEmpty ? _all.first.thumbnail : null));
  }

  /// Fetch the next page and append the songs not already shown. An empty (or
  /// all-duplicate) page means the catalogue is exhausted.
  Future<void> _loadMore() async {
    final req = _req;
    setState(() => _loadingMore = true);
    final c = context.read<PlayerController>();
    final out = await c.searchArtistSongs(widget.name, page: _page + 1);
    if (!mounted || req != _req) return; // a refresh superseded us
    final before = _all.length;
    setState(() {
      _page += 1;
      _addUnique(out);
      _tracks = List.of(_all);
      // Stop when a page brings no NEW song (empty, or all duplicates).
      if (out.isEmpty || _all.length == before) _hasMore = false;
      _loadingMore = false;
    });
  }

  /// Append only songs whose title isn't already shown (cross-page dedupe).
  void _addUnique(List<Track> songs) {
    for (final t in songs) {
      final k = songTitleKey(t.title);
      if (k.isEmpty || !_seen.add(k)) continue;
      _all.add(t);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loaded = _tracks ?? const <Track>[];
    // The songs shown (and played by Play/Shuffle) — filtered while searching.
    final tracks = _visible;
    // Header art: one of the artist's own song covers when we have songs, else a
    // letter monogram (always the artist's, not the filtered result's).
    final headerArt = loaded.isNotEmpty ? loaded.first.thumbnail : null;
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        elevation: 0,
        foregroundColor: Cream.c50,
        title: _searching
            ? TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                autofocus: true,
                style: const TextStyle(color: Cream.c50, fontSize: 16),
                cursorColor: Gold.c400,
                textInputAction: TextInputAction.search,
                onChanged: _onQueryChanged,
                decoration: InputDecoration(
                  hintText: 'Search ${widget.name}…',
                  hintStyle: const TextStyle(color: Cream.c600, fontSize: 16),
                  border: InputBorder.none,
                ),
              )
            : Text(widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search in this artist',
            onPressed: _toggleSearch,
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: Cream.c50),
          ),
          if (!_searching)
            IconButton(
              tooltip: 'Share this artist',
              onPressed: () => showArtistShareSheet(context, widget.name,
                  art: (_tracks ?? const <Track>[]).isNotEmpty ? _tracks!.first.thumbnail : null,
                  songs: _tracks ?? const <Track>[]),
              icon: const Icon(Icons.ios_share_rounded, color: Cream.c50),
            ),
          Consumer<PlayerController>(
            builder: (_, c, __) => IconButton(
              tooltip: 'Up next',
              onPressed: () => openOnce('queue', () => showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    builder: (_) =>
                        ChangeNotifierProvider.value(value: c, child: const QueueSheet()),
                  )),
              icon: const Icon(Icons.queue_music_rounded, color: Gold.c400),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              // Pull down to re-fetch — the fix for a transient "No songs found".
              child: RefreshIndicator(
                onRefresh: _load,
                color: Gold.c400,
                backgroundColor: AppInk.c800,
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    Center(child: ArtistAvatar(name: widget.name, art: headerArt, size: 132)),
                    const SizedBox(height: 14),
                    Center(
                      // A credit can be a whole list of singers; two lines and
                      // then an ellipsis, with the rest on a long-press.
                      child: Tooltip(
                        message: widget.name,
                        child: Text(widget.name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Cream.c50,
                                fontSize: 22,
                                fontFamily: 'Montserrat',
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_loading || (_searchBusy && _visible.isEmpty))
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400)),
                        ),
                      )
                    else if (tracks.isEmpty && _searchQuery.trim().isNotEmpty)
                      // Searching, but nothing loaded matches (more may still be
                      // paging in — _loadRemaining — so a spinner shows below).
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30),
                        child: Text('No songs match “${_searchQuery.trim()}”.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Cream.c600, fontSize: 13)),
                      )
                    else if (tracks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30),
                        child: Column(
                          children: [
                            const Text('No songs found for this artist right now.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Cream.c600, fontSize: 13)),
                            const SizedBox(height: 14),
                            _PillButton(
                              icon: Icons.refresh_rounded,
                              label: 'Retry',
                              filled: false,
                              onTap: _load,
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _PillButton(
                            icon: Icons.play_arrow_rounded,
                            label: 'Play',
                            filled: true,
                            onTap: () => context.read<PlayerController>().playTracks(
                                tracks, title: widget.name),
                          ),
                          const SizedBox(width: 12),
                          _PillButton(
                            icon: Icons.shuffle_rounded,
                            label: 'Shuffle',
                            filled: false,
                            onTap: () {
                              final shuffled = [...tracks]..shuffle();
                              context.read<PlayerController>().playTracks(
                                  shuffled, title: widget.name);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (var i = 0; i < tracks.length; i++)
                        _SongRow(
                          track: tracks[i],
                          onTap: () => context.read<PlayerController>().playTracks(
                              tracks, startIndex: i, title: widget.name),
                        ),
                      // A spinner while the next page loads (infinite scroll).
                      if (_loadingMore)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Gold.c400)),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            Consumer<PlayerController>(
              builder: (_, c, __) => c.tracks.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                      child: MiniBar(controller: c),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton(
      {required this.icon, required this.label, required this.filled, required this.onTap});
  final IconData icon;
  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
        decoration: BoxDecoration(
          color: filled ? Gold.c400 : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          border: filled ? null : Border.all(color: Cream.c400.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: filled ? AppInk.c900 : Cream.c50),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: filled ? AppInk.c900 : Cream.c50,
                    fontSize: 14,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final liked = c.isTrackLiked(track);
    // The song playing right now — highlighted, with a play/pause badge on its
    // art and a gold title, the same "now playing" cue the other song lists use.
    // sameSong (not videoId ==): an artist row may not carry a videoId until it
    // resolves, so match on title+artist too.
    final active = c.current != null && sameSong(c.current!, track);
    return BlockedBlock(
      track: track,
      onAllowed: onTap,
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        color: active ? Colors.white.withValues(alpha: 0.06) : Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            _RowArt(track: track, active: active, playing: c.playing),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: active ? Gold.c400 : Cream.c50,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  if (track.artist != null && track.artist!.isNotEmpty)
                    Text(track.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c400, fontSize: 12)),
                ],
              ),
            ),
            IconButton(
              onPressed: () => c.likeResolving(track),
              tooltip: liked ? 'Unlike' : 'Like',
              visualDensity: VisualDensity.compact,
              icon: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: liked ? Gold.c400 : Cream.c400, size: 20),
            ),
            // Every action on an artist's song too — add to queue, playlist,
            // save offline, share.
            SongMenu(track: track),
          ],
        ),
      ),
      ),
    );
  }
}

/// The artwork with a "now playing" badge (a pause when playing, a play when
/// paused) over it for the active song — the same cue the shared SongTile uses.
class _RowArt extends StatelessWidget {
  const _RowArt({required this.track, required this.active, required this.playing});
  final Track track;
  final bool active;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final art = Artwork(track: track, size: 50, radius: 8);
    if (!active) return art;
    return SizedBox(
      width: 50,
      height: 50,
      child: Stack(
        fit: StackFit.expand,
        children: [
          art,
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              color: Colors.black.withValues(alpha: 0.45),
              child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Gold.c400, size: 24),
            ),
          ),
        ],
      ),
    );
  }
}
