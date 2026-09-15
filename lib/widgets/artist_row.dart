import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../nav.dart';
import '../screens/artist_screen.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// A horizontal row of circular artist avatars — Spotify-style — built from the
/// listener's habits, then taste, then a fallback (see
/// [PlayerController.artistCircles]). Tapping one opens that artist's songs.
/// Hides while empty so it never leaves a dead gap.
class ArtistRow extends StatefulWidget {
  const ArtistRow({super.key, this.title = 'Artists for you'});
  final String title;

  @override
  State<ArtistRow> createState() => _ArtistRowState();
}

/// A real cover for an artist that has none yet — a song's art stands in for
/// the artist, from a quick catalogue search. Shared by the artist row, the
/// Daily Mixes tiles and the Recommended playlists, which draw the same
/// artists.
///
/// KEPT ON DISK, not just for the app's life. A cover used to be re-searched on
/// every cold start, so the home screen's faces depended on forty searches all
/// landing at once, every launch: on a slow or flaky connection enough of them
/// timed out that the rows sat on letters and emoji, and nothing the listener
/// did brought them back. Once an artist's cover is known it is remembered
/// across launches and shown instantly; only an artist never seen before costs
/// a search.
///
/// ONLY A REAL COVER IS REMEMBERED. A search that comes back empty — a blip on
/// the train, a moment offline, the service saying no — used to be cached as
/// "this artist has no picture", and every tile that asked afterwards got that
/// answer for the rest of the app's life. A miss is simply not remembered, so
/// the next tile that needs it asks again.
const _artPrefsKey = 'mehfil.artistArt.v1';
const _artCacheMax = 300; // artists, oldest dropped — a few KB of JSON

final Map<String, String> _artCache = {};
Future<void>? _artLoaded;
Timer? _artSaveTimer;

/// The stored map, ignoring blanks and anything that isn't a string — a
/// half-written or hand-edited value must not crash the home screen.
@visibleForTesting
Map<String, String> decodeArtCache(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final j = jsonDecode(raw);
    if (j is! Map) return {};
    return {
      for (final e in j.entries)
        if (e.value is String && (e.value as String).isNotEmpty)
          e.key.toString(): e.value as String,
    };
  } catch (_) {
    return {};
  }
}

/// What to store: the most recent [_artCacheMax] entries (a Dart map keeps
/// insertion order), so a long-running app can't grow this without bound.
@visibleForTesting
String encodeArtCache(Map<String, String> m) {
  final keep = m.length <= _artCacheMax
      ? m
      : Map.fromEntries(m.entries.skip(m.length - _artCacheMax));
  return jsonEncode(keep);
}

Future<void> _loadArtCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    decodeArtCache(prefs.getString(_artPrefsKey))
        .forEach((k, v) => _artCache.putIfAbsent(k, () => v));
  } catch (_) {/* no cache is only a slower first screen */}
}

/// Write soon, not on every lookup — a home screen fills in a dozen covers
/// within a second and that is one write, not a dozen.
void _saveArtCacheSoon() {
  _artSaveTimer?.cancel();
  _artSaveTimer = Timer(const Duration(seconds: 2), () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_artPrefsKey, encodeArtCache(_artCache));
    } catch (_) {/* best-effort */}
  });
}

// One search per artist even when several rows ask at the same moment, and at
// most [_artGate] searches in flight at once. The home screen asks for forty
// covers the instant it builds — artist circles, Daily Mixes and every
// Recommended genre — and forty simultaneous requests on a phone's connection
// is how they time out (6s) and come back empty.
const _artGate = 6;
final Map<String, Future<String?>> _artInFlight = {};
int _artBusy = 0;
final List<Completer<void>> _artWaiting = [];

Future<void> _artTurn() async {
  if (_artBusy < _artGate) {
    _artBusy++;
    return;
  }
  final c = Completer<void>();
  _artWaiting.add(c);
  await c.future;
}

void _artDone() {
  if (_artWaiting.isNotEmpty) {
    _artWaiting.removeAt(0).complete();
  } else {
    _artBusy--;
  }
}

Future<({String name, String? art})> withArtistArt(
    PlayerController c, ({String name, String? art}) a) async {
  if (a.art != null) return a;
  await (_artLoaded ??= _loadArtCache());
  final hit = _artCache[a.name];
  if (hit != null) return (name: a.name, art: hit);
  final art = await (_artInFlight[a.name] ??= () async {
    await _artTurn();
    try {
      final hits = await c.searchJioSaavn(a.name);
      final found = hits.isNotEmpty ? hits.first.thumbnail : null;
      if (found != null && found.isNotEmpty) {
        _artCache[a.name] = found;
        _saveArtCacheSoon();
      }
      return found;
    } finally {
      _artDone();
      _artInFlight.remove(a.name);
    }
  }());
  return (name: a.name, art: art);
}

class _ArtistRowState extends State<ArtistRow> {
  List<({String name, String? art})> _artists = const [];
  int _loadedVersion = -1;
  int _artistsVersion = -1;
  String _tasteSig = '';

  Future<void> _reload(SettingsService s) async {
    final c = context.read<PlayerController>();
    final base = await c.artistCircles(s);
    if (!mounted) return;
    // Show the list right away (monogram for the ones with no cover yet)…
    setState(() => _artists = base);
    // …then fill in a real image for each, so the row isn't all letter tiles.
    // A played artist already has a cover; a seed artist gets one from a quick
    // JioSaavn search (cached). Runs in parallel; hides the network latency.
    final filled = await Future.wait(base.map((a) => withArtistArt(c, a)));
    if (mounted) setState(() => _artists = filled);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    // Rebuild the (async) list when the recommendation source moves (a new song
    // played) or the picked taste changes — never on every scroll tick.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    // Also reload when a newly-searched artist is recorded, so the row updates.
    final av = context.select<PlayerController, int>((c) => c.artistsVersion);
    final tasteSig = '${s.tasteArtists.join(",")}|${s.tasteGenres.join(",")}';
    if (version != _loadedVersion || av != _artistsVersion || tasteSig != _tasteSig) {
      _loadedVersion = version;
      _artistsVersion = av;
      _tasteSig = tasteSig;
      _reload(s);
    }
    if (_artists.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          child: Text(widget.title,
              style: const TextStyle(
                  color: Cream.c50,
                  fontSize: 18,
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          height: 118,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _artists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, i) {
              final a = _artists[i];
              return _ArtistCircle(name: a.name, art: a.art);
            },
          ),
        ),
      ],
    );
  }
}

/// One tappable artist: a circular avatar with the name beneath.
class _ArtistCircle extends StatelessWidget {
  const _ArtistCircle({required this.name, required this.art});
  final String name;
  final String? art;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(48),
      onTap: () => pushOnce(context, ArtistScreen.route(name)),
      child: SizedBox(
        width: 88,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ArtistAvatar(name: name, art: art, size: 84),
            const SizedBox(height: 8),
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Cream.c200, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

/// A circular artist image — the song cover when one is known, else a letter
/// monogram (mirrors [ProfileAvatar]'s circle + monogram). No label, no tap;
/// callers add those. Shared by the artist row, search results and the artist
/// screen header.
class ArtistAvatar extends StatelessWidget {
  const ArtistAvatar({super.key, required this.name, required this.art, this.size = 84});
  final String name;
  final String? art;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppInk.c600,
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: (art != null && art!.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: art!,
              fit: BoxFit.cover,
              memCacheWidth: (size * 2).round(),
              fadeInDuration: Duration.zero,
              placeholder: (_, __) => Container(color: AppInk.c600),
              errorWidget: (_, __, ___) => _monogram(),
            )
          : _monogram(),
    );
  }

  Widget _monogram() => Container(
        color: Gold.c400.withValues(alpha: 0.18),
        alignment: Alignment.center,
        child: Text(name.isNotEmpty ? name.characters.first.toUpperCase() : '?',
            style: TextStyle(
                color: Gold.c400, fontSize: size * 0.36, fontWeight: FontWeight.w700)),
      );
}
