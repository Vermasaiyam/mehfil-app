import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../services/network_quality.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart';
import '../data/taste_genres.dart';
import '../services/daily_mix.dart';
import '../models/track.dart';
import '../services/api_client.dart';
import '../services/audio_handler.dart';
import '../services/debug_log.dart';
import '../services/jiosaavn.dart';
import '../services/library_service.dart';
import '../services/own_lists.dart';
import '../services/lyrics_service.dart';
import '../services/resolver.dart';
import '../services/session_service.dart';
import '../services/recent_artists.dart';
import '../services/search_history.dart';
import '../services/song_index.dart';
import '../services/songs_service.dart';
import '../services/settings_service.dart';
import '../services/taste_profile.dart';
import '../services/play_log.dart';
import '../services/playlist_bundle.dart';
import '../services/insights.dart' show RecTrack, recommendTracks;
import '../services/stats_service.dart';
import '../services/sync_service.dart';
import '../services/voice.dart';
import '../services/market.dart';

/// The bridge between the UI and the audio service.
///
/// It parses whatever the listener pasted (a YouTube link/video/playlist, a
/// Spotify/Apple/JioSaavn/Gaana/Deezer link, or a plain search) into a queue,
/// hands it to the handler, and exposes playback, the library, lyrics and
/// sharing to the widgets.
class PlayerController extends ChangeNotifier {
  PlayerController(this.handler,
      {required this.stats, required this.songs, this.playLog, this.sync}) {
    // Repaint the UI on a *meaningful* playback change — play/pause, buffering,
    // or the track changing. playbackState also fires on every position tick
    // (~5×/s, to keep the lock screen moving); repainting the whole UI that
    // often would drain the battery for a number the seek bar already reads
    // from its own stream, so those ticks are filtered out here.
    handler.playbackState.listen((s) {
      _scheduleSave(); // keeps the resume-position fresh; cheap timer reset
      _maybeRecordHistory();
      final sig = '${s.playing}|${s.processingState}|${s.queueIndex}';
      if (sig != _lastStateSig) {
        _lastStateSig = sig;
        notifyListeners();
      }
    });
    // A song stopped being the current one: write how much of it was actually
    // heard onto its play, so the recommendations can tell a listen from a
    // skip. Fire-and-forget — a lost write costs one event's worth of signal.
    handler.onSongLeft = (track, heardMs, lengthMs) {
      final id = songs.keyFor(track);
      if (id == null) return;
      unawaited(playLog?.noteHeard(id, heardMs, lengthMs).then((_) {
        _taste = null; // the profile has something new to say
      }) ?? Future.value());
    };
    handler.mediaItem.listen((_) {
      // A manually-queued song that's now playing has been consumed — drop it so
      // it isn't re-inserted after the next context change. See _manualQueue.
      final cur = current;
      if (cur != null) _manualQueue.removeWhere((t) => sameSong(t, cur));
      _persistOnSongChange();
      notifyListeners();
    });
    // When a list plays to its end (repeat off), roll on through the saved
    // library — next playlist, then the one after, wrapping to the first.
    handler.onQueueEnd = _onQueueEnd;
    // Offline + current queue unplayable → play the backup of cached songs.
    handler.onOfflineExhausted = playOfflineBackup;
    _connectVoice();
    _bootstrap();
    // Count listening on your own device (the website's stats). One tick a few
    // seconds in counts the song, and the seconds add up while it plays.
    _statsTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _countListening();
      // Also drive history/Mixes off the timer: in Theater the audio engine is
      // paused, so playbackState (which normally triggers _maybeRecordHistory)
      // is quiet — the timer is the one signal that still fires. Idempotent
      // (deduped by song), so the extra call during normal audio is a no-op.
      _maybeRecordHistory();
    });
  }

  final MehfilAudioHandler handler;
  final StatsService stats;
  final SyncService? sync;
  final Resolver _resolver = Resolver();
  final ApiClient _api = ApiClient();
  final LyricsService lyrics = LyricsService();
  final LibraryService _library = LibraryService();
  final Random _rand = Random();
  final SessionService _session = SessionService();
  final SongIndexService songIndex = SongIndexService();
  final SearchHistoryService searchHistory = SearchHistoryService();
  final RecentArtistsService recentArtists = RecentArtistsService();
  final SongsService songs;

  /// Bumped when the recently-opened artists change, so the "Artists for you"
  /// row reloads to include a just-searched artist.
  int _artistsVersion = 0;
  int get artistsVersion => _artistsVersion;

  /// Remember an artist the listener opened (searched / tapped) so it joins the
  /// home artists row. Called by the artist screen once it has a cover.
  Future<void> recordArtistView(String name, {String? art}) async {
    await recentArtists.add(name, art: art);
    _artistsVersion++;
    notifyListeners();
    // Sync to the account so the row follows the listener across devices.
    unawaited(sync?.pushRecentArtists(await recentArtists.all()));
  }

  /// Signal that the recent-artists list changed out-of-band (e.g. merged from
  /// the account on sign-in), so the "Artists for you" row reloads.
  void bumpArtists() {
    _artistsVersion++;
    notifyListeners();
  }

  /// Records each distinct song play for Insights (per-song counts, hours,
  /// sessions). Local-only; never synced. Null in tests that don't need it.
  final PlayLog? playLog;

  /// The account's combined, cross-device play log — warmed once from the sync
  /// service so "On Repeat" reflects ALL your listening (like the stats do), not
  /// just this device's. Merged with the live local log at read time. Empty for
  /// a guest, or until the first warm resolves.
  List<PlayEvent> _recEvents = const [];

  /// What the listener actually likes, worked out from the play log (see
  /// [TasteProfile]). Null means "needs rebuilding" — cleared whenever a song
  /// is heard out, liked, or the cross-device log is refreshed, so a shelf
  /// never reads a profile that predates this session's listening.
  TasteProfile? _taste;

  /// Bumped whenever the recommendation source changes (a warm resolved), so a
  /// FutureBuilder on [recommended] knows to recompute rather than hold its
  /// first, possibly-empty result. Cheap to watch via context.select.
  int _recVersion = 0;
  int get recVersion => _recVersion;

  /// The last song written to the play log, so a 3-minute play (counted every
  /// 15s) records ONE event, not twelve.
  String? _lastLoggedPlay;
  Timer? _saveTimer;
  Timer? _statsTimer;

  /// Coalesces library edits into ONE account push. Liking ten songs or
  /// renaming three lists in a burst used to fire ten read-merge-writes at
  /// Firestore; now a short quiet period collapses them into a single push,
  /// which keeps a busy user well inside the free tier. The change is saved
  /// LOCALLY first (every mutation does), so a kill before the flush loses
  /// nothing — it rides up on the next launch/background push.
  Timer? _syncDebounce;

  /// Push to the account after [_syncQuiet] of no further edits.
  static const _syncQuiet = Duration(seconds: 8);

  void _scheduleSync() {
    _syncDebounce?.cancel();
    _syncDebounce = Timer(_syncQuiet, () {
      // Songs (history + liked) ride along too — they were only pushed on
      // sign-in/out, manual Sync-all, or the daily 3am pass, so a like made and
      // never re-synced lagged up to a day (or was lost if data was cleared
      // first). Both are fingerprint-guarded, so an unchanged side is a no-op.
      unawaited(sync?.pushEverything());
      unawaited(sync?.pushSongs());
    });
  }
  /// The last meaningful playback signature (playing|state|index) — used to skip
  /// UI repaints on pure position ticks. See the playbackState listener.
  String _lastStateSig = '';

  /// Listening seconds counted since this device's slot last went up. Every
  /// [_pushEvery] of play the slot (and history/likes) is pushed, so a long
  /// session — or a phone about to be wiped — is never more than half an hour
  /// behind the account. Both pushers skip themselves when nothing changed.
  int _sinceStatsPush = 0;
  static const _pushEvery = 30 * 60;

  void _countListening() {
    if (!_audible) return;
    stats.addSeconds(15);
    _sinceStatsPush += 15;
    if (_sinceStatsPush >= _pushEvery) {
      _sinceStatsPush = 0;
      unawaited(sync?.pushDeviceStats());
      unawaited(sync?.pushSongs());
    }
    final t = current;
    final id = t?.videoId;
    if (id != null) {
      stats.addSong(id); // dedups by last-counted song
      // Log one play event per distinct song as it becomes what's playing —
      // the raw data Insights needs for play counts, hours and sessions.
      if (id != _lastLoggedPlay) {
        _lastLoggedPlay = id;
        playLog?.record(id, t!.title, t.artist);
      }
    }
  }

  /// Push what's on this device up to the account (throttled inside). Called on
  /// the app going to background — the one write per session, like the website.
  /// Flushes any pending debounced edit immediately, so nothing waits behind the
  /// quiet timer when the app is leaving the foreground.
  Future<void> pushToAccount() async {
    // Flush the resume-session NOW, not on the 3s debounce — if the OS kills the
    // process during a long background before that timer fires, restoreIfLost has
    // nothing to restore and the app reopens to "nothing playing".
    _saveTimer?.cancel();
    await _persistSession();
    _syncDebounce?.cancel();
    await sync?.pushEverything();
    // Likes/history and this device's listening (+ play log) also flush on the
    // way to the background — not just playlists — so a session's likes and
    // stats reach the account without waiting for the daily sync. Both skip
    // themselves when nothing changed.
    await sync?.pushSongs();
    await sync?.pushDeviceStats();
  }

  /// Reload the on-device library + liked cache into the UI — used after a sync
  /// pull rewrites them from the account.
  Future<void> reloadLibrary() async {
    await _loadLibrary();
    await _loadLikedCache();
  }

  /// The "Sync all to profile" button. Returns how many writes were made — 0
  /// when already 100% synced — or -1 when not signed in.
  Future<int> syncNow() async {
    final n = await (sync?.syncNow() ?? Future.value(-1));
    await reloadLibrary();
    return n;
  }

  bool loading = false;
  String? error;

  /// Clear a stale "nothing found" / open error — a plain text search doesn't go
  /// through open() (which clears it), so it would otherwise linger under the bar.
  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  /// What the current queue was opened from, for saving and sharing.
  String? _sourceInput;
  String _listTitle = '';

  /// Songs the listener explicitly added via "Add to queue" that haven't played
  /// yet — a Spotify-style manual queue. They play right after the current song,
  /// and (unlike the source list) SURVIVE a new context: playing a searched song
  /// or opening another playlist re-inserts them right after the new song, so a
  /// prepared queue is never lost. Cleared per-song as each is reached.
  final List<Track> _manualQueue = [];

  /// Re-insert the still-pending manual queue right after the current song —
  /// called after a new context replaces the queue, so an "Add to queue" list
  /// keeps following whatever plays.
  void _reapplyManualQueue() {
    if (_manualQueue.isEmpty) return;
    handler.insertNext(List.of(_manualQueue));
  }

  List<Track> get tracks => handler.tracks;
  int get currentIndex => handler.currentIndex;
  Track? get current => handler.current;
  /// What the current queue was opened from — the saved-list id / source, used
  /// to mark the running playlist as active in the home and library lists.
  String? get currentListId => _sourceInput;
  bool get playing => handler.player.playing;

  /// True when SOUND is actually playing — the audio engine, OR Theater's video
  /// (which carries the sound while the audio engine is paused). Used to count
  /// listening, so a song watched in Theater still reaches history/stats/Mixes.
  bool get _audible =>
      handler.player.playing ||
      (handler.videoMode && (handler.isVideoPlaying?.call() ?? false));

  /// The song is still arriving — resolving, opening, or filling its buffer.
  /// What the UI shimmers on, so the shape of what is coming is visible while
  /// it comes.
  bool get buffering =>
      handler.player.processingState == ProcessingState.loading ||
      handler.player.processingState == ProcessingState.buffering;
  RepeatMode get repeat => handler.repeat;
  bool get shuffle => handler.shuffle;
  double get speed => handler.speed;
  String get listTitle => _listTitle;

  List<SavedList> savedLists = [];

  // ── opening ────────────────────────────────────────────────────────────────

  /// True when the phone is offline (the handler carries the connectivity check).
  bool get online => handler.isOnline();

  // ── offline mode (Spotify-style) ────────────────────────────────────────────
  // When offline OR the connection is too poor to stream, the app restricts
  // itself to what plays without the network: the auto-cache (songs you've
  // played) AND manual "Save offline" downloads, both of which live in the audio
  // cache. The UI greys out and gates anything not available, so nothing dead is
  // tappable. `main` feeds the graded network state in via [setNetworkQuality].
  NetworkQuality _netQuality = NetworkQuality.good;
  void setNetworkQuality(NetworkQuality q) {
    if (_netQuality == q) return;
    final improved = q.index < _netQuality.index; // lower index = better
    _netQuality = q;
    // Coming back to a usable connection: give songs a weak-network blip marked
    // "Could not find" another chance, so the queue stops lying about songs that
    // now play. A genuine failure re-marks the song when it is reached again.
    if (improved) handler.clearMissing();
    notifyListeners();
  }

  /// Restrict to offline content when there is no connection — OR when it is so
  /// poor it can't realistically stream (veryPoor), which is treated the same as
  /// offline. A merely "poor" (slow) connection stays online and keeps trying to
  /// stream, with only the banner to explain it — nothing greys out for that.
  bool get offlineRestricted =>
      _netQuality == NetworkQuality.offline || _netQuality == NetworkQuality.veryPoor;

  /// A song plays with no usable network when its audio is in the cache — either
  /// auto-cached from being played, or pinned by a manual download.
  bool isSongCached(String? videoId) =>
      videoId != null && handler.audioCache.isCachedSync(videoId);

  /// A saved list is reachable offline when it was downloaded whole, or any of
  /// its (loaded) songs are cached — so an auto-cached song keeps its list live
  /// even if the whole thing was never downloaded.
  bool listPlayableOffline(SavedList list) =>
      isListDownloaded(list.id) ||
      list.tracks.any((t) => isSongCached(t.videoId));

  /// A saved list is fully backed up when it was downloaded whole, OR every one
  /// of its (loaded) songs is already cached offline — so a list whose songs all
  /// got auto-cached from playing shows the green "downloaded" tick without
  /// needing an explicit Save-offline run. Empty/unloaded stub → not yet.
  bool isListFullyOffline(SavedList list) =>
      isListDownloaded(list.id) ||
      (list.tracks.isNotEmpty && list.tracks.every((t) => isSongCached(t.videoId)));

  /// Bumped on every open and by [cancelOpen]; a stale open discards its result.
  int _openToken = 0;

  /// Stop an in-flight open/search: the running request's result is thrown away
  /// and the spinner clears at once.
  void cancelOpen() {
    if (!loading) return;
    _openToken++;
    loading = false;
    notifyListeners();
  }

  /// True when the input is a link/id we open directly; false for a plain search
  /// term (which should offer a choice of results instead).
  bool looksLikeLink(String input) {
    // Unwrap a Mehfil share link first, so one of our own links is opened
    // rather than searched for as if it were a song title.
    final t = _unwrapSelfLink(input.trim()) ?? input.trim();
    return spotifyShortLink(t) != null ||
        artistLink(t) != null ||
        channelLink(t) != null ||
        _isImportLink(t) ||
        _mixParams(t) != null ||
        _playlistId(t) != null ||
        _openableListId(t) != null ||
        // OUR OWN SHARE LINK (?s=code / ?bundle=) IS A LINK, NOT WORDS. It was
        // missing here, so pasting a friend's "all my playlists" link into
        // Search ran a text search for the URL and answered "Nothing found",
        // even though the same link works on the website and as a deep link.
        selfShareLink(t) != null ||
        _videoId(t) != null;
  }

  /// Bring the playlists in a Mehfil share link into the library — the same
  /// thing a tapped deep link does (main.dart `_onDeepLink`), for a link that
  /// was PASTED instead. [openUrl] is set when the share carries exactly one
  /// reopenable source list: that is an invitation to listen, not a library
  /// copy, so the caller opens it like any pasted link.
  Future<({bool failed, int added, String? openUrl})> importShareLink(String url) async {
    final shared = selfShareLink(url);
    if (shared == null) return (failed: true, added: 0, openUrl: null);
    final b = shared.bundle ?? await fetchShareBundle(shared.code!);
    if (b == null || b.isEmpty) return (failed: true, added: 0, openUrl: null);
    final added = await importPlaylistBundle(b);
    final lists = decodePlaylistBundle(b);
    final one = lists.length == 1 ? lists.single.url : null;
    return (failed: false, added: added, openUrl: (one != null && one.isNotEmpty) ? one : null);
  }

  /// A `spotify.link/xxxxx` mobile short link (the default the Spotify phone app
  /// shares), else null. It hides the real entity behind a redirect, so the
  /// caller expands it (see [expandSpotifyShortLink]) and opens the result.
  String? spotifyShortLink(String text) {
    final m = RegExp(r'^https://spotify\.link/[A-Za-z0-9]+$').firstMatch(text.trim());
    return m?.group(0);
  }

  /// Expand a spotify.link short link to its canonical open.spotify.com URL (via
  /// the backend). Null on failure.
  Future<String?> expandSpotifyShortLink(String shortUrl) => _api.spotifyResolve(shortUrl);

  /// A YouTube channel path (`@handle`, `channel/UC…`, `c/name`, `user/name`),
  /// normalised, else null. Mirrors the web channelPath. NB: a bare word is read
  /// as a forgotten @handle — fine in the connector box, but the search/paste box
  /// must use [channelLink], which ignores bare words (they are searches).
  String? channelPath(String input) {
    final raw = input.trim();
    if (raw.isEmpty || raw.length > 2048 || raw.contains('..')) return null;
    final handle = RegExp(r'^@[A-Za-z0-9_.\-]{1,60}$');
    final name = RegExp(r'^[A-Za-z0-9_.\-]{1,80}$');
    final channelId = RegExp(r'^UC[A-Za-z0-9_-]{22}$');
    const reserved = {
      'watch', 'playlist', 'results', 'feed', 'shorts', 'embed', 'live',
      'hashtag', 'channel', 'c', 'user', 'gaming', 'premium', 'account',
      'oembed', 'v', 'about',
    };
    String? asName(String s) =>
        name.hasMatch(s) && !reserved.contains(s.toLowerCase()) ? '@$s' : null;
    if (handle.hasMatch(raw)) return raw;
    if (channelId.hasMatch(raw)) return 'channel/$raw';
    final looksUrl = raw.contains('/') ||
        RegExp(r'^https?:', caseSensitive: false).hasMatch(raw) ||
        RegExp(r'youtube\.com', caseSensitive: false).hasMatch(raw);
    if (!looksUrl) return asName(raw);
    Uri url;
    try {
      url = Uri.parse(raw.startsWith('http') ? raw : 'https://$raw');
    } catch (_) {
      return null;
    }
    if (!RegExp(r'^((www|m|music)\.)?youtube\.com$').hasMatch(url.host)) return null;
    final parts = url.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return null;
    if (handle.hasMatch(parts[0])) return parts[0];
    if ((parts[0] == 'channel' || parts[0] == 'c' || parts[0] == 'user') &&
        parts.length > 1) {
      final seg = parts[1];
      final ok = parts[0] == 'channel' ? channelId.hasMatch(seg) : name.hasMatch(seg);
      return ok ? '${parts[0]}/$seg' : null;
    }
    return asName(parts[0]);
  }

  /// A channel link only when the text looks like a link or an @handle — never a
  /// bare word (which is a search). Use this from the search/paste box.
  String? channelLink(String text) {
    final v = text.trim();
    final looksLink = RegExp(r'youtube\.com', caseSensitive: false).hasMatch(v) ||
        v.startsWith('@') ||
        RegExp(r'^https?:', caseSensitive: false).hasMatch(v);
    return looksLink ? channelPath(v) : null;
  }

  /// The Spotify artist id in a `.../artist/<id>` URL or a `spotify:artist:<id>`
  /// URI, else null.
  String? spotifyArtistId(String text) {
    final t = text.trim();
    final m = RegExp(r'open\.spotify\.com/(?:intl-[a-z-]+/)?artist/([A-Za-z0-9]{22})')
            .firstMatch(t) ??
        RegExp(r'^spotify:artist:([A-Za-z0-9]{22})$').firstMatch(t);
    return m?.group(1);
  }

  /// An artist link across every platform, reduced to what opens the (name-
  /// driven, JioSaavn-powered) artist screen. Apple/JioSaavn/Gaana carry the
  /// name in the URL slug (no network); Spotify/Deezer use opaque ids that come
  /// back as a resolve target the caller turns into a name. Null if not an
  /// artist link. Mirrors the web parseArtistLink.
  ({String? name, String? resolve, String? id})? artistLink(String text) {
    final t = text.trim();
    final sid = spotifyArtistId(t);
    if (sid != null) return (name: null, resolve: 'spotify', id: sid);
    Uri uri;
    try {
      uri = Uri.parse(t.startsWith('http') ? t : 'https://$t');
    } catch (_) {
      return null;
    }
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final at = segs.indexOf('artist');
    if (at < 0) return null;
    final slug = at + 1 < segs.length ? segs[at + 1] : '';
    final slugHost = RegExp(r'^(music|embed\.music|beta\.music|geo\.music)\.apple\.com$')
                .hasMatch(host) ||
            host == 'itunes.apple.com' ||
            RegExp(r'^(m\.)?jiosaavn\.com$').hasMatch(host) ||
            RegExp(r'^(m\.)?gaana\.com$').hasMatch(host);
    if (slugHost) {
      final name = _slugToName(slug);
      return name != null ? (name: name, resolve: null, id: null) : null;
    }
    if (RegExp(r'^deezer\.com$').hasMatch(host)) {
      return RegExp(r'^\d{1,18}$').hasMatch(slug)
          ? (name: null, resolve: 'deezer', id: slug)
          : null;
    }
    return null;
  }

  /// A URL name-slug (`arijit-singh`) → a display name (`Arijit Singh`). The
  /// JioSaavn search that backs the screen is case-insensitive, so this only has
  /// to read as a heading. Null for anything that isn't a plausible name slug.
  String? _slugToName(String slug) {
    final s = slug.replaceAll(RegExp(r'[_+]'), '-').trim();
    if (!RegExp(r'^[\p{L}0-9][\p{L}0-9-]{0,80}$', unicode: true).hasMatch(s) ||
        RegExp(r'^\d+$').hasMatch(s)) {
      return null;
    }
    return s
        .split('-')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }

  /// Resolve a parsed artist link to a display name — the slug name directly, or
  /// a Spotify/Deezer id looked up via the backend. Null on any failure.
  Future<String?> resolveArtistName(({String? name, String? resolve, String? id}) link) async {
    if (link.name != null) return link.name;
    final id = link.id;
    if (id == null) return null;
    if (link.resolve == 'spotify') return _api.spotifyArtistName(id);
    if (link.resolve == 'deezer') return _api.deezerArtistName(id);
    return null;
  }

  /// YouTube matches for a plain search term, for the "pick which song" list.
  /// Empty on any failure (rate-limited/unreachable), like every other search
  /// here — uncaught, this left the results sheet stuck on its loading state
  /// forever with nothing shown, since this is always the LAST call awaited
  /// (search_results_sheet.dart only sets _results after it returns).
  Future<List<Track>> searchYouTube(String query) async {
    if (!online || query.trim().isEmpty) return const [];
    try {
      // De-duplicate by song name too, so the YouTube fallback doesn't fill the
      // results/queue with the same title as several uploads (see songTitleKey).
      final seen = <String>{};
      final out = <Track>[];
      for (final t in await _resolver.searchResults(query)) {
        final key = songTitleKey(t.title);
        if (key.isEmpty || !seen.add(key)) continue;
        out.add(t);
      }
      return out;
    } catch (e) {
      mlog('search', 'youtube failed q="$query": $e');
      return const [];
    }
  }

  /// Fast search over JioSaavn (one JSON call) — far quicker than the YouTube
  /// scrape, which people reported as slow. The results sheet shows these first
  /// and falls back to YouTube when JioSaavn has nothing (non-Indian songs).
  Future<List<Track>> searchJioSaavn(String query) async {
    if (!online || query.trim().isEmpty) return const [];
    return handler.jioSaavnSearch(query);
  }

  /// The catalogue's own chart for a language — what "Popular right now" shows
  /// somebody who has told us nothing yet. Empty offline, and empty on any
  /// failure, so the caller falls back to the market's artist seeds.
  Future<List<Track>> trendingJioSaavn(String language) async {
    if (!online || language.trim().isEmpty) return const [];
    return handler.jioSaavnTrending(language);
  }

  /// An artist's real catalogue for the artist screen — many distinct songs,
  /// not the same mega-hit repeated (see JioSaavnService.artistSongs).
  Future<List<Track>> searchArtistSongs(String name, {int page = 0}) async {
    if (!online || name.trim().isEmpty) return const [];
    final out = await handler.jioSaavnArtistSongs(name, page: page);
    // Fold an artist's songs into the local index so the on-device search finds
    // them too (the songs you saw on the artist screen). Cheap, deduped.
    unawaited(indexSongs(out, listTitle: name.trim()));
    return out;
  }

  /// Fold recommendation / artist songs (not from an opened list) into the local
  /// song index, so the instant on-device search covers them too — the "search
  /// should find the recommended / artist songs" ask. Deduped and capped inside;
  /// no listId, so a hit just plays the song.
  Future<void> indexSongs(List<Track> tracks, {String? listTitle}) =>
      songIndex.record(tracks, listTitle: listTitle);

  /// Play the jam room's song as a one-song queue. Unlike [playSearchResult] it
  /// does NOT open the player UI or re-apply a manual queue — a guest simply
  /// follows what the room plays. The track carries the room's title+artist so
  /// it resolves the SAME source (JioSaavn-first) on every device.
  Future<void> playJamTrack(Track track) async {
    _sourceInput = track.videoId;
    _listTitle = track.title;
    await handler.setQueue([track]);
    notifyListeners();
  }

  /// Play a single chosen search result as a one-song queue.
  Future<void> playSearchResult(Track track) async {
    mlog('open', 'playSearchResult "${track.title}" videoId=${track.videoId}');
    _sourceInput = track.videoId;
    _listTitle = track.title;
    await handler.setQueue([track]);
    _reapplyManualQueue(); // the searched song plays now; the prepared queue follows
    unawaited(songIndex.record([track], listTitle: track.title, listId: track.videoId));
    notifyListeners();
    _openPlayer();
  }

  /// Albums and playlists matching a search (JioSaavn). Each is opened through
  /// its link — [open] — so playing one saves it like any pasted playlist.
  Future<List<SaavnList>> searchJioSaavnLists(String query) =>
      handler.jioSaavnLists(query);

  /// Save a playlist/album LINK to the library WITHOUT playing it — the search
  /// results' save button. Resolved exactly as [open] resolves it and kept the
  /// way [_remember] keeps an opened list (saved on-device, synced), but not
  /// counted as a play. Returns an error sentence, or null when saved.
  ///
  /// [pin] SEPARATES KEEPING FROM PINNING. A pinned list sorts above every
  /// other in the library, so pinning is the listener saying "this one first" —
  /// and only they can mean it. This method is also what OPENS a search result
  /// (the card resolves and saves before showing its songs), and that is a
  /// browse, not a choice: pinning there pushed a playlist someone merely
  /// looked at above the ones they had deliberately pinned. Opening any other
  /// kind of list goes through [_remember], which has always left the pin
  /// alone; this now matches it. Never UNPINS — an already-pinned list stays
  /// pinned when it is opened again.
  /// Resolve a link and keep it in the library. [pin] is OFF by default:
  /// keeping a list is not the same as putting it first, and the commoner call
  /// — opening something to look at it — must not reorder a library somebody
  /// arranged themselves. The save button asks for it. Never UNPINS: a list
  /// already pinned stays pinned when it is opened again.
  Future<String?> saveLink(String url, {String? titleHint, bool pin = false}) async {
    final id = url.trim();
    if (!online) return "You're offline — connect to save that.";
    final resolved = await _resolveInput(id);
    if (resolved.error != null) return resolved.error;
    if (resolved.tracks.length <= 1) {
      return 'That has only one song — play it and it joins your Mixes.';
    }
    final title = titleHint ?? resolved.title;
    SavedList? existing;
    for (final e in savedLists) {
      if (e.id == id) existing = e;
    }
    await _library.save(SavedList(
      id: id,
      title: title,
      tracks: resolved.tracks,
      savedAt: existing?.savedAt ?? DateTime.now().millisecondsSinceEpoch,
      name: existing?.name,
      pinned: pin || (existing?.pinned ?? false),
      source: existing?.source,
      playedAt: existing?.playedAt,
      plays: existing?.plays,
    ));
    await _loadLibrary();
    _scheduleSync();
    unawaited(songIndex.record(resolved.tracks, listTitle: title, listId: id));
    notifyListeners();
    return null;
  }

  /// [titleHint]: the name the caller already knows (a search result's album
  /// title), so the list isn't saved under the generic "JioSaavn".
  Future<void> open(String input, {String? titleHint}) async {
    final text = input.trim();
    if (text.isEmpty) return;
    // Opening anything new reads from the network. Offline, refuse cleanly — the
    // UI shows a popup before getting here; this is the safety net.
    if (!online) {
      error = "You're offline. You can play saved music, but adding new needs a connection.";
      notifyListeners();
      return;
    }
    final token = ++_openToken;
    loading = true;
    error = null;
    notifyListeners();

    mlog('open', 'open("$text") online=$online token=$token');
    try {
      final resolved = await _resolveInput(text);
      if (token != _openToken) {
        mlog('open', 'cancelled while resolving "$text"');
        return; // cancelled while resolving
      }
      if (resolved.error != null) {
        mlog('open', 'resolve error "$text": ${resolved.error}');
        error = resolved.error;
        return;
      }
      final title = titleHint ?? resolved.title;
      mlog('open', 'resolved "$text" → ${resolved.tracks.length} tracks "$title"');
      _sourceInput = text;
      _listTitle = title;
      await handler.setQueue(resolved.tracks);
      _openPlayer();
      await _remember(text, title, resolved.tracks);
      unawaited(songIndex.record(resolved.tracks, listTitle: title, listId: text));
      // Fill in each Spotify song's OWN cover — the import gives one playlist
      // picture for all, so without this every row wears the same image.
      unawaited(_hydrateSpotifyArt());
    } finally {
      if (token == _openToken) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Add a song, or merge another playlist, into the queue that is already
  /// playing — without interrupting it. Returns how many were added, or throws
  /// [AddException] with a human message.
  Future<int> addToQueue(String input) async {
    final text = input.trim();
    if (text.isEmpty) return 0;
    if (!online) throw const AddException("You're offline — connect to add more.");
    final resolved = await _resolveInput(text);
    if (resolved.error != null) throw AddException(resolved.error!);
    if (resolved.tracks.isEmpty) throw const AddException('Nothing to add from that.');
    final added = handler.addAll(resolved.tracks);
    unawaited(songIndex.record(resolved.tracks,
        listTitle: _listTitle, listId: _sourceInput));
    await _persistQueueEdit();
    notifyListeners();
    return added;
  }

  /// EDITING A SAVED PLAYLIST CHANGES THE PLAYLIST.
  ///
  /// A merge or a reorder used to touch only the live queue; a link-formed list
  /// stayed a reference that reloads from its source, so after a sync and a
  /// refresh the edit was re-imported over and the change vanished. Writing the
  /// queue back — promoting a link-formed list to your own copy — is what makes
  /// the edit survive here and on your other devices. Its tracks are what sync
  /// carries and what the fingerprint hashes.
  ///
  /// Nothing when what's playing was never saved: there is no playlist to update.
  Future<void> _persistQueueEdit() async {
    // Never persist while shuffled: the queue is in shuffle order, and writing
    // that back would rewrite (and sync) the saved playlist into the shuffle.
    // The original order returns when shuffle is turned off.
    if (handler.shuffle) return;
    final id = _sourceInput;
    if (id == null) return;
    final entry = _saved(id);
    if (entry == null) return;
    final next = tracks
        .take(ownTrackMax)
        // A copy, so nothing that plays this song later mutates the stored list.
        .map((t) => Track.fromJson(t.toJson()))
        .toList();
    await _library.save(_asEditable(entry).copyWith(tracks: next));
    await _loadLibrary();
    _scheduleSync();
  }

  /// Turns any input (import link / YouTube playlist / video / plain search)
  /// into a queue + a title. Shared by [open] and [addToQueue].
  Future<({List<Track> tracks, String title, String? error})> _resolveInput(
      String input, {int depth = 0}) async {
    // A Mehfil share link (…/?im=… or …/?list=…) is unwrapped to the source it
    // carries, so pasting one of our own links opens what it points to.
    final text = _unwrapSelfLink(input) ?? input;
    try {
      /**
       * A SHARE LINK (…/?s=code or …/?bundle=…) NAMES PLAYLISTS, NOT A SOURCE.
       *
       * There is nothing for _unwrapSelfLink to rewrite it to, so it used to
       * fall through every branch below to a text search of the URL — which is
       * why merging one into the queue came back as an error, even though the
       * very same link opens fine when it arrives as a deep link.
       *
       * It resolves to everything it carries: a reopenable list goes back
       * through here (so a Spotify list inside a share behaves exactly as the
       * bare Spotify link would) and a built list travels as its own songs.
       * [depth] stops a share link that points at another share link from
       * recursing forever.
       */
      final shared = selfShareLink(text);
      if (shared != null) {
        if (depth >= 2) {
          return (tracks: <Track>[], title: '', error: 'That link points in circles.');
        }
        final b = shared.bundle ?? await fetchShareBundle(shared.code!);
        final lists = b == null ? const <BundleList>[] : decodePlaylistBundle(b);
        if (lists.isEmpty) {
          return (tracks: <Track>[], title: '', error: 'That share link could not be opened.');
        }
        final out = <Track>[];
        for (final l in lists) {
          if (l.url != null && l.url!.isNotEmpty) {
            final r = await _resolveInput(l.url!, depth: depth + 1);
            out.addAll(r.tracks);
          } else {
            out.addAll(l.tracks);
          }
        }
        if (out.isEmpty) {
          return (tracks: <Track>[], title: '', error: 'That share link could not be opened.');
        }
        return (
          tracks: out,
          title: lists.length == 1 ? lists.single.title : 'Shared playlists',
          error: null
        );
      }
      if (_isImportLink(text)) {
        final list = await _api.import(text);
        if (list.isEmpty) {
          return (tracks: <Track>[], title: '', error: 'That list came back empty. It may be private.');
        }
        return (tracks: list, title: _titleFromInput(text), error: null);
      }

      // A YouTube Mix (list=RD…) has no playlist page — the backend reads it.
      final mix = _mixParams(text);
      if (mix != null) {
        final res = await _api.mix(mix.list, mix.seed);
        if (res.tracks.isEmpty) {
          return (tracks: <Track>[], title: '', error: 'That mix could not be opened.');
        }
        return (
          tracks: res.tracks,
          title: res.title.isEmpty ? 'Mix' : res.title,
          error: null
        );
      }

      final playlistId = _playlistId(text);
      if (playlistId != null) {
        var list = await _resolver.playlistTracks(playlistId);
        // Same backend page-scrape fallback the radio branch uses — an album
        // (OLAK5…) or any list on-device youtube_explode can't enumerate still
        // opens instead of failing with "may be private".
        if (list.isEmpty) list = await _api.ytlist(playlistId);
        if (list.isEmpty) {
          return (tracks: <Track>[], title: '', error: 'That playlist could not be opened. It may be private.');
        }
        return (tracks: list, title: 'Playlist', error: null);
      }

      // A `list=` we recognise but couldn't seed as a mix — a curated YouTube
      // radio (RDCLAK5…). Enumerate it as a playlist; many curated lists have a
      // fixed track list even though they start with RD. If it genuinely has no
      // openable tracks (a personalised radio), say so — never fall through to a
      // text search of the raw URL ("Nothing found" on a pasted link).
      final radioList = _openableListId(text);
      if (radioList != null) {
        // The backend scrapes the playlist PAGE — curated radios (RDCLAK5…)
        // have one, but on-device youtube_explode can't enumerate them, so it
        // returned nothing and the link fell to the "no track list" message.
        var list = await _api.ytlist(radioList);
        if (list.isEmpty) list = await _resolver.playlistTracks(radioList);
        if (list.isNotEmpty) {
          return (tracks: list, title: 'Playlist', error: null);
        }
        return (
          tracks: <Track>[],
          title: '',
          error: 'That looks like a personalised radio with no fixed track list. '
              'Open a normal playlist, or a song link, instead.'
        );
      }

      final videoId = _videoId(text);
      if (videoId != null) {
        final track = await _resolver.videoTrack(videoId);
        if (track == null) {
          return (tracks: <Track>[], title: '', error: 'That video could not be opened.');
        }
        return (tracks: [track], title: track.title, error: null);
      }

      // A web link nothing above could open: say so, as the website does,
      // instead of searching for the URL and playing something unrelated.
      final asUri = Uri.tryParse(text.trim());
      if (asUri != null &&
          (asUri.scheme == 'http' || asUri.scheme == 'https') &&
          asUri.host.isNotEmpty &&
          !text.trim().contains(' ')) {
        return (
          tracks: <Track>[],
          title: '',
          error: 'That link is not one Mehfil can open. Paste a playlist, '
              'album or song link, or search for it by name.'
        );
      }

      // Plain words → search and play the best match.
      final id = await _resolver.searchId(text);
      if (id == null) {
        return (tracks: <Track>[], title: '', error: 'Nothing was found for that. Try a different search.');
      }
      final track = await _resolver.videoTrack(id) ?? Track(videoId: id, title: text);
      return (tracks: [track], title: track.title, error: null);
    } on ImportException catch (e) {
      return (tracks: <Track>[], title: '', error: e.message);
    } catch (_) {
      return (tracks: <Track>[], title: '', error: 'Something went wrong opening that. Please try again.');
    }
  }

  /// Every public playlist on a YouTube channel — the connector. Throws
  /// [ImportException] with a human message.
  Future<({String channel, List<ChannelPlaylist> playlists})> findChannelPlaylists(
      String channel) {
    if (!online) {
      throw ImportException("You're offline — connect to bring playlists across.");
    }
    return _api.channelPlaylists(channel);
  }

  // ── Theater (watch video) ──────────────────────────────────────────────────

  /// Enter video mode: cue the audio to stay paused, so the Theater's video can
  /// carry the sound without two streams playing at once.
  ///
  /// Pause the audio engine BEFORE flipping videoMode. If we set videoMode first,
  /// handler.pause() takes its video branch and fires Theater's freshly-installed
  /// onInterruption(false) — while the video controller is still null — which
  /// latches _pausePending and makes the just-opened video load PAUSED (the "auto
  /// switch to video didn't play" bug). Pausing first hits the real audio engine,
  /// and the video then autoplays.
  Future<void> enterVideoMode() async {
    await handler.pause();
    handler.videoMode = true;
    notifyListeners();
  }

  /// Leave video mode and hand playback back to audio at [position]. Seek/play
  /// are best-effort — a stale or unresolved source must not block leaving.
  Future<void> exitVideoMode(Duration position, {required bool play, bool drop = false}) async {
    handler.videoMode = false;
    final t = current;
    // The video failed too, so neither audio nor video works — drop it and move
    // on.
    if (drop) {
      handler.skipCurrentUnplayable();
      notifyListeners();
      return;
    }
    // A video-only song (its audio can't play) reached Theater as the ONLY way
    // to play it. Leaving must NOT skip it — that made collapsing the video jump
    // to the next song. Keep it current and paused: the mini bar shows it, and
    // opening or playing it again re-enters Theater (see pushNowPlaying/toggle).
    if (t?.audioUnplayable ?? false) {
      await handler.pause();
      notifyListeners();
      return;
    }
    try {
      // The audio (JioSaavn) can be SHORTER than the video we came from. Seeking
      // to or past its end completes the track and the queue advances — so audio
      // resumes on the WRONG song. Clamp the resume inside the audio's length.
      final dur = handler.player.duration;
      final at = (dur != null && position >= dur - const Duration(seconds: 1))
          ? dur - const Duration(seconds: 1)
          : position;
      await handler.seek(at < Duration.zero ? Duration.zero : at);
      if (play) await handler.play();
    } catch (_) {/* leaving Theater matters more than resuming exactly */}
    notifyListeners();
  }

  /// True while YouTube is rate-limiting (the "server busy" wall) or cooling down
  /// — a video failure then is transient, so Theater retries instead of skipping.
  bool get resolverBusy => handler.rateLimited;

  /// The current track's video-quality variants (best first), for Theater's
  /// quality menu. Empty when there's no video.
  Future<List<({String label, String url})>> currentVideoVariants() async {
    final t = current;
    if (t == null) return const [];
    final id = await _resolver.ensureVideoId(t);
    if (id == null) return const [];
    return _resolver.muxedVariants(id);
  }

  /// What downloading [t] would weigh, for the format picker: the audio export's
  /// size (JioSaavn's CDN file when that is what the download would fetch, else
  /// YouTube's best audio) and each video quality with its size, best first.
  /// Null when nothing could be read; the picker then shows no sizes.
  Future<DownloadSizes?> downloadSizes(Track t) async {
    final jsUrl = await handler
        .jioSaavnAudioUrl(t)
        .timeout(const Duration(seconds: 15), onTimeout: () => null);
    final saavnBytes = jsUrl == null ? null : await _resolver.contentLength(jsUrl);
    final id = await _resolver.ensureVideoId(t).timeout(const Duration(seconds: 20), onTimeout: () => null);
    final yt = id == null ? null : await _resolver.downloadSizes(id);
    if (yt == null && saavnBytes == null) return null;
    return (audio: saavnBytes ?? yt?.audio, video: yt?.video ?? const []);
  }

  // ── search your songs ──────────────────────────────────────────────────────

  Future<List<IndexedSong>> searchSongs(String query) => songIndex.search(query);
  Future<int> get indexedSongCount async {
    await songIndex.search(''); // warms the load; returns []
    return songIndex.count;
  }

  /// Play a search hit: jump within the current list if it's already loaded,
  /// play it straight from cache if we're offline and it's saved, otherwise
  /// reopen the song's source list.
  Future<void> openIndexed(IndexedSong song) async {
    final at = tracks.indexWhere((t) => t.videoId != null && t.videoId == song.videoId);
    if (at >= 0) {
      await playAt(at);
      return;
    }
    // Offline, a song whose audio is cached plays directly as a one-song queue.
    if (!online && song.videoId != null && await handler.audioCache.isCached(song.videoId!)) {
      _sourceInput = song.videoId;
      _listTitle = song.title;
      await handler.setQueue(
          [Track(videoId: song.videoId, title: song.title, artist: song.artist)]);
      notifyListeners();
      _openPlayer();
      return;
    }
    if (song.listId != null && song.listId!.isNotEmpty) {
      await open(song.listId!);
      // Land on the MATCHED song inside its playlist, not the list's first track
      // — opening the list left playback on track 0, so tapping "Hanuman Chalisa"
      // from a library playlist played that playlist's opener instead of itself.
      var i = -1;
      if (song.videoId != null && song.videoId!.isNotEmpty) {
        i = tracks.indexWhere((t) => t.videoId == song.videoId);
      }
      if (i < 0) {
        // Imported songs resolve their videoId lazily, so match by identity too.
        final probe =
            Track(videoId: song.videoId, title: song.title, artist: song.artist);
        i = tracks.indexWhere((t) => sameSong(t, probe));
      }
      if (i >= 0) {
        if (i > 0) await playAt(i); // i == 0 is already the current track
        return;
      }
      // Not in its list any more (contents changed) — play the song itself below.
    }
    if (song.videoId != null) {
      await open(song.videoId!);
      return;
    }
    // A recommendation / artist song indexed with neither a videoId nor a source
    // list (JioSaavn-first, id resolves on play) — play it by name, exactly like
    // picking it from the search results.
    await playSearchResult(Track(title: song.title, artist: song.artist));
  }

  /// Reopen a saved list without any network round-trip for the list itself,
  /// starting at [startIndex] (a song tapped inside the list on the home tab).
  Future<void> openSaved(SavedList entry, {int startIndex = 0, bool fromUser = true}) async {
    // A list pulled from the account carries no tracks — re-import it from its
    // source the moment it is opened. Except a list the listener BUILT: its id
    // is not a source, so there is nothing to re-import and an empty one simply
    // has nothing to play yet.
    if (entry.tracks.isEmpty) {
      if (entry.isOwn) {
        error = 'That playlist is empty — add a song to it first.';
        notifyListeners();
        return;
      }
      await open(entry.id);
      return;
    }
    _sourceInput = entry.id;
    _listTitle = entry.label;
    // Fresh copies, so playback's per-track resolution does not mutate the
    // stored list.
    final fresh = entry.tracks.map((t) => Track.fromJson(t.toJson())).toList();
    await handler.setQueue(fresh,
        startIndex: startIndex.clamp(0, fresh.length - 1));
    // A user-opened playlist plays now; the prepared manual queue follows the
    // current song (an auto-roll at queue-end must NOT re-insert a consumed one).
    if (fromUser) _reapplyManualQueue();
    if (fromUser) _openPlayer();
    await _remember(entry.id, entry.title, fresh,
        source: entry.source); // bump recency / play count; keeps a new list
    unawaited(songIndex.record(fresh, listTitle: entry.label, listId: entry.id));
    unawaited(_hydrateSpotifyArt()); // each song's own cover, not the list's
    notifyListeners();
  }

  /// Lists whose songs are being fetched for their card (see [ensureListTracks]),
  /// so the UI can show a spinner instead of an empty body.
  final Set<String> _hydratingLists = {};
  bool isHydrating(String id) => _hydratingLists.contains(id);

  /// Load a stub list's songs so its card can SHOW them — a playlist pulled from
  /// the account carries only a count until it is opened. This fills the tracks
  /// in place WITHOUT playing it and WITHOUT bumping its play count (unlike
  /// opening it). Own lists / already-filled lists / offline are no-ops, and it
  /// fails open — a hiccup just leaves the card to say it has nothing yet.
  Future<void> ensureListTracks(SavedList entry) async {
    if (entry.tracks.isNotEmpty || entry.isOwn || !online) return;
    if (!_hydratingLists.add(entry.id)) return; // already in flight
    notifyListeners();
    try {
      final resolved = await _resolveInput(entry.id);
      if (resolved.error != null || resolved.tracks.isEmpty) return;
      SavedList? existing;
      for (final e in savedLists) {
        if (e.id == entry.id) {
          existing = e;
          break;
        }
      }
      if (existing == null) return;
      await _library.save(existing.copyWith(tracks: resolved.tracks));
      await _loadLibrary();
      unawaited(songIndex.record(resolved.tracks,
          listTitle: entry.label, listId: entry.id));
      // Pre-warm the first song so the first tap plays instantly — the play path
      // reuses this resolve via each source's memo, so it adds no work when the
      // list is actually played (only when a browsed one never is).
      if (online) unawaited(handler.prewarm(resolved.tracks.first));
      // Fill each Spotify song's own cover now it's expanded, so its rows show
      // real art instead of a music-note without waiting to be played.
      unawaited(_hydrateSavedListArt(entry.id));
    } catch (_) {
      // fail open — the card simply shows it has no songs loaded yet
    } finally {
      _hydratingLists.remove(entry.id);
      notifyListeners();
    }
  }

  /// Stop and clear the whole queue — swiping the mini player away. The bar
  /// disappears, the now-playing highlight clears everywhere, and the session is
  /// forgotten so nothing resumes on next launch.
  Future<void> clearQueue() async {
    await handler.clearQueue();
    _sourceInput = null;
    _listTitle = '';
    _manualQueue.clear();
    await _session.clear();
    notifyListeners();
  }

  /// Play one song from inside a saved list, keeping the rest as the queue.
  Future<void> playFromSaved(SavedList entry, int index) =>
      openSaved(entry, startIndex: index);

  /// Shuffle-play a saved list, Spotify-style: turn shuffle on and start on a
  /// RANDOM song (not always the first, which made the shuffle button look like
  /// it did nothing). From there the no-repeat bag plays every song once.
  Future<void> playShuffled(SavedList entry) async {
    handler.setShuffle(true);
    final n = entry.tracks.length;
    final start = n > 1 ? Random().nextInt(n) : 0;
    await openSaved(entry, startIndex: start);
    notifyListeners();
  }

  /// Shuffle-play an ad-hoc track list (Liked Songs), same rule as above.
  Future<void> playLikedShuffled(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    handler.setShuffle(true);
    final start = tracks.length > 1 ? Random().nextInt(tracks.length) : 0;
    await playLiked(tracks, startIndex: start);
    notifyListeners();
  }

  /// Drop a single song onto the end of the queue — or start it playing if
  /// nothing is on yet.
  Future<void> addTrackToQueue(Track track) async {
    if (tracks.isEmpty) {
      _sourceInput = track.videoId;
      _listTitle = track.title;
      _manualQueue
        ..clear()
        ..add(track);
      await handler.setQueue([track]);
    } else {
      // A Spotify-style manual add: remember it and play it right AFTER the
      // current song (not at the very end), and keep it in the manual queue so
      // it survives a later search / playlist change.
      if (!_manualQueue.any((t) => sameSong(t, track))) _manualQueue.add(track);
      handler.insertNext([track], manual: true);
    }
    notifyListeners();
  }

  // ── continuous library play ────────────────────────────────────────────────

  DateTime? _lastChainAt;
  int _rapidHops = 0;
  bool _handingOff = false;

  /// Called by the handler the moment a list ends with repeat off. Moves to the
  /// next saved playlist, wrapping the last back to the first — so listening
  /// never just stops while there's a library to play.
  // ── Voice assistants & car head units ──────────────────────────────────────
  // Google Assistant, Samsung Bixby, Android Auto and Wear all speak to the app
  // through the MediaSession the handler already runs — so play/pause/next/seek
  // work today. What they could not do was START something ("play Tum Se Hi on
  // Mehfil") or browse the library, because nothing was listening for those.
  // These four hooks close that: the handler owns the session, the controller
  // owns the knowledge of what a phrase means, so it registers itself here.

  void _connectVoice() {
    handler.onVoicePlay = voicePlay;
    handler.onVoicePlayId = voicePlayId;
    handler.onBrowse = _voiceBrowse;
    handler.onVoiceSearch = _voiceSearch;
    handler.onRemoteModeChange = notifyListeners;
  }

  /// A spoken phrase, or a link an assistant handed over. A saved playlist by
  /// name comes first — "play my road trip playlist" should open the listener's
  /// own list, not search YouTube for the words "road trip playlist". Anything
  /// else falls through to [open], which already handles links, playlists,
  /// mixes and plain song names.
  Future<void> voicePlay(String phrase) async {
    // A link is never a playlist name — open it straight, so a URL that happens
    // to contain a saved list's words can't hijack it.
    if (looksLikeLink(phrase)) return open(phrase);
    // A voice hand-off can beat the library's own load on a cold launch (the OS
    // wakes the app WITH the phrase). Without this, "play my road trip
    // playlist" would search for those words simply because the list wasn't
    // read off disk yet. Local read, so it costs nothing when already loaded.
    if (savedLists.isEmpty) await reloadLibrary();
    final i = matchListName(phrase, savedLists.map((l) => l.label).toList());
    mlog('voice', 'voicePlay "$phrase" → ${i == null ? 'search' : 'saved list $i'}');
    if (i != null) {
      await openSaved(savedLists[i]);
      return;
    }
    await open(phrase);
  }

  /// A media id we handed out through the browse tree or a search result.
  Future<void> voicePlayId(String mediaId) async {
    final item = readVoiceItemId(mediaId);
    if (item != null) {
      final entry = _savedById(item.listId);
      if (entry != null) return playFromSaved(entry, item.index);
      return;
    }
    if (mediaId.startsWith(voiceListPrefix)) {
      final entry = _savedById(mediaId.substring(voiceListPrefix.length));
      if (entry != null) return openSaved(entry);
      return;
    }
    if (mediaId.startsWith(voiceSongPrefix)) {
      return open(mediaId.substring(voiceSongPrefix.length));
    }
    await open(mediaId); // a bare video id or URL
  }

  SavedList? _savedById(String id) {
    for (final l in savedLists) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// The tree Android Auto and assistants walk: the library at the root, that
  /// list's songs one level down.
  Future<List<MediaItem>> _voiceBrowse(String parentId) async {
    if (parentId == voiceRoot || parentId.isEmpty) {
      return savedLists
          .map((l) => MediaItem(
                id: '$voiceListPrefix${l.id}',
                title: l.label,
                artist: '${l.count} song${l.count == 1 ? '' : 's'}',
                artUri: (l.artUrl ?? '').isNotEmpty ? Uri.tryParse(l.artUrl!) : null,
                playable: false,
              ))
          .toList();
    }
    if (!parentId.startsWith(voiceListPrefix)) return const [];
    final entry = _savedById(parentId.substring(voiceListPrefix.length));
    if (entry == null) return const [];
    return [
      for (var i = 0; i < entry.tracks.length; i++)
        MediaItem(
          id: voiceItemId(entry.id, i),
          title: entry.tracks[i].title,
          artist: entry.tracks[i].artist ?? 'Mehfil',
          artUri: entry.tracks[i].thumbnail.isNotEmpty
              ? Uri.tryParse(entry.tracks[i].thumbnail)
              : null,
          playable: true,
        ),
    ];
  }

  /// Search results for an assistant that shows a picker instead of playing the
  /// first hit. Saved lists match first, for the same reason as [voicePlay].
  Future<List<MediaItem>> _voiceSearch(String query) async {
    final i = matchListName(query, savedLists.map((l) => l.label).toList());
    if (i != null) return _voiceBrowse('$voiceListPrefix${savedLists[i].id}');
    final hits = await searchYouTube(query);
    return hits
        .map((t) => MediaItem(
              id: '$voiceSongPrefix${t.videoId ?? t.searchQuery}',
              title: t.title,
              artist: t.artist ?? 'Mehfil',
              artUri: t.thumbnail.isNotEmpty ? Uri.tryParse(t.thumbnail) : null,
              playable: true,
            ))
        .toList();
  }

  Future<void> _onQueueEnd() async {
    // One handoff at a time. Both branches below do a multi-second network fetch
    // before they replace the queue, so a Next tapped on the notification/mini-bar
    // during that window would re-enter here (the queue hasn't changed yet) and
    // start a SECOND radio/roll — two batches racing, the later cutting off the
    // earlier under the listener, and double-bumping a list's play count.
    if (_handingOff) return;
    _handingOff = true;
    try {
      await _handleQueueEnd();
    } finally {
      _handingOff = false;
    }
  }

  Future<void> _handleQueueEnd() async {
    if (savedLists.isEmpty) {
      // No playlist to roll into — keep the music going with an auto-radio of
      // recommendations (based on what's been played, else popular) so it never
      // dead-ends. Falls back to pausing only if nothing can be fetched.
      await _playRadio();
      return;
    }
    // Guard a runaway: if ends fire back-to-back (empty/broken lists), stop
    // after a lap instead of spinning. Real playback resets this.
    final now = DateTime.now();
    _rapidHops = (_lastChainAt != null &&
            now.difference(_lastChainAt!) < const Duration(seconds: 3))
        ? _rapidHops + 1
        : 0;
    _lastChainAt = now;
    if (_rapidHops > savedLists.length) {
      // Rolled through every list — keep going with auto-radio rather than stop.
      await _playRadio();
      return;
    }
    final ids = savedLists.map((e) => e.id).toList();
    final cur = ids.indexOf(_sourceInput ?? '');
    if (cur < 0) {
      // What just ended wasn't one of the saved playlists — a searched song, a
      // single link, On Repeat, a radio. Don't jump to the pinned/first playlist
      // (which the listener has usually already heard): keep exploring with a
      // radio seeded from what just played (its artist), so a search flows into
      // more of that artist's music instead of the same old list.
      await _playRadio();
      return;
    }
    final next = (cur + 1) % savedLists.length;
    await openSaved(savedLists[next], fromUser: false); // auto-roll, not a tap
  }

  /// Keep the music going when a queue ends and there's nowhere to roll into:
  /// play a fresh batch of recommendations (a "radio"), so the listener is never
  /// stranded on a stopped player. Pauses only if nothing can be fetched.
  Future<void> _playRadio() async {
    final radio = await _radioTracks();
    if (radio.isEmpty) {
      await handler.pause();
      return;
    }
    await playTracks(radio, title: 'Radio', fromUser: false); // auto-radio, not a tap
  }

  /// Songs for the auto-radio — from the artists the listener actually plays
  /// (history first, then the queue that just ended), falling back to popular
  /// when there's no listening yet. De-duplicated; empty offline / on failure.
  Future<List<Track>> _radioTracks() async {
    if (!online) return const [];
    final random = Random();
    // Seeds come in two kinds, and the difference matters.
    //   deep — the artists of the song that just played. Read from their OWN
    //          catalogue (50 a page), because the listener asked for them and
    //          wants more than the three hits a name search keeps returning.
    //   wide — artists of the same GENRE. Read with a plain search, i.e. their
    //          best-known songs: a catalogue read goes deep enough to surface
    //          their devotional or qawwali work, which is not what a Bollywood
    //          song leads into (measured — "Kesariya" brought back bhajans).
    final profile = await taste();
    final deep = <String>[];
    final wide = <String>[];
    // A credit is a LIST of names ("Pritam, Arijit Singh"), and an artist's
    // catalogue is found by EXACT name — the joined string matches nobody, so
    // seeding it raw quietly fell back to a plain song search. Split it.
    // An artist this listener keeps skipping is never seeded: being in the
    // history is not the same as being wanted.
    void add(List<String> into, String? credit) {
      for (final n in artistNames(credit)) {
        if (profile.isCooled(n)) continue;
        if (!deep.contains(n) && !wide.contains(n)) into.add(n);
      }
    }

    // The song they are on leads, cooled or not — they chose to play it, and a
    // radio that refuses to follow the current song is just wrong.
    for (final n in artistNames(current?.artist)) {
      if (!deep.contains(n)) deep.add(n);
    }
    // Two other artists of the song's own genre, drawn at RANDOM, so a search
    // leads into its own kind of music — and a different corner of it each run.
    for (final id in genresFromArtists(artistNames(current?.artist)).take(2)) {
      final mates = [...?genreById(id, market())?.artists]..shuffle(random);
      for (final m in mates.take(2)) {
        if (wide.length < 3) add(wide, m);
      }
    }
    // History and the queue that just ended are the FALLBACK, not a co-seed:
    // when the listener has just chosen a song, the radio is about that song.
    // Mixing in last week's favourites is how a Bollywood search came back
    // half Punjabi.
    if (deep.length + wide.length < 3) {
      // The artists they actually listen to, best first — the profile's
      // ranking, which has already discounted skips and faded old listening.
      for (final a in profile.topArtists(limit: 3)) {
        add(wide, a);
      }
      if (deep.length + wide.length < 3) {
        for (final a in await topArtists(limit: 3, minSongs: 1)) {
          add(wide, a);
        }
      }
      for (final t in tracks) {
        add(wide, t.artist);
        if (deep.length + wide.length >= 4) break;
      }
    }
    if (deep.isEmpty && wide.isEmpty) wide.addAll(popularSeedsFor(market()).take(3));
    final lists = await Future.wait([
      ...deep.take(2).map((a) => handler.jioSaavnArtistSongs(a)),
      ...wide.take(3).map(searchJioSaavn),
    ]);
    // The songs played most recently — kept out of the radio, so it opens with
    // something new rather than what just finished.
    final recent = {
      for (final e in (await songs.history()).take(80)) songTitleKey(e.title),
    }..remove('');
    // Who this listener already knows, so a quarter of the radio can go to
    // someone they don't — a station that only replays familiar names stops
    // being a recommendation.
    final known = {
      for (final e in profile.artists.entries)
        if (e.value > 0) e.key.toLowerCase(),
    };
    return pickRadio(
      lists,
      recent: recent,
      random: random,
      skipped: profile.skippedSongs,
      known: known,
    );
  }

  /// The radio's songs, chosen out of each seed artist's catalogue.
  ///
  /// The old radio took the first six hits of every seed, in order — a pure
  /// function of the seeds, so the same twenty songs came back every single
  /// time ("after 2–3 songs the same fixed list starts playing"). This keeps
  /// the relevance: the lists are interleaved by rank, so each seed is
  /// represented best-first. It then draws from the whole pool with a bias
  /// toward the front, so every run is a different — still on-genre — set.
  /// [recent] (songs just heard) is left out unless dropping it leaves too few.
  /// Pure, with an injected [random], so the picking is testable.
  /// Mirrors the website's lib/radioPick.
  @visibleForTesting
  static List<Track> pickRadio(
    List<List<Track>> lists, {
    required Set<String> recent,
    required Random random,
    int take = 20,
    Set<String> skipped = const {},
    Set<String> known = const {},
    int maxPerArtist = 3,
  }) {
    final seen = <String>{};
    final pool = <Track>[];
    final depth = lists.fold<int>(0, (m, l) => l.length > m ? l.length : m);
    for (var i = 0; i < depth; i++) {
      for (final l in lists) {
        if (i >= l.length) continue;
        final key = songTitleKey(l[i].title); // one per song name across seeds
        if (key.isNotEmpty && seen.add(key)) pool.add(l[i]);
      }
    }
    // A song they walked out of does not come back round — not even to fill a
    // thin radio. This one is never relaxed, because an unwanted song
    // returning is the complaint, and silence is not what happens instead:
    // the rest of the pool still plays.
    final wanted =
        pool.where((t) => !skipped.contains(songTitleKey(t.title))).toList();
    // What was just heard is a weaker complaint — leave it out, unless that
    // leaves too little for a radio (a small catalogue), where repeats beat
    // running dry.
    var rest =
        wanted.where((t) => !recent.contains(songTitleKey(t.title))).toList();
    if (rest.length < take) rest = [...wanted];
    final out = <Track>[];
    final perArtist = <String, int>{};
    var last = '';
    // Three songs each is the aim, but a radio built from four artists cannot
    // honour it — the cap rises to whatever an even share would be, so the
    // rule shapes a wide pool and never starves a narrow one.
    final voices = rest.map(_leadArtist).where((a) => a.isNotEmpty).toSet().length;
    final cap = voices == 0
        ? take
        : max(maxPerArtist, (take + voices - 1) ~/ voices);
    while (out.length < take && rest.isNotEmpty) {
      // One slot in four goes to an artist this listener has never played, so
      // a radio widens instead of circling the same five names. Only when the
      // profile knows who the familiar ones ARE — with no history every artist
      // is new and the rule is a no-op.
      final exploring = known.isNotEmpty && out.length % 4 == 3;
      bool spaced(Track t) {
        final a = _leadArtist(t);
        return a.isEmpty || a != last;
      }

      bool under(Track t) => (perArtist[_leadArtist(t)] ?? 0) < cap;
      int? i;
      if (exploring) {
        i = _drawRadio(rest, random,
            (t) => spaced(t) && under(t) && !known.contains(_leadArtist(t)));
      }
      i ??= _drawRadio(rest, random, (t) => spaced(t) && under(t));
      // Give up the share before the spacing: hearing the same artist twice
      // running is the thing a listener actually notices.
      i ??= _drawRadio(rest, random, spaced);
      i ??= _drawRadio(rest, random, (_) => true);
      final picked = rest.removeAt(i!);
      final a = _leadArtist(picked);
      perArtist[a] = (perArtist[a] ?? 0) + 1;
      last = a;
      out.add(picked);
    }
    return out;
  }

  /// Draw one index out of [rest] among the songs [ok] allows, biased toward
  /// the front — `r²` keeps the pick near the best-ranked songs while still
  /// reaching the whole catalogue. Null when nothing qualifies.
  static int? _drawRadio(
      List<Track> rest, Random random, bool Function(Track) ok) {
    final eligible = <int>[];
    for (var i = 0; i < rest.length; i++) {
      if (ok(rest[i])) eligible.add(i);
    }
    if (eligible.isEmpty) return null;
    final r = random.nextDouble();
    return eligible[(r * r * eligible.length).floor()];
  }

  /// The lead credit, lowercased — "Arijit Singh, Shreya Ghoshal" and "Arijit
  /// Singh" are the same artist for spacing, which is what a listener hears.
  static String _leadArtist(Track t) {
    final names = artistNames(t.artist);
    return names.isEmpty ? '' : names.first.toLowerCase();
  }

  /// The offline backup queue: every CACHED song, most-recently-played first.
  /// Pure + deterministic, so the fallback order is stable and testable.
  @visibleForTesting
  static List<Track> offlineBackupQueue(List<SongEntry> songs, Set<String> cachedIds) {
    final entries = songs
        .where((e) => e.videoId.isNotEmpty && cachedIds.contains(e.videoId))
        .toList()
      ..sort((a, b) => (b.playedAt ?? 0).compareTo(a.playedAt ?? 0));
    return entries
        .map((e) => Track(
            videoId: e.videoId, title: e.title, artist: e.artist, artUrl: e.artUrl))
        .toList();
  }

  /// Play the offline backup — every song with a complete cached file — starting
  /// at the first (most recently played). Used when the current queue cannot
  /// play offline, so the listener is never stranded on an unplayable track.
  /// Returns false when nothing is cached, or when the current queue ALREADY is
  /// this backup (which stops a loop if even a cached file has gone missing).
  Future<bool> playOfflineBackup() async {
    final all = await songs.all();
    final cached = <String>{};
    for (final e in all) {
      if (e.videoId.isNotEmpty && await handler.audioCache.isCached(e.videoId)) {
        cached.add(e.videoId);
      }
    }
    final queue = offlineBackupQueue(all, cached);
    if (queue.isEmpty) return false;
    final curIds = handler.tracks.map((t) => t.videoId).whereType<String>().toSet();
    final backupIds = queue.map((t) => t.videoId!).toSet();
    if (curIds.length == backupIds.length && curIds.containsAll(backupIds)) {
      return false; // already the backup — don't restart it
    }
    _sourceInput = null;
    _listTitle = 'Offline';
    await handler.setQueue(queue, startIndex: 0);
    notifyListeners();
    return true;
  }

  // ── transport ────────────────────────────────────────────────────────────

  /// Set by the app shell to open the full player screen. Called whenever a song
  /// starts from a USER action — a tap in search, a playlist, Liked, history, the
  /// queue, a recommendation — so the now-playing screen comes up on its own.
  /// Deliberately NOT called for auto-advance, radio, the playlist roll, the
  /// offline backup, or the Recap's own soundtrack.
  void Function()? onUserPlay;
  void _openPlayer() => onUserPlay?.call();

  Future<void> playAt(int index, {bool fromUser = true}) async {
    await handler.playAt(index);
    if (fromUser) _openPlayer();
  }

  Future<void> toggle() {
    // In video mode — Theater, or a video-only song playing minimized in the
    // mini bar — the VIDEO carries the sound and the audio engine is cued
    // silent, so toggle the video (read ITS play state, not the engine's).
    if (handler.videoMode) {
      return (handler.isVideoPlaying?.call() ?? false)
          ? handler.pause()
          : handler.play();
    }
    if (handler.player.playing) return handler.pause();
    final t = current;
    // (Re)LOAD the current song from scratch — instead of resuming the engine —
    // in two cases, because handler.play() would otherwise play the WRONG thing:
    //   • video-only song: it has no audio to resume, and if the engine still
    //     holds the PREVIOUS song's source, play() would resume THAT other song
    //     (the "switched to the video-only song, pressed play, the last song
    //     played" report). playAt stops the stale source and opens the video.
    //   • idle engine: cold start only CUES the last song, and a video-only
    //     song can't be cued at all, so the engine sits idle and play() does
    //     nothing.
    // A normal song merely paused mid-play is `ready` and just resumes.
    final videoOnly = t != null && t.audioUnplayable && t.videoId != null;
    if (t != null &&
        (videoOnly || handler.player.processingState == ProcessingState.idle)) {
      final i = currentIndex;
      return playAt(i < 0 ? 0 : i, fromUser: false);
    }
    return handler.play();
  }

  /// The queue sheet's play/pause: pause when playing; resume when paused
  /// mid-song; otherwise start from the current song — or the 1st if nothing is
  /// active yet. Does nothing with an empty queue.
  Future<void> togglePlayFromQueue() async {
    if (playing) return toggle();
    if (tracks.isEmpty) return;
    if (handler.player.processingState == ProcessingState.ready) {
      return toggle(); // a loaded, paused song — resume where it left off
    }
    final i = currentIndex;
    // A transport toggle, not a song pick — don't yank the player screen up.
    return playAt(i < 0 ? 0 : i, fromUser: false);
  }
  Future<void> next() => handler.skipToNext();
  Future<void> prev() => handler.skipToPrevious();

  /// The current "On Repeat" recommendations — built from the account's combined
  /// cross-device log ([_recEvents], warmed by [warmRecommendations]) merged with
  /// this device's live log, so the mix reflects all your listening the way the
  /// stats do, not just what was played on this device.
  Future<List<RecTrack>> recommended() async {
    final local = (await playLog?.events()) ?? const <PlayEvent>[];
    final all = await songs.all();
    // Songs removed from history (and not re-played since) stay out of the mix —
    // "remove from history" means gone from recommendations too, not just the
    // History tab. Re-playing one clears its tombstone (inHistory true again).
    final removed = {
      for (final s in all)
        if (s.removedAt != null && !s.inHistory) s.videoId,
    };
    final seen = <String>{};
    final events = <PlayEvent>[];
    void add(PlayEvent e) {
      if (removed.contains(e.videoId)) return;
      if (e.videoId.isNotEmpty && e.ts > 0 && seen.add('${e.videoId}|${e.ts}')) {
        events.add(e);
      }
    }
    for (final e in [..._recEvents, ...local]) {
      add(e);
    }
    // Seed from the synced song history too. Listening recorded before the
    // play-log existed (or that only synced as per-song history) has a
    // playedAt/like but no event — without this a returning listener with
    // plenty of history but few events gets an empty mix. One synthetic event
    // per song lets the recency/liked filter float it in; repeats rank higher.
    for (final s in all) {
      final ts = s.playedAt ?? (s.likedAt != null && s.likedAt! > 0 ? s.likedAt! : 0);
      add(PlayEvent(ts, s.videoId, s.title, s.artist));
    }
    return recommendTracks(events, all, DateTime.now());
  }

  /// Pull the account's combined cross-device play log so recommendations span
  /// every device. Cheap and fail-open: a guest or a failed read just leaves the
  /// local log in play. Notifies so any FutureBuilder on [recommended] refreshes.
  /// The listening profile, built from every play this account has logged
  /// (this device's log plus the account's combined one) and the liked songs.
  /// Cached until something new is heard, liked or synced — building it walks
  /// a few thousand small records, which is cheap but not free, and every
  /// shelf asks for it.
  Future<TasteProfile> taste() async {
    final cached = _taste;
    if (cached != null) return cached;
    final local = (await playLog?.events()) ?? const <PlayEvent>[];
    final seen = <String>{};
    final events = <PlayEvent>[];
    for (final e in [..._recEvents, ...local]) {
      if (e.videoId.isNotEmpty && e.ts > 0 && seen.add('${e.videoId}|${e.ts}')) {
        events.add(e);
      }
    }
    final likes = await songs.liked();
    final built = buildTasteProfile(
      events,
      likedArtists: [for (final l in likes) if (l.artist != null) l.artist!],
      likedSongKeys: {
        for (final l in likes) songTitleKey(l.title),
      }..remove(''),
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    return _taste = built;
  }

  Future<void> warmRecommendations() async {
    final combined = await sync?.fetchCombinedInsights();
    final events = combined?.events ?? const <PlayEvent>[];
    if (events.isEmpty) return;
    _recEvents = events;
    _taste = null; // the combined log changed — rebuild the profile from it
    _recVersion++;
    notifyListeners();
  }

  /// Play "On Repeat" — your most-played songs (see services/insights) as a
  /// queue of their own, rebuilt each time so it stays current and is never
  /// saved. Returns false when there is too little listening for a real mix.
  Future<bool> playRecommended({int startIndex = 0}) async {
    final recs = await recommended();
    if (recs.length < 4) return false;
    final tracks = [
      for (final r in recs)
        Track(videoId: r.videoId, title: r.title ?? 'Unknown', artist: r.artist, artUrl: r.art),
    ];
    _sourceInput = onRepeatId; // so the On Repeat card reads as the playing list
    _listTitle = 'On Repeat';
    await handler.setQueue(tracks,
        startIndex: startIndex.clamp(0, tracks.length - 1));
    notifyListeners();
    _openPlayer();
    return true;
  }

  /// Play the On Repeat mix EXACTLY as it is shown (tapping a row in the expanded
  /// card), rather than recomputing it. recommended() rebuilds from live history,
  /// so if a song crossed into history between the card rendering and the tap, a
  /// recompute could reorder the list and play a different song than the row the
  /// listener actually tapped. Playing the rendered list keeps tap == row.
  Future<void> playRecommendedList(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    _sourceInput = onRepeatId;
    _listTitle = 'On Repeat';
    await handler.setQueue(tracks, startIndex: startIndex.clamp(0, tracks.length - 1));
    notifyListeners();
    _openPlayer();
  }

  /// The artists this device has played most (distinct songs per artist, in the
  /// listener's history), for a "Because you listened to {artist}" shelf. Only
  /// artists with at least [minSongs] played count, so a one-off doesn't show.
  Future<List<String>> topArtists({int limit = 2, int minSongs = 2}) async {
    // What they LISTEN to, not what has passed through the player: the profile
    // counts a skip against an artist and lets old listening fade, so one
    // wrong tap no longer earns a shelf of its own. Falls back to the plain
    // history tally when there is no log to profile yet (a fresh install, or
    // an account whose listening predates the play log).
    final profile = await taste();
    final ranked = profile.topArtists(limit: limit * 3);
    if (ranked.isNotEmpty) {
      final entries = await songs.history();
      final played = <String, int>{};
      for (final e in entries) {
        for (final n in artistNames(e.artist)) {
          played[n] = (played[n] ?? 0) + 1;
        }
      }
      // [minSongs] still means what it says — one play is not a favourite
      // artist — but it is counted per NAME now, so a credit shared with
      // someone else counts for both.
      final picks = ranked.where((a) => (played[a] ?? 0) >= minSongs).toList();
      if (picks.isNotEmpty) return picks.take(limit).toList();
    }
    final entries = await songs.history();
    final tally = <String, int>{};
    final order = <String>[]; // first-seen order (history is recency-first)
    for (final e in entries) {
      final a = e.artist?.trim();
      if (a == null || a.isEmpty) continue;
      if (!tally.containsKey(a)) order.add(a);
      tally[a] = (tally[a] ?? 0) + 1;
    }
    final picks = order
        .where((a) => (tally[a] ?? 0) >= minSongs && !profile.isCooled(a))
        .toList()
      ..sort((a, b) => (tally[b] ?? 0).compareTo(tally[a] ?? 0));
    return picks.take(limit).toList();
  }

  /// Spotify-style Daily Mixes — one auto-made playlist per artist, for EVERY
  /// listener: the same artist waterfall as the "Artists for you" row
  /// ([artistCircles] — habits, then taste, then one lead artist per genre), so
  /// a fresh install, a one-song listener and a regular all get a full row.
  /// Tiles are free (a played song's cover, or a monogram); the songs are
  /// fetched when a mix is tapped. Mirrors the website's DailyMixes.
  Future<List<({String name, String? art})>> dailyMixes(SettingsService s,
          {int limit = 6}) =>
      artistCircles(s, limit: limit);

  /// A Daily Mix as a playlist: the artist's catalogue in today's order
  /// (daily_mix.dart), under the mix's stable id — the library's copy when the
  /// mix is already saved (that one is the listener's, with their edits), else
  /// a fresh, UNSAVED entry. Tapping a tile opens it in the playlist detail
  /// screen; Play, Shuffle or a song there goes through [openSaved], whose
  /// [_remember] is the moment the mix lands in "Your playlists" (and syncs).
  /// Looking is free; listening keeps it. Null when the artist has fewer than
  /// two songs.
  Future<SavedList?> dailyMixList(String artist) async {
    final name = artist.trim();
    if (name.isEmpty) return null;
    final id = dailyMixId(name);
    final saved = _saved(id);
    if (saved != null) return saved;
    final found = await searchArtistSongs(name);
    if (found.length < 2) return null; // one song is not a mix
    final tracks = dailyMixOrder(found, name, dayStamp());
    return SavedList(
      id: id,
      title: dailyMixTitle(name),
      tracks: tracks,
      savedAt: DateTime.now().millisecondsSinceEpoch,
      source: 'own',
      artUrl: tracks.first.thumbnail,
    );
  }

  /// The genres for the Recommended playlists row, in THREE TIERS: the ones
  /// picked in onboarding, then the ones this listener's PLAYS imply, then the
  /// rest in the market's order — so there is always a full row, and somebody
  /// who skipped the wizard and plays nothing but hip-hop stops being shown
  /// Global Pop first.
  ///
  /// Picked beats played: a genre they ticked is a statement, a genre their
  /// plays imply is only evidence. Mirrors the website's RecommendedPlaylists.
  List<Genre> recGenres(SettingsService s, {int limit = 8}) {
    final here = genresFor(market());
    // A set literal keeps insertion order, so the tiers survive the dedupe.
    final lead = <String>{...s.tasteGenres, ...genresFromArtists(songs.playedArtistsNow)};
    final first = <Genre>[
      for (final id in lead) ...here.where((g) => g.id == id),
    ];
    final rest = here.where((g) => !lead.contains(g.id));
    return [...first, ...rest].take(limit).toList();
  }

  /// A Recommended playlist as a playlist — "Best of Punjabi": the library's
  /// copy when already saved (the listener's, with their edits), else a fresh,
  /// UNSAVED entry built from [tracks] (the genre's lead artists searched side
  /// by side — see RecommendedPlaylistsRow). Same open/save rules as a Daily
  /// Mix: tapping opens the playlist screen, listening (or Save) keeps it.
  SavedList? recPlaylistList(Genre g, List<Track> tracks) {
    final saved = _saved(recPlaylistId(g.id));
    if (saved != null) return saved;
    if (tracks.length < 2) return null;
    return SavedList(
      id: recPlaylistId(g.id),
      title: recPlaylistTitle(g.label),
      tracks: tracks,
      savedAt: DateTime.now().millisecondsSinceEpoch,
      source: 'own',
      artUrl: tracks.first.thumbnail,
    );
  }

  /// Keep a list WITHOUT playing it — the plain Save button on a Daily Mix
  /// tile or on an unsaved mix's playlist screen. Stored as-is (not counted as
  /// a play); a list already in the library is left alone.
  Future<void> keepList(SavedList entry) async {
    if (_saved(entry.id) != null) return;
    await _library.save(entry);
    await _loadLibrary();
    _scheduleSync();
  }

  /// The circular "artists" seed for the home + search screens, Spotify-style.
  /// Waterfall — the listener's habits, then taste, then a fallback:
  ///   1. Artists this device actually plays, recency-first, each with a cover
  ///      taken from one of their songs. Even a single play counts, so someone
  ///      with just one or two songs still sees artists built from them.
  ///   2. The onboarding taste artists, then the picked genres' artists.
  ///   3. One artist from each genre — real, diverse names — so a fresh install
  ///      is never empty (not the raw popular seeds like "trending"/"party").
  /// Fallback artists have no local cover; their circle falls back to a monogram.
  Future<List<({String name, String? art})>> artistCircles(
      SettingsService s, {int limit = 12}) async {
    // Candidates in priority order; dedupeArtists keeps the first of each name,
    // so a played artist (with a cover) beats a later art-less seed of the same.
    final profile = await taste();
    // A song's credit is often several names ("Anirudh Ravichander, Singer
    // Prabha"); each becomes its own artist, or a Daily Mix tile would carry
    // the whole credit and a search for it would find nothing.
    final played = <({String name, String? art})>[
      for (final e in await songs.history())
        for (final n in artistNames(e.artist)) (name: n, art: e.toTrack().thumbnail),
    ];
    // Best-loved first inside that tier, rather than whatever happened to play
    // last: a mix row should lead with the artists they come back to. A stable
    // sort, so equal scores keep their recency order.
    mergeSort<({String name, String? art})>(played,
        compare: (a, b) =>
            profile.scoreFor(b.name).compareTo(profile.scoreFor(a.name)));
    final cands = <({String name, String? art})>[
      // Artists the listener just searched/opened come first, so a fresh search
      // shows in the row right away (then their played artists, taste, genres).
      for (final r in await recentArtists.all()) (name: r.name, art: r.art),
      ...played,
      for (final a in s.tasteArtists) (name: a, art: null),
      for (final id in s.tasteGenres)
        for (final a in genreById(id, market())?.artists ?? const <String>[])
          (name: a, art: null),
      for (final g in genresFor(market()))
        if (g.artists.isNotEmpty) (name: g.artists.first, art: null),
    ];
    // An artist they keep skipping does not get a row of their own, however
    // often the player has passed through them.
    cands.removeWhere((c) => profile.isCooled(c.name));
    return dedupeArtists(cands, limit);
  }

  /// Play an arbitrary list of tracks as a queue from [startIndex] (a home
  /// "Made for you" / "Popular" shelf). Not saved as a list — rebuilt each time.
  Future<void> playTracks(List<Track> tracks,
      {int startIndex = 0, String? title, bool fromUser = true}) async {
    if (tracks.isEmpty) return;
    _sourceInput = null;
    _listTitle = title ?? 'For you';
    await handler.setQueue(tracks, startIndex: startIndex.clamp(0, tracks.length - 1));
    // A user-tapped shelf/artist plays now; the prepared manual queue follows.
    // Auto-radio (fromUser:false) must not re-insert a consumed queue.
    if (fromUser) _reapplyManualQueue();
    notifyListeners();
    if (fromUser) _openPlayer();
  }

  /// Play the Liked Songs as their own queue, in the order shown, from
  /// [startIndex]. Like On Repeat it isn't saved as a list — it's rebuilt from
  /// whatever the Liked view passes in.
  Future<void> playLiked(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    _sourceInput = likedId;
    _listTitle = 'Liked Songs';
    await handler.setQueue(tracks,
        startIndex: startIndex.clamp(0, tracks.length - 1));
    notifyListeners();
    _openPlayer();
  }

  /// Play a collection by its id — for the home-screen playlists widget, whose
  /// tap fires the id. Handles Liked (build its tracks from the like store) and
  /// any saved list including Mixes (openSaved re-imports a link list or plays an
  /// own list). A single by-id entry point so the widget never needs the source
  /// shape, and unknown ids are simply ignored.
  Future<void> playSavedById(String id) async {
    if (id == likedId) {
      final liked = await songs.liked();
      if (liked.isNotEmpty) {
        await playLiked([for (final s in liked) s.toTrack()]);
      }
      return;
    }
    final entry = _savedById(id);
    if (entry != null) await openSaved(entry);
  }

  /// The synthetic "Downloads" collection: every song available with no network
  /// — pinned downloads AND auto-cached plays — gathered from across the saved
  /// lists, deduped, newest lists first. It's not a saved list you can edit; it's
  /// a live view of what's on the device, so it surfaces when offline and never
  /// needs syncing. See [downloadsId].
  static const downloadsId = 'mehfil:downloads';
  List<Track> get offlineTracks {
    final seen = <String>{};
    final out = <Track>[];
    // Pinned lists first so a downloaded playlist's own order/metadata wins, then
    // the rest (Mixes, history-backed lists) for auto-cached one-offs.
    final lists = [
      ...savedLists.where((l) => _offlineListIds.contains(l.id)),
      ...savedLists.where((l) => !_offlineListIds.contains(l.id)),
    ];
    for (final l in lists) {
      for (final t in l.tracks) {
        final id = t.videoId;
        if (id == null || !seen.add(id)) continue;
        if (handler.audioCache.isCachedSync(id)) out.add(t);
      }
    }
    // Then any pinned song whose source list isn't loaded — an imported playlist
    // resolves its songs from the network, so offline its `tracks` are empty and
    // only the few songs another loaded list happened to carry showed, even with
    // the whole download on disk. List these from their remembered metadata so
    // the FULL backup appears offline, not a handful of it.
    for (final e in _pinnedTracks.entries) {
      if (!seen.add(e.key)) continue;
      if (handler.audioCache.isPinnedSync(e.key) ||
          handler.audioCache.isCachedSync(e.key)) {
        out.add(e.value);
      }
    }
    return out;
  }

  bool get hasOffline => offlineTracks.isNotEmpty;

  /// Play the whole Downloads collection as the queue, from [startIndex].
  Future<void> playOffline({int startIndex = 0}) async {
    final tracks = offlineTracks;
    if (tracks.isEmpty) return;
    _sourceInput = downloadsId;
    _listTitle = 'Downloads';
    await handler.setQueue(tracks,
        startIndex: startIndex.clamp(0, tracks.length - 1));
    notifyListeners();
    _openPlayer();
  }

  /// Shuffle-play the Downloads collection, same Spotify rule as the others.
  Future<void> playOfflineShuffled() async {
    final tracks = offlineTracks;
    if (tracks.isEmpty) return;
    handler.setShuffle(true);
    await playOffline(startIndex: tracks.length > 1 ? Random().nextInt(tracks.length) : 0);
  }

  static const recapId = 'mehfil:recap';

  /// Play ONE track as the Recap's own soundtrack — its own queue AND its own
  /// list identity, so it never inherits (and, on exit, never leaves behind) the
  /// list that was playing before it. Without this the single-song queue kept the
  /// previous list's name/id — "Downloads · 1 track" while Downloads held ten.
  Future<void> playRecapTrack(Track track) async {
    _sourceInput = recapId;
    _listTitle = 'Recap';
    await handler.setQueue([track], startIndex: 0);
    notifyListeners();
  }

  /// Leave the Recap: stop its song, EMPTY the queue (stop() alone left the lone
  /// track behind) and drop the recap identity, so Home shows no stale playing.
  Future<void> endRecap() async {
    if (_sourceInput != recapId) return; // something else took over — leave it
    await handler.clearQueue();
    _sourceInput = null;
    _listTitle = '';
    notifyListeners();
  }

  Future<void> seek(Duration to) => handler.seek(to);
  void moveTrack(int from, int to) {
    handler.moveTrack(from, to);
    notifyListeners();
    // Persist the new order to the saved list (promoting a link-formed one to
    // your own copy), so a reorder survives a sync and a refresh.
    unawaited(_persistQueueEdit());
  }

  void toggleShuffle() {
    handler.setShuffle(!handler.shuffle);
    notifyListeners();
  }

  /// off → all → one → off, the website's cycle.
  void cycleRepeat() {
    handler.setRepeat(RepeatMode.values[(handler.repeat.index + 1) % 3]);
    handler.refreshMediaState(); // update the notification's repeat icon
    notifyListeners();
  }

  Future<void> setSpeed(double speed) async {
    await handler.setSpeed(speed);
    notifyListeners();
  }

  double get volume => handler.player.volume;
  Future<void> setVolume(double v) async {
    await handler.player.setVolume(v.clamp(0.0, 1.0));
    notifyListeners();
  }

  // ── sleep timer ────────────────────────────────────────────────────────────
  // Stop playback after a set time (or at the end of the current song), the way
  // people fall asleep to music. A plain wall-clock Timer that pauses the same
  // engine everything else drives — no engine change.
  Timer? _sleepTimer;
  DateTime? _sleepFireAt; // when it will pause; for a live countdown in the UI

  /// True while a sleep timer is armed.
  bool get sleepActive => _sleepTimer?.isActive ?? false;

  /// How long until playback pauses, or null if no timer is set.
  Duration? get sleepRemaining {
    final at = _sleepFireAt;
    if (at == null) return null;
    final left = at.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Arm a countdown timer; [d] null cancels it. Pauses (does not stop) so the
  /// queue survives and a tap resumes where it left off.
  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    if (d == null || d <= Duration.zero) {
      _sleepTimer = null;
      _sleepFireAt = null;
    } else {
      _sleepFireAt = DateTime.now().add(d);
      _sleepTimer = Timer(d, () {
        handler.pause();
        _sleepTimer = null;
        _sleepFireAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  /// Stop at the end of the current song — timed to the audio remaining, so it
  /// lands on the track boundary without hooking the completion path.
  void setSleepAtEndOfTrack() {
    final dur = handler.player.duration;
    final pos = handler.player.position;
    if (dur == null) return;
    final left = dur - pos;
    setSleepTimer(left > Duration.zero ? left : const Duration(seconds: 1));
  }

  // ── resume where you left off ──────────────────────────────────────────────

  bool _restoring = false;

  /// Cold-start sequence: load the library and liked cache, resume the last
  /// session, and — with nothing to resume and exactly ONE saved playlist —
  /// open it by default, the way the website's home does. Cued, not played:
  /// nothing is forced to make sound on launch; the first tap starts it.
  Future<void> _bootstrap() async {
    await _loadLibrary();
    await _loadLikedCache();
    unawaited(_loadOfflineLists()); // which playlists are downloaded (badges)
    // The pinned-song metadata, so the offline library lists a whole download and
    // not just the songs a loaded list happens to carry. Load then backfill from
    // the (now-loaded) lists, then notify so the Downloads card shows the real
    // count. Fire-and-forget: offlineTracks reads the map live as it fills.
    unawaited(() async {
      await _loadPinnedTracks();
      await _reconcilePinnedTracks();
      notifyListeners();
    }());
    unawaited(warmRecommendations()); // cross-device On Repeat; fire-and-forget
    await _restoreSession();
    if (handler.tracks.isNotEmpty) return; // a session was restored
    if (savedLists.length != 1) return; // none, or a choice to make
    final only = savedLists.first;
    if (only.tracks.isEmpty) return; // account stub; needs a network re-import
    _sourceInput = only.id;
    _listTitle = only.label;
    final fresh = only.tracks.map((t) => Track.fromJson(t.toJson())).toList();
    _restoring = true;
    await handler.restore(fresh, 0, Duration.zero);
    _restoring = false;
    unawaited(songIndex.record(fresh, listTitle: only.label, listId: only.id));
    notifyListeners();
  }

  /// Re-cue the last saved session if the queue was LOST while backgrounded —
  /// Android can kill the audio-service foreground service during a long
  /// background PAUSE, which empties the in-memory queue, so the app came back
  /// to a "nothing playing" screen with no active song even though the session
  /// was saved. Called on resume; a no-op when the queue is still present (or
  /// none was saved), so it's cheap to call every time.
  Future<void> restoreIfLost() async {
    if (tracks.isNotEmpty) return;
    await _restoreSession();
  }

  /// After a LONG background, a paused audio source's stream URL (googlevideo /
  /// JioSaavn CDN) can have EXPIRED — resuming it errors, the song is marked
  /// unplayable and a single-song queue dead-ends to silence ("pressed play,
  /// nothing"). If the queue survived but the engine is paused after a long gap,
  /// drop the stale source so the next play re-resolves it fresh (toggle()
  /// re-loads an idle engine). No-op while actively playing (a live stream isn't
  /// stale), for a short gap, or with an empty queue (restoreIfLost covers that).
  Future<void> freshenAfterBackground(Duration awayFor) async {
    if (tracks.isEmpty || handler.player.playing) return;
    if (awayFor < const Duration(minutes: 30)) return;
    try {
      await handler.player.stop(); // → processingState idle → toggle() re-resolves
    } catch (_) {/* best-effort */}
  }

  Future<void> _restoreSession() async {
    final s = await _session.load();
    if (s == null || handler.tracks.isNotEmpty) return;
    _restoring = true;
    _sourceInput = s.sourceInput;
    _listTitle = s.listTitle;
    await handler.restore(
      s.tracks,
      s.index,
      Duration(milliseconds: s.positionMs),
    );
    _restoring = false;
    notifyListeners();
  }

  String _lastPersistedSong = '';

  /// Save the session the MOMENT the current song changes, not on the 3s
  /// debounce below. If the process dies right after a tap (a crash, the OS),
  /// the debounce never fired and the reopen restored the PREVIOUS queue — the
  /// song just picked was nowhere ("that song is not active"). De-duped by
  /// song+queue, so the buffering re-emits of the same item cost nothing.
  void _persistOnSongChange() {
    if (_restoring || tracks.isEmpty) return;
    final cur = current;
    final sig = '${cur?.videoId}|${cur?.title}|$currentIndex|${tracks.length}|$_sourceInput';
    if (sig == _lastPersistedSong) return;
    _lastPersistedSong = sig;
    _saveTimer?.cancel();
    unawaited(_persistSession());
  }

  /// Throttled: playback fires this often, and localStorage is not free.
  void _scheduleSave() {
    if (_restoring || tracks.isEmpty) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), _persistSession);
  }

  Future<void> _persistSession() async {
    if (tracks.isEmpty) return;
    await _session.save(Session(
      tracks: tracks,
      index: currentIndex,
      positionMs: handler.player.position.inMilliseconds,
      sourceInput: _sourceInput,
      listTitle: _listTitle,
    ));
  }

  // ── history & liked songs ──────────────────────────────────────────────────

  final Set<String> _likedIds = {};
  // Bumped whenever the liked SET changes (a toggle, or a sync that swaps ids at
  // an equal count) — the home "Songs you love" shelf refetches off this, not off
  // the count, so a same-size cross-device swap still refreshes it.
  int _likedVersion = 0;
  String? _lastHistoryId;
  Track? _lastPrewarmTrack; // dedup prewarm by the CURRENT track, not its index —
  // a new queue starting at the same index must still prewarm its 2nd song.
  Track? _resolvingId; // the null-videoId track we're resolving an id for
  Future<void> _loadLikedCache() async {
    final liked = await songs.liked();
    _likedIds
      ..clear()
      ..addAll(liked.map((e) => e.videoId));
    _likedVersion++; // the set may have changed at an equal count (a sync swap)
    notifyListeners();
  }

  /// Log the current song into history the first time it actually plays — once
  /// per song, not on every state tick.
  void _maybeRecordHistory() {
    if (!_audible) return; // count a Theater (video) play too, not just audio
    final t = current;
    if (t == null) return;

    // Pre-warm the NEXT song the moment THIS one is playing, so the queue
    // advances without the resolve lag. Done BEFORE anything that can return:
    // JioSaavn/imported songs play with a null videoId, and prewarming used to
    // sit past a gate on that, so those queues paid the full resolve on every
    // skip.
    // Deduped by the current TRACK (not its index) so it fires once per song and
    // still fires for a NEW queue that happens to start at the same index.
    // Pre-warm the EXACT next song the queue would advance to — the one a tap on
    // Next (or auto-advance) lands on, INCLUDING the last→first wrap under
    // Repeat-All that a plain forward scan misses (the "on the last song, the
    // next one wasn't prefetched, so switching lagged and the bar didn't reset
    // instantly" report). Warming it resolves its audio AND determines its type
    // (audio vs video-only) ahead of the tap, so the switch is instant — and if
    // it can't play right now (YouTube refusing, nothing on JioSaavn) the chain
    // marks it and warms the one after, so the advance never lands on a dead
    // song. See MehfilAudioHandler.prewarmNext.
    if (handler.nextPlayableIndex != null && !identical(t, _lastPrewarmTrack) && online) {
      _lastPrewarmTrack = t;
      unawaited(handler.prewarmNext());
    }

    // A JioSaavn/recommendation track plays with no videoId until a separate
    // YouTube search finds one — a search that is often refused outright. That
    // used to STOP here, so the song never reached history and could not be
    // liked. It is recorded under its name instead (see songKey), immediately
    // and offline; the id resolve still runs in the background, for the
    // metadata and so the entry files under the id if one turns up.
    if (t.videoId == null && online && !identical(t, _resolvingId)) {
      _resolvingId = t;
      unawaited(_resolveVideoId(t));
    }
    final id = songs.keyFor(t);
    if (id == null || id == _lastHistoryId) return;
    _lastHistoryId = id;
    /**
     * NOTIFY AFTER THE WRITE LANDS, NOT BEFORE IT.
     *
     * `record` awaits its own store load before it touches the map, so the
     * entry is not there yet when this method returns. Bumping the version
     * here used to make every history shelf re-read in the SAME tick and get
     * the list without this song — the song then appeared a play late.
     *
     * And it stuck, rather than correcting itself a moment later: the shelves
     * refetch only when `recVersion` CHANGES (a plain notify is ignored, which
     * is what stops a rebuild storm on every playback tick), so the stale
     * answer was the one they kept until the next different song.
     *
     * Chaining the bump onto the write costs nothing — it is still one notify
     * per new song — and the shelves now read a history that contains it.
     */
    unawaited(songs.record(t).then((_) {
      // A new song entered history — refresh the recommendation shelves (On
      // Repeat and "Because you listened to X") so they reflect this session,
      // not just what was there at launch. Once per new song, not a storm.
      _recVersion++;
      notifyListeners();
    }));
    // Any song played OUTSIDE a real saved collection collects into "Mixes" — a
    // search hit, an artist/shelf/radio song, a single-track link. NOT a song
    // played from a saved playlist, Liked Songs, Downloads, On Repeat or Mixes
    // itself (those have their own home and set _sourceInput to the list's id).
    // deduped per song by _maybeRecordHistory, so a queue doesn't spam it.
    final src = _sourceInput;
    final fromList = src == mixesId ||
        src == likedId ||
        src == downloadsId ||
        src == onRepeatId ||
        src == recapId || // a Recap preview snippet isn't a discovery to collect
        savedLists.any((e) => e.id == src);
    if (!fromList) unawaited(addToMixes(t));
  }

  /// True when the song filed under this KEY is liked — a stored entry's own
  /// key (see SongsService.keyFor), not necessarily a YouTube video id.
  bool isSongLiked(String? key) => key != null && _likedIds.contains(key);

  /// True when this track is liked — by video id where it has one, by name
  /// where it doesn't, so the heart is right for a catalogue song too.
  bool isTrackLiked(Track t) => isSongLiked(songs.keyFor(t));

  /// How many songs are liked — changes the instant a like/unlike lands, so a
  /// liked shelf can refetch immediately (and only then), not on every tick.
  int get likedCount => _likedIds.length;

  /// Changes whenever the liked SET changes (not just its size) — the liked home
  /// shelf keys its refetch on this so an equal-count swap still refreshes.
  int get likedVersion => _likedVersion;

  bool get isCurrentLiked {
    final t = current;
    return t != null && isTrackLiked(t);
  }

  Future<void> toggleLike(Track track) async {
    await songs.toggleLike(track);
    _taste = null; // a like is the strongest thing they ever say about an artist
    // Re-read rather than patching the set by hand: the store decides which key
    // the like landed on (id or name), and only it knows.
    await _loadLikedCache();
    handler.refreshMediaState(); // update the notification's like button
    _scheduleSync(); // a like now reaches the account (debounced), not only at 3am
  }

  Future<void> toggleLikeCurrent() async {
    final t = current;
    if (t != null) await toggleLike(t);
  }

  /// Remove a played song from history. The removal is a tombstone that syncs to
  /// the account and other devices (see SongsService.removeFromHistory).
  Future<void> removeFromHistory(String videoId) async {
    await songs.removeFromHistory(videoId);
    notifyListeners();
    _scheduleSync(); // the removal tombstone reaches the account (debounced)
  }

  /// Like/unlike any track.
  ///
  /// Kept as its own name because every heart in the app calls it, but it no
  /// longer WAITS for anything: a song with no videoId is liked under its name
  /// (see songKey), so the tap lands at once, offline, and whether or not
  /// YouTube ever answers. It used to hold the like until a videoId resolved
  /// and drop it silently when the resolve failed — which is what made the
  /// heart work only sometimes.
  Future<void> likeResolving(Track t) => toggleLike(t);

  /// Resolve a playing track's videoId in the background so history + likes (both
  /// videoId-keyed) can hold it. Repaints so the like button reflects it.
  Future<void> _resolveVideoId(Track t) async {
    try {
      await _resolver.ensureVideoId(t);
      if (t.videoId != null) {
        notifyListeners();
        handler.refreshMediaState();
      }
    } catch (_) {/* stays unrecorded until it resolves */}
  }

  /// Play a liked / history song straight off — jump to it if it's already in
  /// the queue, otherwise start it as a fresh one-song queue.
  Future<void> playSong(SongEntry song) async {
    final t = song.toTrack();
    // sameSong, not an id match: an entry filed under its NAME has no video id
    // to compare, and the copy of it in the queue may not have one either.
    final at = tracks.indexWhere((q) => sameSong(q, t));
    if (at >= 0) {
      await playAt(at);
      return;
    }
    _sourceInput = t.videoId;
    _listTitle = t.title;
    await handler.setQueue([t]);
    notifyListeners();
    _openPlayer();
  }

  // ── library ──────────────────────────────────────────────────────────────

  Future<void> _loadLibrary() async {
    savedLists = await _library.load();
    notifyListeners();
  }

  SavedList? _entry() {
    for (final e in savedLists) {
      if (e.id == _sourceInput) return e;
    }
    return null;
  }

  /// The saved entry for what's playing now — used to open a just-opened
  /// playlist's detail screen. A playlist is auto-remembered by [_remember], so
  /// this is non-null right after [open] resolves a multi-song link.
  SavedList? get currentList => _entry();

  /// Auto-remember an opened PLAYLIST so it's saved on-device (and syncs). Single
  /// tracks aren't kept here — they live in the song index; the heart saves one
  /// explicitly. A typed name and a pin survive replays; play count/recency bump.
  /// [source] is the kind of a list being kept for the FIRST time — an own
  /// list (a Daily Mix played from its detail screen) must be stored as 'own',
  /// or it would be re-read as a link, which its id is not.
  Future<void> _remember(String id, String title, List<Track> tracks,
      {String? source}) async {
    if (tracks.length <= 1 || id.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    SavedList? existing;
    for (final e in savedLists) {
      if (e.id == id) {
        existing = e;
        break;
      }
    }
    await _library.save(SavedList(
      id: id,
      title: title,
      tracks: tracks,
      savedAt: existing?.savedAt ?? now,
      name: existing?.name,
      pinned: existing?.pinned ?? false,
      source: existing?.source ?? source,
      playedAt: now,
      plays: (existing?.plays ?? 0) + 1,
    ));
    await _loadLibrary();
    _scheduleSync();
  }

  bool get canSave => tracks.isNotEmpty && _sourceInput != null;

  /// The heart. A playlist is already saved, so its heart means "pinned"; a
  /// single track's heart means "saved".
  bool get isSaved {
    final e = _entry();
    if (e == null) return false;
    return tracks.length > 1 ? e.pinned : true;
  }

  Future<void> saveCurrent() async {
    if (!canSave) return;
    final e = _entry();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (tracks.length > 1) {
      await _library.setPinned(_sourceInput!, !(e?.pinned ?? false));
    } else if (e != null) {
      await _library.remove(_sourceInput!);
    } else {
      await _library.save(SavedList(
        id: _sourceInput!,
        title: _listTitle.isEmpty ? 'Song' : _listTitle,
        artUrl: current?.artUrl,
        tracks: tracks,
        savedAt: now,
        playedAt: now,
        pinned: true,
      ));
    }
    await _loadLibrary();
    _scheduleSync();
  }

  // ── playlists the listener builds ─────────────────────────────────────────

  /// The saved list with this id, or null. A loop rather than
  /// `firstWhereOrNull`, which lives in package:collection and is not worth a
  /// dependency for three lines.
  SavedList? _saved(String id) {
    for (final e in savedLists) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// A new, empty playlist of their own. Returns its id so the caller can put
  /// a song straight into it.
  Future<String> createOwnList(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = newOwnId(now, _rand.nextDouble());
    await _library.save(SavedList(
      id: id,
      title: name.trim().isEmpty ? 'New playlist' : name.trim(),
      tracks: const [],
      savedAt: now,
      source: 'own',
    ));
    await _loadLibrary();
    _scheduleSync();
    return id;
  }

  /// Put a song on one, refusing one that is already there. See own_lists for
  /// what counts as the same song — it is not the title alone.
  /// Editing a link-formed list makes it YOUR copy — it is no longer a mirror
  /// of the link, so it becomes an own list, whose songs are stored and synced
  /// and never re-imported over your edits. Own lists pass through unchanged.
  SavedList _asEditable(SavedList e) => e.isOwn ? e : e.copyWith(source: 'own');

  Future<AddOutcome> addToOwnList(String id, Track track) async {
    var entry = _saved(id);
    if (entry == null) return AddOutcome.full;
    // A link-formed list must have its songs loaded BEFORE we turn it into your
    // own copy — otherwise converting a not-yet-loaded stub would drop the
    // link's songs and leave a one-song list.
    if (!entry.isOwn && entry.tracks.isEmpty) {
      await ensureListTracks(entry);
      entry = _saved(id);
      if (entry == null || entry.tracks.isEmpty) return AddOutcome.full;
    }
    if (ownHas(entry.tracks, track)) return AddOutcome.duplicate;
    if (entry.tracks.length >= ownTrackMax) return AddOutcome.full;
    // A copy, so nothing that plays this song later mutates the stored list.
    final next = [...entry.tracks, Track.fromJson(track.toJson())];
    await _library.save(_asEditable(entry).copyWith(tracks: next));
    await _loadLibrary();
    _scheduleSync();
    return AddOutcome.added;
  }

  /// The one auto-collected playlist for lone songs — same id as the website's
  /// MIXES_ID, so the two share it through sync.
  static const mixesId = 'mehfil:mixes';
  static const onRepeatId = 'mehfil:on-repeat';
  static const likedId = 'mehfil:liked';

  /// Collect a song played on its OWN (a search, or a link holding one track)
  /// into "Mixes", rather than letting it become a one-track playlist. Creates
  /// the list on first use; a duplicate or a full list is a no-op.
  Future<void> addToMixes(Track track) async {
    if (track.videoId == null && track.title.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = _saved(mixesId);
    if (existing != null) {
      if (ownHas(existing.tracks, track)) return;
      if (existing.tracks.length >= ownTrackMax) return;
      final next = [...existing.tracks, Track.fromJson(track.toJson())];
      await _library.save(existing.copyWith(tracks: next, playedAt: now));
    } else {
      await _library.save(SavedList(
        id: mixesId,
        title: 'Mixes',
        source: 'own',
        tracks: [Track.fromJson(track.toJson())],
        savedAt: now,
        playedAt: now,
      ));
    }
    await _loadLibrary();
    _scheduleSync();
  }

  Future<void> removeFromOwnList(String id, Track track) async {
    final entry = _saved(id);
    if (entry == null) return;
    final next = entry.tracks.where((t) => !sameSong(t, track)).toList();
    // Removing from a link-formed list makes it your own edited copy too, so the
    // removal sticks instead of coming back on the next re-import.
    await _library.save(_asEditable(entry).copyWith(tracks: next));
    await _loadLibrary();
    _scheduleSync();
  }

  Future<void> renameSaved(String id, String name) async {
    await _library.rename(id, name);
    await _loadLibrary();
    _scheduleSync();
  }

  Future<void> togglePin(String id) async {
    SavedList? e;
    for (final x in savedLists) {
      if (x.id == id) {
        e = x;
        break;
      }
    }
    await _library.setPinned(id, !(e?.pinned ?? false));
    await _loadLibrary();
    _scheduleSync();
  }

  Future<void> removeSaved(String id) async {
    await _library.remove(id);
    await _loadLibrary();
    _scheduleSync();
  }

  // ── sharing ──────────────────────────────────────────────────────────────

  // The shareable web link for each kind — the same URL the share text carries,
  // exposed so the share sheet can also offer "Copy link".
  /// A Mehfil link for what's playing — see [linkForList]. The queue's source
  /// (a pasted URL) travels hidden in the bundle; a searched or built queue
  /// travels as its songs.
  Future<String> linkForCurrent() => linkForList(SavedList(
        id: _sourceInput ?? '',
        title: _listTitle.isEmpty ? 'Playlist' : _listTitle,
        tracks: handler.tracks,
        savedAt: 0,
      ));
  String linkForTrack(Track track) {
    final id = track.videoId;
    if (id != null && id.isNotEmpty) return '${AppConfig.backendUrl}/?v=$id';
    // NO VIDEO ID IS THE NORMAL CASE, not the edge one. A song from the
    // catalogue only gets one if a separate YouTube search finds it, and for
    // the older songs it usually does not — so "Pyar Kiya To Darna Kya … —
    // playing on Mehfil" was sent out with a link to the front page, which is
    // not a share of that song at all. It travels by NAME instead, which both
    // the app and the website resolve on arrival exactly as picking it out of a
    // search does. The song is named; where the audio comes from is not.
    final title = track.title.trim();
    if (title.isEmpty) return AppConfig.backendUrl;
    final by = (track.artist ?? '').trim();
    return '${AppConfig.backendUrl}/?song=${Uri.encodeComponent(title)}'
        '${by.isEmpty ? '' : '&by=${Uri.encodeComponent(by)}'}';
  }

  /// A Mehfil link for a list that NEVER shows where the songs come from. It
  /// used to be our address with the raw source URL on the next line, which put
  /// a third party's name in every share. Now the list travels inside the same
  /// opaque bundle "share all playlists" uses — a short `?s=code` when signed
  /// in, else a self-contained `?bundle=` — and opening it, on the web or in the
  /// app, saves the list and plays it. The bare app link when there is nothing
  /// to carry (an empty local list).
  Future<String> linkForList(SavedList entry) => _bundleLink([entry]);

  /// The share link for [lists]: a short `?s=code` when signed in — stored
  /// whole, so a built list keeps every song (up to 1000) — else the
  /// self-contained `?bundle=`, capped at 100 songs per built list to stay
  /// pasteable. The bare app link when there is nothing to carry.
  Future<String> _bundleLink(List<SavedList> lists) async {
    final full = encodePlaylistBundle(lists, maxTracks: 1000);
    if (decodePlaylistBundle(full).isEmpty) return AppConfig.backendUrl;
    final code = await sync?.createShare(full);
    return code != null
        ? '${AppConfig.backendUrl}/?s=$code'
        : '${AppConfig.backendUrl}/?bundle=${encodePlaylistBundle(lists)}';
  }
  String linkForApp() => AppConfig.backendUrl;
  String linkForJam(String code) => '${AppConfig.backendUrl}/?jam=$code';

  /// Share what's playing — a Mehfil link only (see [linkForList]).
  Future<void> shareCurrent({String? imagePath}) async {
    final track = current;
    final what = track?.title ?? (_listTitle.isEmpty ? 'this' : '"$_listTitle"');
    final link = await linkForCurrent();
    await SharePlus.instance.share(ShareParams(
        text: 'Listening to $what on Mehfil — $link',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// Share ONE specific song (from a "…" menu), which may not be what's
  /// playing — so it links to that song on the web (`/?v=<id>`), not the queue.
  Future<void> shareTrack(Track track, {String? imagePath}) async {
    final who = (track.artist ?? '').isNotEmpty ? ' by ${track.artist}' : '';
    await SharePlus.instance.share(ShareParams(
        text: '${track.title}$who — playing on Mehfil. ${linkForTrack(track)}',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// Share LYRICS — the picked lines, the song, and the link, with the Mehfil
  /// card as the image.
  Future<void> shareLyrics(Track track, List<String> lines, {String? imagePath}) async {
    final who = (track.artist ?? '').isNotEmpty ? ' — ${track.artist}' : '';
    await SharePlus.instance.share(ShareParams(
        text: '${lines.join('\n')}\n\n${track.title}$who\nListen on Mehfil — ${linkForTrack(track)}',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// The link that opens an artist in Mehfil (the app as a deep link, the web as
  /// ?artist=).
  String linkForArtist(String name) =>
      '${AppConfig.backendUrl}/?artist=${Uri.encodeComponent(name)}';

  /// Share an artist — a MEHFIL card image (when [imagePath] is given) plus a
  /// link that opens their songs. Kept identical to the web's artist share so it
  /// reads the same everywhere.
  Future<void> shareArtist(String name, {String? imagePath}) async {
    await SharePlus.instance.share(ShareParams(
        text: '🎤 $name on Mehfil — open the link and their songs play start to finish, '
            'on one quiet screen.\n\n${linkForArtist(name)}',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// Share a saved playlist from the library / home tab.
  Future<void> shareList(SavedList entry, {String? imagePath}) async {
    final link = await linkForList(entry);
    await SharePlus.instance.share(ShareParams(
        text: 'Listen to "${entry.label}" on Mehfil — $link',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// Share the app itself — just the web link, plus the card image when given.
  Future<void> shareApp({String? imagePath}) async {
    await SharePlus.instance.share(ShareParams(
        text: 'Mehfil — play any playlist, start to finish, with background'
            ' audio. ${linkForApp()}',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// A single link that carries ALL your playlists. Signed in, the bundle is
  /// stored under a short code and the link is `?s=code` (short and tidy);
  /// otherwise it falls back to the self-contained `?bundle=` link, which works
  /// with no account but is long.
  /// Every saved list — pasted links, Spotify, Mixes, built lists — in one link.
  Future<String> buildShareAllUrl() => _bundleLink(savedLists);

  Future<void> shareAllPlaylists({String? imagePath}) async {
    final n = savedLists.length;
    final url = await buildShareAllUrl();
    await SharePlus.instance.share(ShareParams(
        text: 'My $n Mehfil playlist${n == 1 ? '' : 's'} — open this to copy them'
            ' all in one go: $url',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// The share LINK for Liked Songs — a bundle that carries every liked song, so
  /// opening it recreates them in the recipient's library. Signed in → a short
  /// `?s=` code; else the self-contained `?bundle=`. Null when nothing is liked.
  /// Treats Liked like any own list; rides the same bundle transport as "Share
  /// all". Exposed so the share sheet's "Copy link" can use it.
  Future<String?> likedShareUrl() async {
    final liked = await songs.liked();
    if (liked.isEmpty) return null;
    final list = SavedList(
      id: 'mehfil:liked-share',
      title: 'Liked Songs',
      tracks: liked.map((e) => e.toTrack()).toList(),
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    return linkForList(list);
  }

  /// The OS-share step for Liked Songs — the share sheet's onShare handler, given
  /// the rendered card image. Returns false when nothing is liked.
  Future<bool> shareLikedSongs({String? imagePath}) async {
    final url = await likedShareUrl();
    if (url == null) return false;
    await SharePlus.instance.share(ShareParams(
        text: 'My Liked Songs on Mehfil — open this to get them all: $url',
        files: imagePath != null ? [XFile(imagePath)] : null));
    return true;
  }

  /// Share a jam room's code (and its join link), with the card image when given.
  Future<void> shareJam(String code, {String? imagePath}) async {
    await SharePlus.instance.share(ShareParams(
        text: 'Join my Mehfil jam — same song, same second. Code $code'
            '\n${linkForJam(code)}',
        files: imagePath != null ? [XFile(imagePath)] : null));
  }

  /// The bundle behind a short-link code (`?s=`), or null when it can't be read.
  Future<String?> fetchShareBundle(String code) async => sync?.fetchShare(code);

  /// Import every playlist from a shared bundle into this library. Source lists
  /// are saved as reopenable stubs; own lists are recreated with their songs.
  /// Skips ones already present. Returns how many were newly added.
  Future<int> importPlaylistBundle(String b64) async {
    final lists = decodePlaylistBundle(b64);
    if (lists.isEmpty) return 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    var added = 0;
    for (final b in lists) {
      if (b.url != null) {
        if (savedLists.any((l) => l.id == b.url)) continue;
        await _library.save(SavedList(id: b.url!, title: b.title, tracks: const [], savedAt: now));
        added++;
      } else if (b.tracks.isNotEmpty) {
        // Don't duplicate a same-named own list on a repeat open of the link.
        if (savedLists.any((l) => l.isOwn && l.label == b.title)) continue;
        final id = await createOwnList(b.title);
        for (final t in b.tracks) {
          await addToOwnList(id, t);
        }
        added++;
      }
    }
    await _loadLibrary();
    _scheduleSync();
    return added;
  }

  // ── downloads ──────────────────────────────────────────────────────────────

  /// Fills in each Spotify-imported song's own cover, in the background — the
  /// import carries one playlist picture for all of them, so without this every
  /// row shows the same image. Looked up by Spotify track id in batches; the
  /// track objects are mutated in place and the UI is nudged as covers land.
  Future<void> _hydrateSpotifyArt() async {
    final ids = handler.tracks
        .where((t) => t.sid != null && t.sid!.isNotEmpty)
        .map((t) => t.sid!)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    for (var i = 0; i < ids.length; i += 20) {
      final batch = ids.sublist(i, i + 20 > ids.length ? ids.length : i + 20);
      final art = await _api.spotifyArt(batch);
      if (art.isEmpty) continue;
      var changed = false;
      for (final t in handler.tracks) {
        final url = t.sid == null ? null : art[t.sid];
        if (url != null && url.isNotEmpty && t.artUrl != url) {
          t.artUrl = url;
          changed = true;
        }
      }
      if (changed) notifyListeners();
    }
  }

  /// Fetch each Spotify track's own cover for a SAVED list that was just expanded
  /// (not played), and persist them — otherwise an imported list's rows show a
  /// music-note until it is played, since [_hydrateSpotifyArt] only fills the
  /// live queue. A YouTube list needs none of this (its rows derive art from the
  /// video id), so a list with no Spotify ids is a no-op.
  Future<void> _hydrateSavedListArt(String listId) async {
    SavedList? list;
    for (final e in savedLists) {
      if (e.id == listId) {
        list = e;
        break;
      }
    }
    if (list == null) return;
    final ids = list.tracks
        .where((t) => t.sid != null && t.sid!.isNotEmpty)
        .map((t) => t.sid!)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    var changed = false;
    for (var i = 0; i < ids.length; i += 20) {
      final batch = ids.sublist(i, i + 20 > ids.length ? ids.length : i + 20);
      final art = await _api.spotifyArt(batch);
      for (final t in list.tracks) {
        final url = t.sid == null ? null : art[t.sid];
        if (url != null && url.isNotEmpty && t.artUrl != url) {
          t.artUrl = url;
          changed = true;
        }
      }
    }
    if (changed) {
      await _library.save(list.copyWith(tracks: list.tracks));
      await _loadLibrary();
    }
  }

  /// The download in progress, so its sheet can be reopened from the banner and
  /// it survives the sheet being dismissed. Null when nothing is downloading.
  DownloadManager? downloads;

  /// The current EXPORT ("Download to device") run, so a second export appends
  /// into the same list instead of starting a separate one. Null once it ends.
  DownloadManager? exportRun;

  /// Runs every item in [mgr] to an on-device file, one at a time, updating each
  /// item's status/progress as it goes so any watching UI stays live. Honours
  /// per-item and cancel-all flags, and never hangs (the resolver bounds each
  /// step). Offline marks everything failed rather than pretending to try.
  // Offline backups and exports are INDEPENDENT and run concurrently on their own
  // fields (`downloads` vs `exportRun`), so an export isn't stuck behind a long
  // playlist backup. Within each KIND, runs still chain one-at-a-time so two of
  // the same kind don't clobber their shared field.
  Future<void> _offlineChain = Future.value();
  Future<void> _exportChain = Future.value();
  Future<void> runDownloads(DownloadManager mgr) {
    if (mgr.forOffline) {
      final next = _offlineChain.then((_) => _runDownloads(mgr));
      _offlineChain = next.catchError((_) {});
      return next;
    }
    final next = _exportChain.then((_) => _runDownloads(mgr));
    _exportChain = next.catchError((_) {});
    return next;
  }

  /// Hold while offline so a download PAUSES and resumes when the connection
  /// returns, rather than failing. Returns false if the run/song was cancelled
  /// while waiting. Polls `online` (which tracks connectivity live).
  Future<bool> _pauseWhileOffline(DownloadManager mgr, DlItem it) async {
    if (online) return true;
    while (!online) {
      if (mgr.cancelledAll || it.cancel) return false;
      it.status = DlStatus.queued;
      it.progress = 0;
      mgr.notify();
      await Future.delayed(const Duration(seconds: 2));
    }
    it.status = DlStatus.downloading;
    mgr.notify();
    return true;
  }

  Future<void> _runDownloads(DownloadManager mgr) async {
    // Offline runs own `downloads` (the playlist-card ring reads it); exports own
    // `exportRun` (set by downloadFlow). Keep them apart so neither clobbers the
    // other's live state.
    if (mgr.forOffline) downloads = mgr;
    notifyListeners();
    // Set when a download resolved a videoId onto an imported track, so the
    // list is re-saved with those ids for offline playback (see below).
    var libDirty = false;
    // Keep the CPU awake for the whole run, so backing up a playlist keeps going
    // with the screen off or the app in the background instead of stalling when
    // the device idles. Released in the finally, whatever the outcome.
    try {
      await WakelockPlus.enable();
    } catch (_) {/* unsupported platform — the download just runs unlocked */}
    try {
      // Offline is no longer a failure — the run PAUSES per song (see
      // _pauseWhileOffline) and resumes when the connection returns.
      final dir = Directory('${(await getTemporaryDirectory()).path}/downloads');
      await dir.create(recursive: true);
      // Pre-mark what's ALREADY backed up — a re-run after a cancel, or songs
      // cached from another list — so the ring shows the right count from the
      // first frame (not 0/N then a jump), and re-pin them so they stay this
      // list's download without a needless re-download.
      if (mgr.forOffline) {
        for (final it in mgr.items) {
          final id = it.track.videoId;
          if (id != null && await handler.audioCache.isCached(id)) {
            await handler.audioCache.pin(id);
            _rememberPinned(it.track);
            it.status = DlStatus.done;
            it.path = (await handler.audioCache.fileFor(id)).path;
          }
        }
        mgr.notify();
      }
      // Index-based, and re-reads length each turn, so songs appended mid-run
      // (a second Download into the same view) are picked up.
      for (var i = 0; i < mgr.items.length; i++) {
        final it = mgr.items[i];
        if (mgr.cancelledAll) break;
        if (it.status == DlStatus.done) continue; // already backed up (pre-pass)
        if (it.cancel) {
          it.status = DlStatus.cancelled;
          mgr.notify();
          continue;
        }
        // Wait here if we're offline before even starting this song.
        if (!await _pauseWhileOffline(mgr, it)) {
          it.status = DlStatus.cancelled;
          mgr.notify();
          continue;
        }
        it.status = DlStatus.downloading;
        it.progress = 0;
        mgr.notify();
        // Matching a title to a video can hang on a bad network — bound it.
        var id = it.track.videoId;
        if (id == null) {
          id = await _resolver
              .ensureVideoId(it.track)
              .timeout(const Duration(seconds: 20), onTimeout: () => null);
          if (id == null) {
            it.status = DlStatus.failed;
            mgr.notify();
            continue;
          }
          // Write the resolved id back onto the (shared) saved-list track and
          // persist below, so an imported song — which arrives with no videoId —
          // can be FOUND in the cache offline. Without this a downloaded Spotify
          // song had its file keyed by an id the offline track never knew, so it
          // couldn't play with no connection.
          it.track.videoId = id;
          libDirty = true;
        }
        // Offline downloads land in the audio cache (keyed by videoId, no
        // extension) so playback reads them with no network; export downloads
        // go to a temp file the share sheet hands out.
        final file = mgr.forOffline
            ? await handler.audioCache.fileFor(id)
            : File('${dir.path}/${_safeName(it.track.title)}.${it.video ? 'mp4' : 'm4a'}');
        // Already downloaded (in another list, or a re-run)? Skip the fetch.
        if (mgr.forOffline && await handler.audioCache.isCached(id) && await file.exists()) {
          await handler.audioCache.pin(id);
          _rememberPinned(it.track);
          it.status = DlStatus.done;
          it.path = file.path;
          mgr.notify();
          continue;
        }
        void reportProgress(double p) {
          it.progress = p;
          mgr.notify();
        }

        bool isCancelled() => it.cancel || mgr.cancelledAll;

        bool ok;
        // Audio (offline saves AND audio exports) goes through JioSaavn's fast
        // CDN first; only a song JioSaavn lacks — or a video export — uses the
        // slow on-device YouTube path. A HARD outer timeout means one stuck song
        // can NEVER block the whole run (which is what stalled a backup at song
        // one when it was a YouTube-only live version JioSaavn didn't have): it
        // fails and the next song begins. A throw fails just that song too.
        final wantVideo = !mgr.forOffline && it.video;
        final vid = id; // non-null here; a local so the closure keeps that
        Future<bool> attempt() async {
          if (!wantVideo) {
            final jsUrl = await handler
                .jioSaavnAudioUrl(it.track)
                .timeout(const Duration(seconds: 15), onTimeout: () => null);
            if (jsUrl != null) {
              return _resolver.downloadUrlTo(jsUrl, file,
                  cancelled: isCancelled, onProgress: reportProgress);
            }
          }
          return _resolver.downloadTo(vid, file,
              video: wantVideo,
              quality: it.quality,
              cancelled: isCancelled,
              onProgress: reportProgress);
        }

        // Attempt, retrying when the failure was a lost connection: pause until
        // it's back, then try this same song again (a download that dropped
        // mid-stream shouldn't count as failed). A genuine failure while ONLINE
        // is final.
        ok = false;
        while (true) {
          try {
            ok = await attempt().timeout(
              Duration(seconds: wantVideo ? 300 : 90),
              onTimeout: () {
                return false;
              },
            );
          } catch (e) {
            ok = false;
          }
          if (ok || isCancelled() || online) break;
          // Dropped offline mid-download → wait for reconnect and retry.
          if (!await _pauseWhileOffline(mgr, it)) break;
        }
        if (ok) {
          if (mgr.forOffline) {
            await handler.audioCache.markCached(id);
            await handler.audioCache.pin(id);
            _rememberPinned(it.track);
            // A song just became available offline — tell the controller's own
            // listeners (not just the download sheet) so the home Downloads card
            // and its count appear/update the moment this song lands, instead of
            // only when the whole run ends.
            notifyListeners();
          }
          it.status = DlStatus.done;
          it.path = file.path;
        } else {
          it.status = (it.cancel || mgr.cancelledAll) ? DlStatus.cancelled : DlStatus.failed;
        }
        mgr.notify();
      }
    } finally {
      // Persist any videoIds the download resolved onto imported tracks, so those
      // songs are findable in the cache offline (the list is saved with the ids
      // now filled in). Best-effort — never fail a completed download over this.
      if (libDirty && mgr.listId != null) {
        try {
          final list =
              savedLists.where((e) => e.id == mgr.listId).cast<SavedList?>().firstWhere(
                    (e) => true,
                    orElse: () => null,
                  );
          if (list != null) {
            await _library.save(list.copyWith(tracks: list.tracks));
            await _loadLibrary();
          }
        } catch (_) {/* the ids are still set in memory for this session */}
      }
      // A list is "downloaded" once all its songs are cached offline. Record it
      // only when the run genuinely completed the set, so a cancelled/partial
      // run doesn't flip the badge on.
      if (mgr.forOffline && mgr.listId != null) {
        if (mgr.items.isNotEmpty && mgr.items.every((i) => i.status == DlStatus.done)) {
          _offlineListIds.add(mgr.listId!);
          _offlineListSongs[mgr.listId!] =
              mgr.items.map((i) => i.track.videoId).whereType<String>().toList();
          await _persistOfflineLists();
        }
      }
      // Save the metadata for whatever this run pinned, so a partial (or fully
      // cancelled) backup still lists its downloaded songs offline.
      if (mgr.forOffline) await _persistPinnedTracks();
      if (mgr.forOffline) {
        if (identical(downloads, mgr)) downloads = null;
      } else {
        if (identical(exportRun, mgr)) exportRun = null;
      }
      notifyListeners();
      try {
        await WakelockPlus.disable();
      } catch (_) {/* nothing acquired, or already released */}
    }
  }

  // ── offline downloads (Spotify-style, manual, alongside the auto-cache) ──────
  /// Saved lists the listener has downloaded for offline, persisted so the badge
  /// survives a restart. The songs themselves are pinned in the audio cache.
  final Set<String> _offlineListIds = {};
  bool isListDownloaded(String id) => _offlineListIds.contains(id);

  /// Which songs each downloaded list pinned (listId → its videoIds), persisted
  /// so removing one download deletes exactly that list's songs and keeps any
  /// another download still needs — even offline, when a list's own `tracks`
  /// haven't resolved from the network. Building the keep-set from in-memory
  /// `list.tracks` silently deleted a still-downloaded imported list's audio on a
  /// cold start (its tracks were empty, so its shared songs looked unneeded).
  final Map<String, List<String>> _offlineListSongs = {};

  /// Metadata (title/artist/art) for every song pinned offline, keyed by videoId.
  /// The offline library lists songs by intersecting the cache with saved-list
  /// Track objects — but an imported playlist resolves its songs from the network,
  /// so offline its `tracks` are empty and only a handful (songs another loaded
  /// list happened to carry) showed, even with the whole playlist on disk. This
  /// remembers each pinned song's own metadata so the full download lists offline.
  /// Persisted alongside the offline-list badges; reconciled from loaded lists.
  final Map<String, Track> _pinnedTracks = {};

  Future<void> _loadPinnedTracks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('mehfil.offline.tracks');
      if (raw == null) return;
      for (final e in (jsonDecode(raw) as List)) {
        final t = Track.fromJson(e as Map<String, dynamic>);
        if (t.videoId != null) _pinnedTracks[t.videoId!] = t;
      }
    } catch (_) {/* none yet */}
  }

  Future<void> _persistPinnedTracks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mehfil.offline.tracks',
          jsonEncode(_pinnedTracks.values.map((t) => t.toJson()).toList()));
    } catch (_) {/* ignore */}
  }

  /// Remember a freshly-pinned song's metadata so it lists offline. Overwrites,
  /// so a corrected cover/title wins (same freshest-wins rule as the songs store).
  void _rememberPinned(Track t) {
    final id = t.videoId;
    if (id == null || id.isEmpty) return;
    _pinnedTracks[id] = t;
  }

  /// Backfill metadata for songs pinned before this existed (or on another
  /// device): any loaded saved-list track that's pinned gets remembered. Cheap,
  /// runs after a library load while the lists actually carry their tracks.
  Future<void> _reconcilePinnedTracks() async {
    try {
      await handler.audioCache.ensureLoaded(); // isPinnedSync needs the id sets
      var changed = false;
      var listsChanged = false;
      for (final l in savedLists) {
        // Backfill the per-list song record for a download made before it existed,
        // so a later removal deletes the right files and keeps shared ones.
        if (_offlineListIds.contains(l.id) &&
            _offlineListSongs[l.id] == null &&
            l.tracks.isNotEmpty) {
          _offlineListSongs[l.id] =
              l.tracks.map((t) => t.videoId).whereType<String>().toList();
          listsChanged = true;
        }
        for (final t in l.tracks) {
          final id = t.videoId;
          if (id == null || id.isEmpty) continue;
          if (!handler.audioCache.isPinnedSync(id)) continue;
          if (_pinnedTracks[id] == null) {
            _pinnedTracks[id] = t;
            changed = true;
          }
        }
      }
      if (changed) await _persistPinnedTracks();
      if (listsChanged) await _persistOfflineLists();
    } catch (_) {/* best-effort */}
  }

  Future<void> _loadOfflineLists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _offlineListIds
        ..clear()
        ..addAll(prefs.getStringList('mehfil.offline.lists') ?? const []);
      final raw = prefs.getString('mehfil.offline.listSongs');
      if (raw != null) {
        _offlineListSongs.clear();
        (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) {
          _offlineListSongs[k] = (v as List).map((e) => e.toString()).toList();
        });
      }
    } catch (_) {/* none yet */}
  }

  Future<void> _persistOfflineLists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('mehfil.offline.lists', _offlineListIds.toList());
      await prefs.setString(
          'mehfil.offline.listSongs', jsonEncode(_offlineListSongs));
    } catch (_) {/* ignore */}
  }

  /// Take a saved list offline: download every song into the pinned cache, in
  /// order, reusing the same background run + progress UI as an export download.
  /// Returns the manager so the caller can show its live list.
  DownloadManager downloadListOffline(String listId, List<Track> tracks) {
    final mgr = DownloadManager(tracks, video: false, forOffline: true, listId: listId);
    unawaited(runDownloads(mgr));
    return mgr;
  }

  /// Save ONE song for offline, from the song menu — pinned in the cache like a
  /// downloaded playlist's, so it plays with no connection. No list badge (it
  /// isn't a whole list), just the song kept.
  DownloadManager downloadSongOffline(Track track) {
    final mgr = DownloadManager([track], video: false, forOffline: true);
    unawaited(runDownloads(mgr));
    return mgr;
  }

  /// Cancel a whole download run AND drop it from the card/banner at once, so the
  /// playlist card's progress ring reverts to its normal button immediately. The
  /// run loop only nulls `downloads` after the in-flight song's stream aborts, and
  /// [DownloadManager.cancelAll] notifies just the manager — so the ring (whose
  /// branch is chosen on a CONTROLLER notify) hung until then, reading as "cancel
  /// did nothing". Tearing down here makes cancel instant; the background loop
  /// unwinds harmlessly (downloads already null → its late notify is a no-op).
  void cancelDownloads(DownloadManager mgr) {
    mgr.cancelAll();
    if (identical(downloads, mgr)) downloads = null;
    if (identical(exportRun, mgr)) exportRun = null;
    notifyListeners();
  }

  /// Remove a downloaded list: unpin and delete its songs' cached files (unless
  /// another downloaded list still needs them), and clear the badge.
  Future<void> removeListDownload(String listId, List<Track> tracks) async {
    _offlineListIds.remove(listId);
    // This list's songs from the persisted per-list record (offline-safe), or the
    // passed tracks as a fallback for a list downloaded before the record existed.
    final mine = _offlineListSongs.remove(listId) ??
        tracks.map((t) => t.videoId).whereType<String>().toList();
    await _persistOfflineLists();
    // A song only truly leaves the cache if no OTHER downloaded list holds it —
    // read from the persisted per-list records, not in-memory list.tracks (empty
    // for an imported list that hasn't resolved this session, which would let a
    // removal delete songs another download still needs).
    final keep = <String>{};
    for (final ids in _offlineListSongs.values) {
      keep.addAll(ids);
    }
    for (final id in mine) {
      if (!keep.contains(id)) {
        await handler.audioCache.remove(id);
        _pinnedTracks.remove(id);
      }
    }
    await _persistPinnedTracks();
    notifyListeners();
  }

  /// Remove one song from offline — the manual counterpart to the automatic
  /// backup. Evicts its cached bytes (auto-cached or pinned) so it no longer
  /// shows in Downloads and won't play offline; the song itself is untouched.
  Future<void> removeSongOffline(Track track) async {
    final id = track.videoId;
    if (id == null) return;
    await handler.audioCache.remove(id);
    _pinnedTracks.remove(id);
    await _persistPinnedTracks();
    notifyListeners();
  }

  /// Clear ALL offline data in one go — every downloaded/auto-cached song AND the
  /// playlist download badges — then notify, so every surface (the Downloads
  /// card, playlist ticks, the queue, offline-mode gating) updates together and
  /// nothing is left showing "saved" with no file behind it.
  Future<void> clearAllOffline() async {
    await handler.audioCache.clearAll();
    _offlineListIds.clear();
    _offlineListSongs.clear();
    await _persistOfflineLists();
    _pinnedTracks.clear();
    await _persistPinnedTracks();
    notifyListeners();
  }

  static String _safeName(String s) {
    final cleaned = s.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
    final capped = cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
    return capped.isEmpty ? 'mehfil-song' : capped;
  }

  // ── input parsing (mirrors the website's lib/yt parsing) ──────────────────


  static final _idRe = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final _wordRe = RegExp(r'^[A-Za-z]+$');
  static final _listRe = RegExp(r'[?&]list=([A-Za-z0-9_-]+)');
  static final _vRe = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})');
  static final _shortRe = RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})', caseSensitive: false);
  // A video id in the PATH, not a `v=` query: a Short, the embed/old-watch paths
  // and a premiere/live URL — `/shorts/…`, `/embed/…`, `/v/…`, `/live/…`. YouTube
  // now hands these out as readily as `watch?v=`, and a Shorts/embed link carried
  // no `v=`, so it was rejected as "not a link" and searched for as text instead.
  static final _pathVidRe = RegExp(r'/(?:shorts|embed|live|v)/([A-Za-z0-9_-]{11})');

  /// YouTube Music playlist links prefix the id with `VL`
  /// (`music.youtube.com/playlist?list=VLPL…`). Enumeration wants the bare id.
  static String _stripVL(String id) =>
      id.length > 2 && id.startsWith('VL') ? id.substring(2) : id;

  static final _importHostRe = RegExp(
    // `(^|\.)music\.apple\.com` already covers geo./embed./beta. subdomains;
    // `itunes\.apple\.com` is Apple's separate legacy host (same import path).
    // Anchored ($) and matched against the URL HOST, not the whole string, so a
    // search like "best of gaana.com songs" isn't force-routed to /api/import.
    r'(^|\.)(spotify\.com|music\.apple\.com|itunes\.apple\.com|jiosaavn\.com|gaana\.com|deezer\.com)$',
    caseSensitive: false,
  );

  static final _ytHostRe = RegExp(
    r'(^|\.)(youtube\.com|youtu\.be|youtube-nocookie\.com)$',
    caseSensitive: false,
  );

  /// Lists that have no fixed, public track list, so we never try to open them:
  /// Watch Later, Liked (LL), uploads (UL), Liked Music (LM).
  static const _closedLists = {'WL', 'LL', 'UL', 'LM'};

  /// The host of a pasted URL (www-stripped), or null if [s] isn't a URL. Lets
  /// host checks run against the HOST rather than anywhere in the string — so a
  /// stray "spotify.com" in a search phrase, or a non-YouTube `/embed/` id,
  /// isn't mistaken for a link. Bare (scheme-less) hosts are parsed too.
  static String? _hostOf(String s) {
    final t = s.trim();
    var uri = Uri.tryParse(t);
    if (uri != null && uri.host.isEmpty) uri = Uri.tryParse('https://$t');
    final h = uri?.host ?? '';
    return h.isEmpty ? null : h.replaceFirst(RegExp(r'^www\.'), '');
  }

  bool _isImportLink(String s) {
    if (s.startsWith('spotify:')) return true;
    final host = _hostOf(s);
    return host != null && _importHostRe.hasMatch(host);
  }

  String _titleFromInput(String s) {
    if (s.contains('spotify')) return 'Spotify playlist';
    if (s.contains('apple')) return 'Apple Music';
    if (s.contains('jiosaavn')) return 'Playlist';
    if (s.contains('gaana')) return 'Gaana';
    if (s.contains('deezer')) return 'Deezer';
    return 'Playlist';
  }

  static final _mixListRe = RegExp(r'[?&]list=(RD[A-Za-z0-9_-]+)');
  // A YouTube "My Mix" is `RDMM` + the 11-char seed video; a plain auto-mix is
  // `RD` + the seed. Accept the optional `MM` so a stored My-Mix id (which keeps
  // only the RD id, no `v=`) still yields its seed instead of falling through to
  // a text search — the "Nothing was found" a re-opened My Mix used to give.
  static final _rdSeedRe = RegExp(r'^RD(?:MM)?([A-Za-z0-9_-]{11})$');

  /// A mix needs its RD id and the seed video it's built around. The seed is the
  /// v= param, or — for an `RD`+videoId auto-mix — the id embedded in the list.
  ({String list, String seed})? _mixParams(String s) {
    var list = _mixListRe.firstMatch(s)?.group(1);
    if (list == null && s.startsWith('RD')) list = s.trim();
    if (list == null) return null;
    var seed = _vRe.firstMatch(s)?.group(1);
    seed ??= _rdSeedRe.firstMatch(list)?.group(1);
    if (seed == null) return null;
    return (list: list, seed: seed);
  }

  /// A playlist id in a bare form (just the id, PL…/UU…/OLAK5uy_…) or in a PATH
  /// (youtube.com/playlist/PL…, music.youtube.com/browse/VLPL…) — the shapes the
  /// website accepts that carry no `list=`.
  static final _bareListRe = RegExp(r'^(?:PL|UU|FL|OLAK5uy_)[A-Za-z0-9_-]{10,}$');
  static final _pathListRe = RegExp(
      r'^(?:https?://)?(?:[\w-]+\.)*youtube\.com/(?:playlist|browse)/(?:VL)?((?:PL|UU|FL|OLAK5uy_)[A-Za-z0-9_-]{10,})',
      caseSensitive: false);
  String? _rawListId(String s) {
    final q = _listRe.firstMatch(s)?.group(1);
    if (q != null) return q;
    final t = s.trim();
    if (_bareListRe.hasMatch(t)) return t;
    return _pathListRe.firstMatch(t)?.group(1);
  }

  String? _playlistId(String s) {
    // Prefer the playlist whenever list= is present — even on a watch?v=…&list=…
    // URL, which is exactly what the YouTube app hands you when you "share" a
    // playlist. (The website's loadList does the same: list first, video only if
    // there is no list.) RD… mixes and the closed WL/LL/UL/LM lists don't count.
    final raw = _rawListId(s);
    if (raw == null) return null;
    final id = _stripVL(raw);
    if (!id.startsWith('RD') && !_closedLists.contains(id)) return id;
    return null;
  }

  /// Any YouTube list we can TRY to enumerate as a playlist — including the
  /// curated "radio" lists (`RDCLAK5…`, `RDAMVM…`, `RDGMEM…`) that start with RD
  /// but, unlike a personalised `RD<seed>` mix, carry a stable track list. The
  /// private WL/LL lists are excluded. A personalised, video-seeded mix is caught
  /// by [_mixParams] earlier; this is the fallback for a `list=` with no seed, so
  /// a pasted YouTube radio link OPENS instead of being searched for as text.
  String? _openableListId(String s) {
    final raw = _rawListId(s);
    if (raw == null) return null;
    final id = _stripVL(raw);
    if (_closedLists.contains(id)) return null;
    return id;
  }

  /// A Mehfil share link → the source it wraps. We hand out …/?im=<source>
  /// (and the old ?sp=), plus ?v=/?list= for YouTube. Pasting one used to fail
  /// because the parsers saw our host, not the inner link. Returns null for a
  /// genuine YouTube link (handled directly) or anything that isn't ours.
  String? _unwrapSelfLink(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || !uri.hasScheme) return null;
    final q = uri.queryParameters;

    final sp = q['sp'];
    final im = q['im'] ?? (sp != null ? 'https://open.spotify.com/$sp' : null);
    if (im != null && im.isNotEmpty) return im;

    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    if (RegExp(r'(^|\.)(youtube\.com|youtu\.be|youtube-nocookie\.com)$')
        .hasMatch(host)) {
      return null;
    }
    final list = q['list'];
    final v = q['v'];
    if (list != null && v != null) {
      return 'https://www.youtube.com/watch?v=$v&list=$list';
    }
    if (list != null) return 'https://www.youtube.com/playlist?list=$list';
    if (v != null) return 'https://www.youtube.com/watch?v=$v';
    return null;
  }

  String? _videoId(String s) {
    if (looksLikeVideoId(s)) return s; // a bare 11-char id (no URL)
    // A URL-borne id must be on a YouTube host — otherwise a non-YouTube
    // "/embed/<11 chars>" (e.g. vimeo.com/embed/…) was opened as a YouTube
    // video id and then failed, instead of being searched for.
    final host = _hostOf(s);
    if (host == null || !_ytHostRe.hasMatch(host)) return null;
    for (final re in [_vRe, _shortRe, _pathVidRe]) {
      final m = re.firstMatch(s);
      if (m != null) return m.group(1);
    }
    return null;
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _statsTimer?.cancel();
    _syncDebounce?.cancel();
    _sleepTimer?.cancel();
    _resolver.dispose();
    super.dispose();
  }
}

/// Thrown by [PlayerController.addToQueue] with a human-readable reason.
class AddException implements Exception {
  const AddException(this.message);
  final String message;
}

/// The tally from a download batch — the saved file paths and how many failed.
/// One song in a download run, with its live status and progress.
enum DlStatus { queued, downloading, done, failed, cancelled }

/// See [PlayerController.downloadSizes].
typedef DownloadSizes = ({int? audio, List<({String label, int bytes})> video});

class DlItem {
  DlItem(this.track, {this.video = false, this.quality});
  final Track track;
  /// This item's own format — audio (false) or video (true). Per-item so one
  /// run can hold both (an audio song and a video song appended into one view).
  final bool video;
  /// The video quality the listener picked ("720p"); null = best available.
  final String? quality;
  DlStatus status = DlStatus.queued;
  double progress = 0; // 0..1 while downloading
  bool cancel = false; // skip just this one
  String? path; // set when done
}

/// A background download run the UI can watch and control. Held on the
/// controller so its sheet can be reopened and it survives the sheet closing.
class DownloadManager extends ChangeNotifier {
  DownloadManager(List<Track> tracks,
      {required this.video, String? quality, this.forOffline = false, this.listId})
      : items = tracks.map((t) => DlItem(t, video: video, quality: quality)).toList();
  final List<DlItem> items;

  /// The format the run was STARTED with — the default for its first items. New
  /// downloads append with their own format (see [append]); the loop reads each
  /// item's own [DlItem.video], not this.
  final bool video;

  /// Add more songs to a run already in flight, so a second "Download" lands in
  /// the SAME list/view instead of starting a separate one. The running loop is
  /// index-based, so it picks these up.
  void append(List<Track> tracks, {required bool video, String? quality}) {
    items.addAll(tracks.map((t) => DlItem(t, video: video, quality: quality)));
    notifyListeners();
  }

  /// Download INTO the offline cache (pinned), not to a temp file for export.
  /// The finished songs then play with no network, in their playlist's order.
  final bool forOffline;

  /// The saved list being taken offline, marked downloaded once songs land.
  final String? listId;
  bool _cancelAll = false;
  /// Set once the finished files have been handed to the share sheet, so the
  /// sheet's Save button and the flow's completion don't share them twice.
  bool shared = false;

  bool get cancelledAll => _cancelAll;
  bool get active =>
      items.any((i) => i.status == DlStatus.queued || i.status == DlStatus.downloading);
  int get doneCount => items.where((i) => i.status == DlStatus.done).length;

  /// 0..1 across the whole run, so the UI can show one "this much is backed up"
  /// bar: a finished song counts as full, the one in flight by its own progress,
  /// everything else as nothing yet.
  double get overallProgress {
    if (items.isEmpty) return 0;
    var sum = 0.0;
    for (final i in items) {
      if (i.status == DlStatus.done) {
        sum += 1;
      } else if (i.status == DlStatus.downloading) {
        sum += i.progress;
      }
    }
    return (sum / items.length).clamp(0.0, 1.0);
  }

  List<String> get donePaths =>
      items.where((i) => i.status == DlStatus.done && i.path != null).map((i) => i.path!).toList();

  /// Skip a single song. Only meaningful while it is queued or downloading.
  void cancelOne(DlItem it) {
    if (it.status == DlStatus.done || it.status == DlStatus.failed) return;
    it.cancel = true;
    if (it.status == DlStatus.queued) it.status = DlStatus.cancelled;
    notifyListeners();
  }

  /// Stop everything still to come (and the one in flight). The in-flight song
  /// is marked cancelled right away so the list, ring and `active` reflect the
  /// stop AT ONCE — the underlying stream then aborts within a chunk (the loop
  /// keeps its status cancelled). Without flipping it here the UI kept showing
  /// "Downloading…" until the stream noticed, which read as "Cancel all did
  /// nothing".
  void cancelAll() {
    _cancelAll = true;
    for (final i in items) {
      if (i.status == DlStatus.downloading) {
        i.cancel = true;
        i.status = DlStatus.cancelled;
      } else if (i.status == DlStatus.queued) {
        i.status = DlStatus.cancelled;
      }
    }
    notifyListeners();
  }

  /// Let the controller push a status/progress change out to listeners.
  void notify() => notifyListeners();
}

/// De-duplicate artist candidates by name (case-insensitive), keeping the FIRST
/// occurrence — so a played artist (carrying a cover) beats a later art-less
/// seed of the same name — and cap the list at [limit]. Empty names are dropped.
/// Pure, so the artist-circle waterfall can be unit-tested. See
/// [PlayerController.artistCircles].
List<({String name, String? art})> dedupeArtists(
    List<({String name, String? art})> cands, int limit) {
  final seen = <String>{};
  final out = <({String name, String? art})>[];
  for (final c in cands) {
    final n = c.name.trim();
    if (n.isEmpty || !seen.add(n.toLowerCase())) continue;
    out.add((name: n, art: (c.art != null && c.art!.isNotEmpty) ? c.art : null));
    if (out.length >= limit) break;
  }
  return out;
}

/// A WORD IS NOT A VIDEO ID.
///
/// A YouTube id is eleven characters of `[A-Za-z0-9_-]`, and so is
/// "Mockingbird". Typing that into the box opened it as a video: the id did
/// not exist, the metadata fetch failed, the track became a bare "YouTube
/// video" with no artist, and the play chain then searched the catalogue for
/// the word "YouTube" and played whatever came back — the UI naming one song
/// while a different one played. Any eleven-letter word did this: Nightingale,
/// Heartbreaks, Masakali II…
///
/// A real id is random base64url. It nearly always carries a digit, a dash or
/// an underscore, or capitals in the middle of it; what it is not is a word
/// spelled the way people spell words — all lower case, ALL CAPS, or
/// Capitalised. Those are searches, and are treated as such. The id that slips
/// through this net is the rare one that reads exactly like a word, and it is
/// then searched for instead — which finds the song anyway.
///
/// Only for a BARE token somebody typed. An id lifted out of a real YouTube
/// URL is an id whatever it spells, and is not put through this.
bool looksLikeVideoId(String s) {
  if (!PlayerController._idRe.hasMatch(s)) return false;
  if (!PlayerController._wordRe.hasMatch(s)) return true; // a digit, - or _
  final lower = s.toLowerCase();
  final capitalised = s[0].toUpperCase() + lower.substring(1);
  return s != lower && s != s.toUpperCase() && s != capitalised;
}
