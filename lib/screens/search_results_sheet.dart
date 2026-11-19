import 'dart:async' show unawaited;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/ads.dart';

import '../models/track.dart';
import '../nav.dart';
import '../services/jiosaavn.dart' show SaavnList;
import '../services/own_lists.dart' show sameSong;
import '../services/song_index.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/artist_row.dart' show ArtistAvatar;
import '../widgets/song_menu.dart';
import 'artist_screen.dart';
import 'player_screen.dart';
import 'playlist_detail_screen.dart';
import '../widgets/blocked_block.dart';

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

class _SearchResultsSheet extends StatelessWidget {
  const _SearchResultsSheet({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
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
                child: Text('Results for “$query”',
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
          // One scrollable region for everything below the header — see the body.
          Flexible(
            child: SingleChildScrollView(
              // The sheet's rows pop the sheet before opening the player.
              child: SearchResultsBody(
                  query: query, onBeforePlay: () => Navigator.of(context).pop()),
            ),
          ),
        ],
      ),
    );
  }
}

/// The live search results — artist chips, your matching library songs, then
/// the catalogue hits — with NO chrome and NO scroll view of its own, so it can
/// sit inside the sheet (above) OR inline in the Search tab as you type. Re-runs
/// itself whenever [query] changes; a stale in-flight search can't overwrite a
/// newer one (see the request token). [onBeforePlay] lets the sheet dismiss
/// itself before the player opens; inline callers pass null.
class SearchResultsBody extends StatefulWidget {
  const SearchResultsBody({super.key, required this.query, this.onBeforePlay});
  final String query;
  final VoidCallback? onBeforePlay;

  @override
  State<SearchResultsBody> createState() => _SearchResultsBodyState();
}

class _SearchResultsBodyState extends State<SearchResultsBody> {
  List<Track>? _results;
  List<IndexedSong> _library = const [];
  List<SaavnList> _lists = const [];
  String? _openingList; // URL of the album/playlist card being saved+opened
  int _token = 0; // guards against an older, slower search finishing last

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void didUpdateWidget(covariant SearchResultsBody old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _run(); // live: the box text changed
  }

  Future<void> _run() async {
    final query = widget.query.trim();
    final token = ++_token;
    if (query.isEmpty) {
      setState(() {
        _results = const [];
        _library = const [];
        _lists = const [];
      });
      return;
    }
    // Reset to the loading state for the new query.
    setState(() {
      _results = null;
      _library = const [];
      _lists = const [];
    });
    final c = context.read<PlayerController>();
    // Albums & playlists ("dhurandhar songs" → the film's album), alongside the
    // songs. Its own call, landing whenever it lands — the songs never wait on it.
    unawaited(c.searchJioSaavnLists(query).then((lists) {
      if (mounted && token == _token) setState(() => _lists = lists);
    }));
    // Your own songs first — a local, instant lookup — so history/library
    // matches appear at once, the way Spotify shows your library above the
    // catalogue. The global search fills in beneath.
    final lib = await c.searchSongs(query);
    if (!mounted || token != _token) return; // superseded by a newer keystroke
    setState(() => _library = lib);
    // Kick off BOTH at once. JioSaavn is a single fast JSON call and usually
    // returns first, so results show quickly (the YouTube scrape was the slow
    // part people reported). Fall back to YouTube only when JioSaavn has nothing
    // — starting them together means that fallback adds no extra wait.
    final saavnF = c.searchJioSaavn(query);
    final ytF = c.searchYouTube(query);
    final saavn = await saavnF;
    if (!mounted || token != _token) return;
    // Well covered by JioSaavn (the common Indian path) — show at once, unchanged.
    if (saavn.length >= 4) {
      setState(() => _results = saavn);
      return;
    }
    // Sparse: JioSaavn's India-heavy catalogue often has only a loose match (or
    // nothing) for an international / less-famous song, and the old code then
    // DISCARDED the parallel YouTube results whenever Saavn had ANY hit — so that
    // song could never be tapped. Show what Saavn has now, then merge the YouTube
    // hits beneath (deduped) so any artist's song is offered and playable.
    if (saavn.isNotEmpty) setState(() => _results = saavn);
    final yt = await ytF;
    if (!mounted || token != _token) return;
    if (saavn.isEmpty) {
      setState(() => _results = yt);
      return;
    }
    final merged = [...saavn];
    for (final t in yt) {
      if (!merged.any((s) => sameSong(s, t))) merged.add(t);
    }
    setState(() => _results = merged);
  }

  /// Acting on a result — playing a song, opening an album or artist, saving a
  /// list — makes the words that found it a recent search, the same as leaving
  /// the tab with them in the box does. Otherwise a search that led straight to
  /// a song never reached the history (the box was cleared or the tab reset
  /// before it could be committed). A pasted link is not a search term.
  void _used() {
    final c = context.read<PlayerController>();
    final q = widget.query.trim();
    if (q.isEmpty || c.looksLikeLink(q)) return;
    unawaited(c.searchHistory.add(q));
  }

  void _play(Track t) {
    _used();
    final c = context.read<PlayerController>();
    final nav = Navigator.of(context);
    // Playing a result dismisses the keyboard — and previouslyFocusedChild so the
    // search field isn't restored (reopening the keyboard) when the player closes.
    FocusManager.instance.primaryFocus
        ?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    widget.onBeforePlay?.call(); // the sheet dismisses itself; inline is a no-op
    pushOnceNav(nav, PlayerScreen.route());
    c.playSearchResult(t);
  }

  /// Open an album/playlist hit the way a library entry opens: SAVE it to the
  /// library (resolved like a pasted JioSaavn link), then show its detail screen
  /// — the songs, ready to play from there. A one-song "album" can't be a list,
  /// so it plays directly instead.
  Future<void> _openList(SaavnList l) async {
    if (_openingList != null) return;
    _used();
    final c = context.read<PlayerController>();
    FocusManager.instance.primaryFocus
        ?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    setState(() => _openingList = l.url);
    // Opening is browsing, not choosing: keep it like any opened list, but
    // leave the pin to the listener (the save button, or the heart). See saveLink.
    final err = await c.saveLink(l.url, titleHint: l.title);
    if (!mounted) return;
    setState(() => _openingList = null);
    final saved = c.savedLists.where((e) => e.id == l.url.trim()).firstOrNull;
    if (err == null && saved != null) {
      pushOnce(context, PlaylistDetailScreen.route(saved));
      return;
    }
    if (err != null && err.startsWith('That has only one song')) {
      widget.onBeforePlay?.call();
      return c.open(l.url, titleHint: l.title);
    }
    rootMessenger.showSnackBar(SnackBar(content: Text(err ?? 'Could not open that.')));
  }

  /// Keep an album/playlist without playing it.
  Future<void> _saveList(SaavnList l) async {
    _used();
    // The listener choosing to keep it — that one pins it to the top.
    final err = await context
        .read<PlayerController>()
        .saveLink(l.url, titleHint: l.title, pin: true);
    rootMessenger.showSnackBar(
        SnackBar(content: Text(err ?? 'Saved “${l.title}” to your library.')));
  }

  void _playIndexed(IndexedSong s) {
    _used();
    final c = context.read<PlayerController>();
    final nav = Navigator.of(context);
    FocusManager.instance.primaryFocus
        ?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    widget.onBeforePlay?.call();
    pushOnceNav(nav, PlayerScreen.route());
    c.openIndexed(s);
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Spotify-style: the artists present in the results as circular
        // chips, above the songs. Tapping one opens that artist's songs.
        if (results != null && results.isNotEmpty)
          _ArtistChips(
              results: results,
              onBeforeOpen: () {
                _used();
                widget.onBeforePlay?.call();
              }),
        // Albums & playlists the words match — a film's soundtrack, an editorial
        // list — as cards: tap plays (and saves) the whole list; the bookmark
        // saves it for later.
        if (_lists.isNotEmpty)
          _ListsStrip(
              lists: _lists, busy: _openingList, onOpen: _openList, onSave: _saveList),
        // Your own songs (history / opened playlists) that match — shown
        // first, like Spotify surfaces your library above the catalogue.
        if (_library.isNotEmpty)
          _LibrarySection(
            songs: _library,
            onPlay: _playIndexed,
            dividerBelow: results != null && results.isNotEmpty,
          ),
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
        // Nothing found — but only when the library came up empty too.
        else if (results.isEmpty && _library.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text('Nothing found. Try different words.',
                  style: TextStyle(color: Cream.c600, fontSize: 13)),
            ),
          )
        else if (results.isNotEmpty)
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: results.length,
            // The sponsored row, when an admin has turned it on for Search:
            // AdListCard draws nothing between the Nth rows, so with the
            // format off this list is exactly the list it always was.
            itemBuilder: (_, i) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ResultRow(track: results[i], onTap: () => _play(results[i])),
                AdListCard(screen: 'search', row: i),
              ],
            ),
          ),
      ],
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return BlockedBlock(
      track: track,
      onAllowed: onTap,
      child: InkWell(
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
            const SizedBox(width: 4),
            // Every action a song has, right here on a search hit — add to
            // queue, like, add to a playlist, save offline, share — so a
            // catalogue result behaves like a song anywhere else.
            SongMenu(track: track),
          ],
        ),
      ),
    ));
  }
}

/// The listener's OWN songs (from history / opened playlists) that match the
/// query — Spotify shows your library above the catalogue. A "From your library"
/// header and up to a few rows; tapping one plays it. Reuses the local song
/// index (searchSongs), so it's instant and works offline.
class _LibrarySection extends StatelessWidget {
  const _LibrarySection(
      {required this.songs, required this.onPlay, this.dividerBelow = true});
  final List<IndexedSong> songs;
  final void Function(IndexedSong) onPlay;
  // Only draw the separator when catalogue results follow — otherwise a
  // library-only match ended with a divider under nothing.
  final bool dividerBelow;

  @override
  Widget build(BuildContext context) {
    final shown = songs.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2, bottom: 6, left: 4),
          child: Text('From your library',
              style: TextStyle(
                  color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w700)),
        ),
        for (final s in shown)
          // THE SAME GATE THE CATALOGUE ROWS GET. These rows were the one list
          // in the app that drew a blocked song as if it were any other: the
          // search found it in your own history, so it looked playable, and
          // tapping it dropped you on a player that refused — reported as
          // "searching a blocked song does not show it blocked".
          BlockedBlock(
            track: Track(
              videoId: s.videoId,
              title: s.title,
              artist: s.artist,
            ),
            onAllowed: () => onPlay(s),
            child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onPlay(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: s.videoId != null
                          ? CachedNetworkImage(
                              imageUrl: 'https://i.ytimg.com/vi/${s.videoId}/mqdefault.jpg',
                              fit: BoxFit.cover,
                              memCacheWidth: 144,
                              fadeInDuration: Duration.zero,
                              placeholder: (_, __) => Container(color: AppInk.c600),
                              errorWidget: (_, __, ___) => Container(
                                  color: AppInk.c600,
                                  child: const Icon(Icons.music_note_rounded,
                                      color: Cream.c600, size: 18)),
                            )
                          : Container(
                              color: AppInk.c600,
                              child: const Icon(Icons.music_note_rounded,
                                  color: Cream.c600, size: 18)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Cream.c50, fontSize: 13.5)),
                        Text(
                          ['Song', s.artist, s.listTitle]
                              .where((e) => e != null && e.isNotEmpty)
                              .join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Cream.c600, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  // The full song menu on a library hit too — add to queue,
                  // like, add to a playlist, save offline, share — so an app-song
                  // result behaves like a song anywhere else.
                  SongMenu(
                      track: Track(
                          title: s.title, artist: s.artist, videoId: s.videoId)),
                ],
              ),
            ),
          ),
          ),
        if (dividerBelow) const Divider(color: Colors.white10, height: 22),
      ],
    );
  }
}

/// The artists found in the song results, as circular chips — Spotify shows
/// these above the songs when you search. Derived from the results (distinct
/// artists, first-seen order), each with one of that artist's covers. Tapping
/// closes the sheet and opens the artist's songs.
class _ArtistChips extends StatelessWidget {
  const _ArtistChips({required this.results, this.onBeforeOpen});
  final List<Track> results;
  /// Dismiss the search sheet before opening the artist (sheet case). Null when
  /// the search is inline in the Search tab — then there's nothing to pop, and
  /// popping would drop the shell / kill the artist screen's back button.
  final VoidCallback? onBeforeOpen;

  List<({String name, String? art})> _artists() {
    final seen = <String>{};
    final out = <({String name, String? art})>[];
    for (final t in results) {
      // Split a joined credit ("Sachin-Jigar, Arijit Singh") into its individual
      // artists, so each shows as its own chip — tapping "Arijit Singh" opens
      // HIS feed (which already includes his collabs and features), not the
      // combined act. A plain single name comes back as one entry unchanged.
      for (final name in artistNames(t.artist)) {
        if (seen.add(name.toLowerCase())) out.add((name: name, art: t.thumbnail));
        if (out.length >= 8) return out;
      }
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
                  onBeforeOpen?.call(); // pop the sheet (sheet case only)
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

/// Album / playlist cards for a search, in a horizontal strip above the songs.
class _ListsStrip extends StatelessWidget {
  const _ListsStrip(
      {required this.lists, required this.busy, required this.onOpen, required this.onSave});
  final List<SaavnList> lists;
  /// URL of the card being opened — shows a spinner over its cover.
  final String? busy;
  final void Function(SaavnList) onOpen;
  final void Function(SaavnList) onSave;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2, bottom: 8, left: 4),
          child: Text('Albums & playlists',
              style: TextStyle(
                  color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          height: 186,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: lists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, i) {
              final l = lists[i];
              return SizedBox(
                width: 124,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpen(l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: 124,
                              height: 124,
                              child: l.image == null
                                  ? Container(
                                      color: AppInk.c600,
                                      child: const Icon(Icons.album_rounded,
                                          color: Cream.c600, size: 32))
                                  : CachedNetworkImage(
                                      imageUrl: l.image!,
                                      fit: BoxFit.cover,
                                      memCacheWidth: 372,
                                      fadeInDuration: Duration.zero,
                                      placeholder: (_, __) => Container(color: AppInk.c600),
                                      errorWidget: (_, __, ___) =>
                                          Container(color: AppInk.c600)),
                            ),
                          ),
                          if (l.url == busy)
                            const Positioned.fill(
                              child: ColoredBox(
                                color: Colors.black54,
                                child: Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Cream.c50),
                                  ),
                                ),
                              ),
                            ),
                          // Save for later — without playing it now.
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Material(
                              color: Colors.black54,
                              shape: const CircleBorder(),
                              child: IconButton(
                                tooltip: 'Save to library',
                                visualDensity: VisualDensity.compact,
                                iconSize: 18,
                                icon: const Icon(Icons.bookmark_add_outlined, color: Cream.c50),
                                onPressed: () => onSave(l),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(l.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Cream.c50, fontSize: 12.5, height: 1.2)),
                      Text(
                          l.subtitle == null ? l.kind : '${l.kind} · ${l.subtitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Cream.c600, fontSize: 11)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}
