import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ad_config.dart';
import 'debug_log.dart';
import 'firebase_service.dart';

/// The NirmaanAI promos: one Firestore document (`config/ads`), watched live,
/// cached on the device, and handed to the widgets that draw them.
///
/// Three rules shape this whole file:
///  * **Off is the default.** No document, no network, no Firebase, a parse
///    failure, a rules rejection — every one of them leaves [config] at
///    [AdsConfig.off], and every ad widget draws nothing at all (not an empty
///    box: nothing, so no screen shifts by a pixel).
///  * **The last config wins over no config.** The raw document is cached in
///    shared_preferences, so a slow or offline start shows what the admin last
///    published instead of flickering between nothing and something.
///  * **Testing never touches the live document.** `--dart-define=
///    MEHFIL_ADS_OVERRIDE=...json` replaces the whole config locally and
///    switches the listener off, so a walkthrough on a phone cannot show ads
///    to real listeners.
class AdsService extends ChangeNotifier {
  AdsService();

  static const _cacheKey = 'mehfil.ads.config.v1';
  static const _popupAtKey = 'mehfil.ads.popup.lastAt.v1';
  static const _audioLogKey = 'mehfil.ads.audio.log.v1'; // epoch ms, newest last
  static const _audioIxKey = 'mehfil.ads.audio.ix.v1'; // which spot plays next

  /// A debug-only override, passed at build time. Never read in release-from-CI
  /// builds because nothing passes it there; see the class comment.
  static const String _override =
      String.fromEnvironment('MEHFIL_ADS_OVERRIDE');

  AdsConfig _config = AdsConfig.off;
  AdsConfig get config => _config;

  /// True only for an account with an `admin/{uid}` document. Gates the Ads
  /// entry in the account sheet; the rules gate the write itself.
  bool _admin = false;
  bool get isAdmin => _admin;

  bool get usingOverride => _override.trim().isNotEmpty;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  SharedPreferences? _prefs;

  // Session state — deliberately not persisted.
  bool popupShownThisSession = false;
  bool _cornerClosed = false;
  bool get cornerClosedThisSession => _cornerClosed;

  /// The reel's ✕: gone until the app is opened again.
  void closeCornerForSession() {
    if (_cornerClosed) return;
    _cornerClosed = true;
    notifyListeners();
  }

  /// The app is opened again: the corner reel comes back.
  void reopenCorner() {
    if (!_cornerClosed) return;
    _cornerClosed = false;
    notifyListeners();
  }

  /// True while another surface with its OWN sound is covering Spotlight: the
  /// corner reel's fullscreen modal, or Theater (pushed on top, tab index
  /// unchanged). Spotlight's active reel reads this to pause itself for as
  /// long as either is up — all are `mixWithOthers: true` (none takes Android
  /// audio focus, so the feed can pause/restore the SONG itself), which means
  /// nothing silences one for another on its own; this is the one place that
  /// does. Session state, not persisted — same as the fields above.
  bool _backgroundVideoSuspended = false;
  bool get backgroundVideoSuspended => _backgroundVideoSuspended;
  set backgroundVideoSuspended(bool v) {
    if (_backgroundVideoSuspended == v) return;
    _backgroundVideoSuspended = v;
    notifyListeners();
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (usingOverride) {
      _apply(_decode(_override), cache: false);
      return; // the live document is not even read while overriding
    }
    final cached = _prefs?.getString(_cacheKey);
    if (cached != null) _apply(_decode(cached), cache: false);
    if (!FirebaseService.enabled) return;
    try {
      _sub = FirebaseFirestore.instance
          .collection('config')
          .doc('ads')
          .snapshots()
          .listen(
        (snap) {
          final data = snap.data();
          if (data == null) {
            _apply(null, cache: true, raw0: '');
            return;
          }
          _apply(data, cache: true, raw0: jsonEncode(_jsonSafe(data)));
        },
        onError: (_) {/* a rules rejection or no network: keep the cache */},
      );
    } catch (_) {/* Firestore unavailable — the cache (or nothing) stands */}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _apply(Object? raw, {required bool cache, String? raw0}) {
    final next = AdsConfig.parse(raw);
    _config = next;
    notifyListeners();
    if (cache && raw0 != null) {
      if (raw0.isEmpty) {
        _prefs?.remove(_cacheKey);
      } else {
        _prefs?.setString(_cacheKey, raw0);
      }
    }
  }

  static Object? _decode(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// Firestore hands back Timestamps and other types `jsonEncode` refuses; the
  /// cache only needs the plain parts, and anything else is dropped rather
  /// than failing the whole write.
  static Object? _jsonSafe(Object? v) {
    if (v is Map) {
      return {
        for (final e in v.entries)
          if (_jsonSafe(e.value) != null) '${e.key}': _jsonSafe(e.value),
      };
    }
    if (v is List) return [for (final e in v) _jsonSafe(e)];
    if (v is String || v is num || v is bool) return v;
    return null;
  }

  // ── admin ────────────────────────────────────────────────────────────────

  /// Ask whether this account may edit the ads. A rejection and an absence
  /// look the same here, which is the right answer either way.
  Future<void> refreshAdmin(String? uid) async {
    if (uid == null || uid.isEmpty || !FirebaseService.enabled) {
      if (_admin) {
        _admin = false;
        notifyListeners();
      }
      return;
    }
    bool yes = false;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('admin').doc(uid).get();
      yes = snap.exists;
    } catch (_) {
      yes = false;
    }
    if (yes != _admin) {
      _admin = yes;
      notifyListeners();
    }
  }

  /// Write the whole document. Admin-only by the rules; this is just the call.
  Future<bool> save(Map<String, Object?> doc) async {
    if (!FirebaseService.enabled) return false;
    try {
      await FirebaseFirestore.instance.collection('config').doc('ads').set(doc);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── frequency ────────────────────────────────────────────────────────────

  bool popupAllowedNow() {
    // Through the getter, not the field: a test (or anything else) that
    // supplies a config by overriding `config` must be answered from the
    // config it supplied.
    final cfg = config.popup;
    if (config.creativesFor('popup').isEmpty) return false;
    return popupAllowed(
      frequency: cfg.frequency,
      everyHours: cfg.everyHours,
      shownThisSession: popupShownThisSession,
      lastShownAt: _prefs?.getInt(_popupAtKey),
      now: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void markPopupShown() {
    popupShownThisSession = true;
    _prefs?.setInt(_popupAtKey, DateTime.now().millisecondsSinceEpoch);
  }

  /// When audio ads ran, newest last, trimmed to the last day — enough to
  /// answer "how many this hour" and "how many today" after a restart.
  List<int> audioAdLog() {
    final raw = _prefs?.getStringList(_audioLogKey) ?? const [];
    final dayAgo =
        DateTime.now().millisecondsSinceEpoch - 24 * 60 * 60 * 1000;
    return [
      for (final s in raw)
        if ((int.tryParse(s) ?? 0) > dayAgo) int.parse(s),
    ];
  }

  void markAudioAdPlayed() {
    final log = audioAdLog()
      ..add(DateTime.now().millisecondsSinceEpoch);
    _prefs?.setStringList(
        _audioLogKey, [for (final t in log) '$t']);
  }

  // ── analytics ────────────────────────────────────────────────────────────

  /// `promo_impression` / `promo_click`, with the format and the item index
  /// and nothing else — no identity, no link, nothing about the listener.
  ///
  /// NOT `ad_impression` / `ad_click`: Firebase RESERVES both of those names
  /// for its own ad SDKs, and logging one throws — which crashed the app the
  /// moment anyone tapped a card (Crashlytics, 1.4.8). The names mean the same
  /// thing to us and are ours to use.
  void trackAd(String event, String format, int index) =>
      FirebaseService.track(event, {'format': format, 'item': index});
}

/// ── the audio spot between songs ───────────────────────────────────────────
///
/// The counting lives here, next to the config it is counted against. The
/// handler asks one question at a track boundary ([nextAudioAd]) and plays
/// whatever comes back; every rule about WHEN is decided in one pure function
/// (`audioAdDue`) with these numbers.
extension AudioAds on AdsService {
  static final _session = _AudioAdSession();

  /// The bundled spot, used when the admin has not supplied a clip.
  static const String builtinClipAsset = 'assets/audio/nirmaan_spot.m4a';

  /// A song started playing. Counted here and nowhere else, so an ad is
  /// invisible to the stats, the history and the song counters.
  void noteSongStarted() {
    _session.songsThisSession++;
    _session.songsSinceAd++;
  }

  /// What should play at this track boundary, or null for "not this time".
  /// [blocked] is the caller's veto: a jam, the first-run tour, offline with
  /// no bundled clip — anything where an ad would be wrong whatever the
  /// numbers say.
  AudioAdSpec? nextAudioAd({required bool blocked}) {
    final cfg = config.audio;
    final now = DateTime.now().millisecondsSinceEpoch;
    final log = audioAdLog();
    final hourAgo = now - 60 * 60 * 1000;
    final adsThisHour = log.where((t) => t > hourAgo).length;
    final due = audioAdDue(
      cfg: cfg,
      songsThisSession: _session.songsThisSession,
      songsSinceAd: _session.songsSinceAd,
      minutesSinceAd: _session.lastAdAt == 0
          ? 1 << 20 // never played one: no gap to wait out
          : (now - _session.lastAdAt) ~/ 60000,
      minutesSinceStart: (now - _session.startedAt) ~/ 60000,
      adsThisHour: adsThisHour,
      adsToday: log.length,
      // `app` is the platform switch: an audio spot an admin turned on
      // for the website only never sounds here.
      blocked: blocked || !config.enabled || !cfg.app,
    );
    // One greppable line per boundary: the whole reason an ad did or did not
    // sound, so "why no ad?" never needs a debug build to answer.
    mlog('ad',
        'audio due=$due blocked=$blocked on=${config.enabled}/${cfg.enabled} '
        'app=${cfg.app} songs=${_session.songsSinceAd}/${cfg.everySongs} '
        'session=${_session.songsThisSession} hour=$adsThisHour/${cfg.maxPerHour} '
        'day=${log.length}/${cfg.maxPerDay}');
    if (!due) return null;
    // The spots, in rotation order — the bundled NirmaanAI clip when it is
    // kept, then whatever the admin uploaded. Turning every one of them off
    // is a real answer: no sound plays, and the music simply goes on.
    final creatives = config.audioCreatives;
    if (creatives.isEmpty) return null;
    final spot = creatives[_takeAudioSlot(creatives.length)];
    _session.songsSinceAd = 0;
    _session.lastAdAt = now;
    markAudioAdPlayed();
    trackAd('promo_impression', 'audio', 0);
    return AudioAdSpec(
      // No clip of its own means the bundled one: a card an admin wrote
      // without uploading a file is still a usable spot, not silence.
      assetPath: spot.clipUrl.isEmpty ? builtinClipAsset : null,
      url: spot.clipUrl.isEmpty ? null : spot.clipUrl,
      // Nothing to show and nothing to say: fall back to a built-in the admin
      // actually kept, not whichever one happens to be first in the code.
      item: spot.hasWords || !spot.isBuiltin
          ? spot
          : (config.houseCreatives.isNotEmpty
              ? config.houseCreatives.first
              : kHouseAds.first),
      skipAfterSeconds: cfg.skipAfterSeconds,
      maxSeconds: cfg.maxSeconds,
    );
  }

  /// Which spot plays this time, and move the pointer on. Kept on the device
  /// so the rotation survives a restart — otherwise every session would open
  /// with the same spot and the later ones would hardly ever be heard.
  int _takeAudioSlot(int count) {
    if (count <= 1) return 0;
    final at = (_prefs?.getInt(AdsService._audioIxKey) ?? 0) % count;
    _prefs?.setInt(AdsService._audioIxKey, (at + 1) % count);
    return at < 0 ? 0 : at;
  }

  /// For tests and for a fresh launch: forget this session's counting.
  void resetAudioAdSession() => _session.reset();
}

class _AudioAdSession {
  int songsThisSession = 0;
  int songsSinceAd = 0;
  int lastAdAt = 0;
  int startedAt = DateTime.now().millisecondsSinceEpoch;

  void reset() {
    songsThisSession = 0;
    songsSinceAd = 0;
    lastAdAt = 0;
    startedAt = DateTime.now().millisecondsSinceEpoch;
  }
}
