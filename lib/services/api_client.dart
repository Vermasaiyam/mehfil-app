import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import '../config.dart';
import '../models/track.dart';

/// Talks to the Mehfil backend, speaking its response-encryption handshake.
///
/// Mirrors the website's `lib/responseCipher.ts` and ecommerce_app's
/// `ResponseEncryptionService`:
///   1. Generate a random AES-256 key once per run.
///   2. RSA-OAEP(SHA-256)-wrap it with the server public key
///      (GET /api/enc/public-key) → the `X-Enc-Key` header.
///   3. Encrypted responses arrive as `{ "encrypted": true, "payload": b64 }`
///      where payload = iv‖ciphertext‖tag; decrypt with the AES key.
///
/// Used for what the app cannot do well on-device — reading a non-YouTube list,
/// a mix, a channel, a Spotify cover or artist name. Everything else (YouTube
/// resolve, audio) stays on the phone. Every call here carries the handshake.
class ApiClient {
  static const _ivLength = 12;
  static const _macBits = 128;

  final _aesKey = _randomBytes(32);
  String? _wrappedHeader;
  RSAPublicKey? _publicKey;

  /// Headers every backend call carries.
  ///
  /// `Origin` is REQUIRED: the deployment sits behind a Vercel firewall that
  /// refuses requests without a browser-style origin/referer with a 403 ("Not
  /// allowed") — which the app read as "That link could not be opened". The
  /// browser sends it for free; a native HTTP client does not, so we send it
  /// ourselves, naming the backend as the origin (a same-origin call).
  ///
  /// `X-Mehfil-Key` proves the call came from the real app when the backend's
  /// own origin lock is on; absent when no key was compiled in.
  Map<String, String> get _appHeader => {
        'Origin': AppConfig.backendUrl,
        if (AppConfig.apiKey.isNotEmpty) 'X-Mehfil-Key': AppConfig.apiKey,
      };

  /// [_appHeader] plus the encryption handshake — what every backend call
  /// sends (the public-key fetch itself excepted), so every answer comes back
  /// as an encrypted envelope. The backend refuses a call without the key
  /// (ENCRYPTION_REQUIRED) once its stable RSA pair is set — production.
  Future<Map<String, String>> _encHeaders() async {
    final header = await _encKeyHeader();
    return {
      ..._appHeader,
      if (header != null) 'X-Enc-Key': header,
      'Accept': 'application/json',
    };
  }

  /// Imports a playlist/album/song from a non-YouTube service into a track
  /// list. Throws [ImportException] with a listener-facing message on failure.
  Future<List<Track>> import(String url) async {
    final res = await http.get(
      Uri.parse('${AppConfig.backendUrl}/api/import?url=${Uri.encodeQueryComponent(url)}'),
      headers: await _encHeaders(),
    ).timeout(const Duration(seconds: 20));

    final body = _plaintext(res.body);
    final json = jsonDecode(body);

    if (res.statusCode != 200) {
      final msg = (json is Map && json['error'] is String)
          ? json['error'] as String
          : 'That link could not be opened.';
      throw ImportException(msg);
    }

    final map = json as Map<String, dynamic>;
    final rawTracks = (map['tracks'] as List?) ?? const [];
    final listArt = map['art'] as String?;
    return rawTracks.map((t) {
      final m = t as Map<String, dynamic>;
      return Track(
        title: (m['title'] as String?) ?? 'Unknown',
        artist: m['artist'] as String?,
        // Per-song art ONLY (usually null for a Spotify import). The playlist
        // cover goes to listArt as a placeholder, not into artUrl — baking it in
        // here made every song show the playlist image instead of its own art
        // once resolved. See Track.thumbnail.
        artUrl: m['art'] as String?,
        listArt: listArt,
        // The Spotify track id, so each song's own cover can be fetched later —
        // the embed only carries the playlist's, which is why they all looked
        // the same until now.
        sid: m['sid'] as String?,
        seconds: (m['durationMs'] as num?) != null
            ? ((m['durationMs'] as num) / 1000).round()
            : null,
        // No videoId yet — matched to YouTube on demand as the queue advances.
      );
    }).toList();
  }

  /// Each Spotify track's own cover, by track id, from the website's art route
  /// (Spotify oEmbed under the hood). Returns {sid: url}; missing/failed ids are
  /// simply absent, and the playlist cover stays as their fallback.
  Future<Map<String, String>> spotifyArt(List<String> ids) async {
    if (ids.isEmpty) return const {};
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.backendUrl}/api/spotify/art?ids=${ids.join(',')}'),
              headers: await _encHeaders())
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const {};
      final data = jsonDecode(_plaintext(res.body));
      final art = (data is Map ? data['art'] : null);
      if (art is! Map) return const {};
      return art.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return const {};
    }
  }

  /// The display name for a Spotify artist id, from the website's artist route
  /// (Spotify oEmbed under the hood). A Spotify /artist/ link has no track list
  /// to import — it resolves to a name and opens the artist screen. Null on any
  /// failure.
  Future<String?> spotifyArtistName(String id) async {
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.backendUrl}/api/spotify/artist?id=$id'),
              headers: await _encHeaders())
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(_plaintext(res.body));
      final name = (data is Map ? data['name'] : null);
      return (name is String && name.trim().isNotEmpty) ? name.trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// Expand a `spotify.link/xxxxx` mobile short link to its canonical
  /// open.spotify.com URL (via the website's resolve route). Null on any failure.
  Future<String?> spotifyResolve(String shortUrl) async {
    try {
      final res = await http
          .get(
              Uri.parse(
                  '${AppConfig.backendUrl}/api/spotify/resolve?u=${Uri.encodeQueryComponent(shortUrl)}'),
              headers: await _encHeaders())
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(_plaintext(res.body));
      final url = (data is Map ? data['url'] : null);
      return (url is String && url.startsWith('https://open.spotify.com/')) ? url : null;
    } catch (_) {
      return null;
    }
  }

  /// The display name for a Deezer artist id, from the website's route (Deezer's
  /// keyless api.deezer.com under the hood). Null on any failure.
  Future<String?> deezerArtistName(String id) async {
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.backendUrl}/api/deezer/artist?id=$id'),
              headers: await _encHeaders())
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(_plaintext(res.body));
      final name = (data is Map ? data['name'] : null);
      return (name is String && name.trim().isNotEmpty) ? name.trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// The contents of a YouTube Mix (`list=RD…`). A mix has no playlist page — it
  /// only exists beside a playing video — so the backend reads it and hands back
  /// a fixed queue. Needs the mix id and the seed video it is built around.
  /// A YouTube playlist read via the backend page-scraper (`/api/ytlist`),
  /// NOT on-device youtube_explode. Curated "radio" lists (`RDCLAK5…`) have a
  /// real playlist page the scraper reads but youtube_explode can't enumerate,
  /// so those must come through here. Returns [] on any failure.
  Future<List<Track>> ytlist(String list) async {
    final res = await http.get(
      // A limit MUST be sent: the route reads Number(null)=0 as "1 song".
      Uri.parse('${AppConfig.backendUrl}/api/ytlist?list=${Uri.encodeQueryComponent(list)}&limit=200'),
      headers: await _encHeaders(),
    ).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return const [];
    final json = jsonDecode(_plaintext(res.body));
    if (json is! Map<String, dynamic>) return const [];
    return ((json['tracks'] as List?) ?? const [])
        .map((t) {
          final m = t as Map<String, dynamic>;
          return Track(
            videoId: m['id'] as String?,
            title: (m['title'] as String?) ?? 'Unknown',
            seconds: (m['seconds'] as num?)?.round(),
            artistIsUploader: true,
          );
        })
        .toList();
  }

  Future<({String title, List<Track> tracks})> mix(String list, String seed) async {
    final res = await http.get(
      Uri.parse('${AppConfig.backendUrl}/api/ytmix?list='
          '${Uri.encodeQueryComponent(list)}&v=${Uri.encodeQueryComponent(seed)}'),
      headers: await _encHeaders(),
    ).timeout(const Duration(seconds: 20));

    final json = jsonDecode(_plaintext(res.body));
    if (res.statusCode != 200) {
      final msg = (json is Map && json['error'] is String)
          ? json['error'] as String
          : 'That mix could not be opened.';
      throw ImportException(msg);
    }
    final map = json as Map<String, dynamic>;
    final tracks = ((map['tracks'] as List?) ?? const [])
        .map((t) {
          final m = t as Map<String, dynamic>;
          return Track(
            videoId: m['id'] as String?,
            title: (m['title'] as String?) ?? 'Unknown',
            // YouTube's own listed length, so a cover of the right name does
            // not get played over the video.
            seconds: (m['seconds'] as num?)?.round(),
            // Built from a YouTube video, so any artist here is the channel.
            artistIsUploader: true,
          );
        })
        .toList();
    return (title: (map['title'] as String?) ?? 'YouTube Mix', tracks: tracks);
  }

  /// Every public playlist on a YouTube channel — the "bring my playlists
  /// across" connector. Throws [ImportException] with a listener-facing message.
  Future<({String channel, List<ChannelPlaylist> playlists})> channelPlaylists(
      String channel) async {
    final res = await http.get(
      Uri.parse(
          '${AppConfig.backendUrl}/api/ytchannel?channel=${Uri.encodeQueryComponent(channel)}'),
      headers: await _encHeaders(),
    ).timeout(const Duration(seconds: 20));

    final json = jsonDecode(_plaintext(res.body));
    if (res.statusCode != 200) {
      final msg = (json is Map && json['error'] is String)
          ? json['error'] as String
          : 'Could not read that channel.';
      throw ImportException(msg);
    }
    final map = json as Map<String, dynamic>;
    final playlists = ((map['playlists'] as List?) ?? const [])
        .map((p) {
          final m = p as Map<String, dynamic>;
          return ChannelPlaylist(
            id: m['list'] as String? ?? '',
            title: (m['title'] as String?) ?? 'Untitled playlist',
            count: (m['count'] as num?)?.toInt() ?? 0,
          );
        })
        .where((p) => p.id.isNotEmpty)
        .toList();
    return (channel: (map['channel'] as String?) ?? 'This channel', playlists: playlists);
  }

  // ── encryption handshake ───────────────────────────────────────────────────

  Future<String?> _encKeyHeader() async {
    if (_wrappedHeader != null) return _wrappedHeader;
    try {
      final key = await _serverKey();
      final oaep = OAEPEncoding.withSHA256(RSAEngine(), Uint8List(0));
      oaep.init(true, PublicKeyParameter<RSAPublicKey>(key));
      _wrappedHeader = base64Encode(oaep.process(_aesKey));
    } catch (_) {
      // The server may then answer in plaintext, or refuse; either is handled.
      _wrappedHeader = null;
    }
    return _wrappedHeader;
  }

  Future<RSAPublicKey> _serverKey() async {
    if (_publicKey != null) return _publicKey!;
    final res = await http
        .get(Uri.parse('${AppConfig.backendUrl}/api/enc/public-key'), headers: _appHeader)
        .timeout(const Duration(seconds: 8));
    final b64 = (jsonDecode(res.body) as Map<String, dynamic>)['publicKey'] as String;
    return _publicKey = _parseSpki(b64);
  }

  /// A `{ encrypted, payload }` body → its plaintext; a normal body untouched.
  String _plaintext(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['encrypted'] == true && json['payload'] is String) {
        final bytes = base64Decode(json['payload'] as String);
        final iv = bytes.sublist(0, _ivLength);
        final cipherAndTag = bytes.sublist(_ivLength);
        final cipher = GCMBlockCipher(AESEngine())
          ..init(false, AEADParameters(KeyParameter(_aesKey), _macBits, iv, Uint8List(0)));
        return utf8.decode(cipher.process(Uint8List.fromList(cipherAndTag)));
      }
    } catch (_) {
      // Not an encrypted envelope, or undecryptable — fall through to raw body.
    }
    return body;
  }

  /// Parses a base64 SPKI (SubjectPublicKeyInfo) RSA public key.
  static RSAPublicKey _parseSpki(String base64Key) {
    final seq = ASN1Parser(base64Decode(base64Key)).nextObject() as ASN1Sequence;
    final bitString = seq.elements[1] as ASN1BitString;
    var keyBytes = bitString.valueBytes();
    if (keyBytes.isNotEmpty && keyBytes[0] == 0) keyBytes = keyBytes.sublist(1);
    final inner = ASN1Parser(Uint8List.fromList(keyBytes)).nextObject() as ASN1Sequence;
    final modulus = inner.elements[0] as ASN1Integer;
    final exponent = inner.elements[1] as ASN1Integer;
    return RSAPublicKey(modulus.valueAsBigInteger, exponent.valueAsBigInteger);
  }

  static Uint8List _randomBytes(int n) {
    final rnd = Random.secure();
    return Uint8List.fromList(List<int>.generate(n, (_) => rnd.nextInt(256)));
  }
}

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One public playlist found on a YouTube channel.
class ChannelPlaylist {
  ChannelPlaylist({required this.id, required this.title, required this.count});
  final String id;
  final String title;
  final int count;

  /// A URL the player can open directly.
  String get url => 'https://www.youtube.com/playlist?list=$id';
}
