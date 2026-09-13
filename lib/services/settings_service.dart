import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide display caps and the listener's own text-size preference.
///
/// Mirrors the website's Normal / Large / Larger control and ecommerce_app's
/// clamped text scaling: every size in the app is scaled by
/// `deviceScale × userScale`, both bounded, so neither a huge OS font size nor
/// a large "display size" setting can break the layout.
class SettingsService extends ChangeNotifier {
  static const _textKey = 'mehfil.textScale.v1';
  static const _tourKey = 'mehfil.tourSeen.v1';
  static const _autoBackupKey = 'mehfil.autoBackup.v1';
  static const _tasteKey = 'mehfil.taste.v1'; // {genres:[], artists:[]}
  static const _tasteSeenKey = 'mehfil.tasteSeen.v1';
  static const _loginPromptKey = 'mehfil.loginPrompt.v1';
  static const _crossfadeKey = 'mehfil.crossfade.v1';
  static const _eqEnabledKey = 'mehfil.eqEnabled.v1';
  static const _eqGainsKey = 'mehfil.eqGains.v1'; // JSON list of band gains
  static const _bassKey = 'mehfil.bassBoost.v1';
  static const _canvasKey = 'mehfil.canvas.v1';

  /// Whether the one-time first-run "sign in to sync" nudge has been shown.
  bool _loginPromptSeen = true; // assume seen until load says otherwise
  bool get loginPromptSeen => _loginPromptSeen;
  Future<void> markLoginPromptSeen() async {
    _loginPromptSeen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_loginPromptKey, true);
  }

  bool _tourSeen = true; // assume seen until load says otherwise (no flash)
  bool get tourSeen => _tourSeen;

  // ── First-run taste (genres + artists) for a personalized home ─────────────
  bool _tasteSeen = true; // assume seen until load says otherwise (no flash)
  bool get tasteSeen => _tasteSeen;
  List<String> _tasteGenres = const [];
  List<String> _tasteArtists = const [];
  List<String> get tasteGenres => _tasteGenres;
  List<String> get tasteArtists => _tasteArtists;
  bool get hasTaste => _tasteGenres.isNotEmpty || _tasteArtists.isNotEmpty;

  /// Called when the listener picks/edits their taste, so it can be pushed to
  /// their account and picked up on the website / another device. Not called for
  /// a remote value applied by [applyRemoteTaste].
  void Function(List<String> genres, List<String> artists)? onTasteChanged;

  /// Whether songs are kept for offline automatically as they play (the
  /// automatic offline backup). On by default; the listener can turn it off to
  /// stop the app filling storage on its own — manual "Save offline" still works.
  bool _autoBackupEnabled = true;
  bool get autoBackupEnabled => _autoBackupEnabled;

  /// Crossfade length in seconds between songs, 0 = off. On by default at 6s so
  /// songs blend out of the box; the listener can lower it or turn it off. Pushed
  /// to the handler via [onCrossfadeChanged].
  int _crossfadeSeconds = 6;
  int get crossfadeSeconds => _crossfadeSeconds;
  void Function(int seconds)? onCrossfadeChanged;

  Future<void> setCrossfadeSeconds(int s) async {
    final v = s.clamp(0, 12);
    if (_crossfadeSeconds == v) return;
    _crossfadeSeconds = v;
    notifyListeners();
    onCrossfadeChanged?.call(v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_crossfadeKey, v);
  }

  // ── Equalizer (Android). Enabled + per-band gains + bass boost, all persisted
  // so the sound survives a restart. Values are applied to the engine by the
  // equalizer sheet and re-applied on launch (see main). ──
  bool _eqEnabled = false;
  bool get eqEnabled => _eqEnabled;
  List<double> _eqGains = const [];
  List<double> get eqGains => _eqGains;
  double _bassBoost = 0;
  double get bassBoost => _bassBoost;

  Future<void> setEqEnabled(bool on) async {
    _eqEnabled = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_eqEnabledKey, on);
  }

  Future<void> setEqGains(List<double> gains) async {
    _eqGains = List.unmodifiable(gains);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_eqGainsKey, jsonEncode(gains));
  }

  Future<void> setBassBoost(double v) async {
    _bassBoost = v.clamp(0.0, 1.0);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_bassKey, _bassBoost);
  }

  /// "Canvas" — a slow living-cover animation on the now-playing artwork. On by
  /// default; purely visual, it never affects playback.
  bool _canvasEnabled = true;
  bool get canvasEnabled => _canvasEnabled;
  Future<void> setCanvasEnabled(bool on) async {
    _canvasEnabled = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_canvasKey, on);
  }

  /// The hard ceiling on the OS text-scale we honour. Past this, buttons and
  /// rows stop fitting; the app grows text up to here and no further.
  static const double maxDeviceTextScale = 1.3;

  /// The listener's in-app steps, on top of the (capped) device scale.
  /// Smaller (−0.15) mirrors Large/Larger (+0.15 each) around Normal.
  static const Map<String, double> steps = {
    'Smaller': 0.85,
    'Normal': 1.0,
    'Large': 1.15,
    'Larger': 1.3,
  };

  /// The absolute ceiling on the combined scale, so even Larger on a big OS
  /// setting stays within what the layout can take.
  static const double maxCombinedScale = 1.55;

  /// Every text runs a touch larger than the device default, everywhere — the
  /// base type was reading small. Normal mode is this; Large/Larger stack on top.
  /// (Was 1.07; brought down a hundredth on request.)
  static const double baseScale = 1.06;

  double _userScale = 1.0;
  double get userScale => _userScale;

  /// Called when the listener changes the size themselves, so the choice can be
  /// pushed to their account and picked up on the website / another device. Not
  /// called for a remote value applied by [applyRemoteScale] (no echo back).
  void Function(double scale)? onScaleChanged;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _userScale = prefs.getDouble(_textKey) ?? 1.0;
    _tourSeen = prefs.getBool(_tourKey) ?? false;
    _tasteSeen = prefs.getBool(_tasteSeenKey) ?? false;
    _loginPromptSeen = prefs.getBool(_loginPromptKey) ?? false;
    _readTaste(prefs.getString(_tasteKey));
    _autoBackupEnabled = prefs.getBool(_autoBackupKey) ?? true;
    _crossfadeSeconds = prefs.getInt(_crossfadeKey) ?? 6;
    _eqEnabled = prefs.getBool(_eqEnabledKey) ?? false;
    _bassBoost = prefs.getDouble(_bassKey) ?? 0;
    _canvasEnabled = prefs.getBool(_canvasKey) ?? true;
    final rawGains = prefs.getString(_eqGainsKey);
    if (rawGains != null && rawGains.isNotEmpty) {
      try {
        _eqGains = (jsonDecode(rawGains) as List).map((e) => (e as num).toDouble()).toList();
      } catch (_) {/* corrupt → flat */}
    }
    notifyListeners();
  }

  void _readTaste(String? raw) {
    if (raw == null || raw.isEmpty) return;
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        _tasteGenres = (j['genres'] as List?)?.whereType<String>().toList() ?? const [];
        _tasteArtists = (j['artists'] as List?)?.whereType<String>().toList() ?? const [];
      }
    } catch (_) {/* corrupt taste → treat as none */}
  }

  /// Record the listener's picked genres + artists (from the onboarding wizard
  /// or a later edit), mark the wizard done, and sync to the account.
  Future<void> setTaste(List<String> genres, List<String> artists) async {
    _tasteGenres = List.unmodifiable(genres);
    _tasteArtists = List.unmodifiable(artists);
    _tasteSeen = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tasteKey, jsonEncode({'genres': genres, 'artists': artists}));
    await prefs.setBool(_tasteSeenKey, true);
    onTasteChanged?.call(_tasteGenres, _tasteArtists);
  }

  /// The listener skipped the wizard — remember not to nag, but leave taste
  /// empty so home falls back to popular songs and they can pick later.
  Future<void> markTasteSkipped() async {
    _tasteSeen = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_tasteSeenKey, true);
  }

  /// Adopt a taste pulled from the account (set on the website or another
  /// device). Persists locally but does NOT re-push it.
  Future<void> applyRemoteTaste(List<String> genres, List<String> artists) async {
    if (genres.isEmpty && artists.isEmpty) return;
    _tasteGenres = List.unmodifiable(genres);
    _tasteArtists = List.unmodifiable(artists);
    _tasteSeen = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tasteKey, jsonEncode({'genres': genres, 'artists': artists}));
    await prefs.setBool(_tasteSeenKey, true);
  }

  Future<void> setAutoBackupEnabled(bool on) async {
    if (_autoBackupEnabled == on) return;
    _autoBackupEnabled = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoBackupKey, on);
  }

  /// Apply a text scale pulled from the account (set on the website or another
  /// device). Persists it locally so it survives offline, but does NOT re-push
  /// it — this value came from the account already.
  Future<void> applyRemoteScale(double scale) async {
    if ((_userScale - scale).abs() < 0.001) return;
    _userScale = scale;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_textKey, scale);
  }

  Future<void> markTourSeen() async {
    _tourSeen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_tourKey, true);
  }

  Future<void> setUserScale(double scale) async {
    _userScale = scale;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_textKey, scale);
    onScaleChanged?.call(scale); // sync to the account (shared with the website)
  }

  /// The final text scale to apply, given the device's requested scale.
  /// `min(device, cap) × user`, bounded by the combined ceiling.
  double effectiveScale(double deviceScale) {
    final capped = deviceScale.clamp(0.0, maxDeviceTextScale);
    return (baseScale * capped * _userScale).clamp(0.0, maxCombinedScale);
  }
}
