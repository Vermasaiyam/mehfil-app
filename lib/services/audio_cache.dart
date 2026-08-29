import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the audio of songs you've played on disk, so they can play again with
/// no network. just_audio's LockCachingAudioSource writes the stream to a file
/// as it plays; this owns where those files live and remembers which songs have
/// finished downloading (so we only promise offline playback for complete ones).
class AudioCache {
  static const _idsKey = 'mehfil.audioCache.ids';
  static const _pinnedKey = 'mehfil.audioCache.pinned';
  static const _maxFiles = 300; // a generous ceiling; oldest evicted

  Directory? _dir;
  Set<String> _ids = {};
  // Songs the listener chose to keep offline (a downloaded playlist). Pinned
  // files are never evicted by the LRU ceiling and survive a cache clear — the
  // auto-cache is disposable, a download is not.
  Set<String> _pinned = {};
  bool _loaded = false;

  Future<Directory> _cacheDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/mehfil_audio');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  /// Warm the in-memory id sets from storage, so the SYNC checks
  /// ([isCachedSync]/[isPinnedSync]) that drive offline-mode greying are correct
  /// from the first frame rather than empty until an async cache call runs.
  Future<void> ensureLoaded() => _ensure();

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _ids = (prefs.getStringList(_idsKey) ?? const []).toSet();
      _pinned = (prefs.getStringList(_pinnedKey) ?? const []).toSet();
    } catch (_) {
      _ids = {};
      _pinned = {};
    }
  }

  /// Keep this song offline permanently (a downloaded playlist). Idempotent.
  Future<void> pin(String videoId) async {
    await _ensure();
    if (_pinned.add(videoId)) await _persistPinned();
  }

  /// Drop a song from the offline set — it becomes ordinary auto-cache again,
  /// free to be evicted or cleared. Does NOT delete the file here.
  Future<void> unpin(String videoId) async {
    await _ensure();
    if (_pinned.remove(videoId)) await _persistPinned();
  }

  bool isPinnedSync(String videoId) => _pinned.contains(videoId);

  /// Delete a song's cached bytes and forget it — used when a download is
  /// removed. Best-effort; a missing file is fine.
  Future<void> remove(String videoId) async {
    await _ensure();
    _pinned.remove(videoId);
    _ids.remove(videoId);
    try {
      final f = await fileFor(videoId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    await _persist();
    await _persistPinned();
  }

  Future<void> _persistPinned() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedKey, _pinned.toList());
    } catch (_) {/* ignore */}
  }

  /// The file a video's audio is (or will be) cached in. Video ids are already
  /// filesystem-safe (A-Za-z0-9_-), so they are the filename.
  Future<File> fileFor(String videoId) async {
    final dir = await _cacheDir();
    return File('${dir.path}/$videoId');
  }

  /// Is this song fully cached and its file present?
  Future<bool> isCached(String videoId) async {
    await _ensure();
    if (!_ids.contains(videoId)) return false;
    return (await fileFor(videoId)).exists();
  }

  bool isCachedSync(String videoId) => _ids.contains(videoId);

  /// Mark a song fully downloaded (called when its download completes).
  Future<void> markCached(String videoId) async {
    await _ensure();
    if (_ids.contains(videoId)) return;
    _ids.add(videoId);
    await _persist();
    unawaited(_evictIfNeeded());
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_idsKey, _ids.toList());
    } catch (_) {/* ignore */}
  }

  /// Which ids to evict: the oldest non-pinned files past the ceiling. Pinned
  /// downloads are exempt — never counted toward the ceiling, never dropped.
  /// Pure and deterministic, so the policy is testable without a filesystem.
  @visibleForTesting
  static List<String> evictionTargets(
      List<String> idsOldestFirst, Set<String> pinned, int max) {
    final evictable = idsOldestFirst.where((id) => !pinned.contains(id)).toList();
    final over = evictable.length - max;
    return over <= 0 ? const [] : evictable.take(over).toList();
  }

  /// Keep the cache bounded: drop the oldest files past the ceiling.
  Future<void> _evictIfNeeded() async {
    try {
      final dir = await _cacheDir();
      final files = dir.listSync().whereType<File>().toList()
        ..sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
      final targets =
          evictionTargets(files.map((f) => f.uri.pathSegments.last).toList(), _pinned, _maxFiles)
              .toSet();
      if (targets.isEmpty) return;
      for (final f in files) {
        final id = f.uri.pathSegments.last;
        if (!targets.contains(id)) continue;
        _ids.remove(id);
        try {
          await f.delete();
        } catch (_) {}
      }
      await _persist();
    } catch (_) {/* eviction is best-effort */}
  }

  /// Cache usage for the Settings readout: `tracked` is the manageable offline
  /// set (auto-cached + pinned) — what "Saved for offline" means and what
  /// per-song remove can delete; `total` is every byte on disk, incl. orphan
  /// play-and-forget files left when automatic backup is off. The headline shows
  /// `tracked` so removing a song always moves it; Clear uses `total` so residual
  /// orphans are still wipeable.
  Future<({int tracked, int total})> usage() async {
    await _ensure();
    try {
      final dir = await _cacheDir();
      var tracked = 0, total = 0;
      for (final f in dir.listSync().whereType<File>()) {
        final size = f.statSync().size;
        total += size;
        final id = f.uri.pathSegments.last;
        if (_ids.contains(id) || _pinned.contains(id)) tracked += size;
      }
      return (tracked: tracked, total: total);
    } catch (_) {
      return (tracked: 0, total: 0);
    }
  }

  /// Clear the disposable auto-cache. Downloaded (pinned) songs are KEPT — the
  /// listener chose those for offline, and a cache clear should not silently
  /// take them away.
  Future<void> clear() async {
    await _ensure();
    try {
      final dir = await _cacheDir();
      for (final f in dir.listSync().whereType<File>()) {
        if (_pinned.contains(f.uri.pathSegments.last)) continue;
        try {
          await f.delete();
        } catch (_) {}
      }
    } catch (_) {}
    _ids = _ids.intersection(_pinned); // keep downloads' ids, drop the rest
    await _persist();
    if (kDebugMode) debugPrint('Mehfil: audio cache cleared (downloads kept)');
  }

  /// Wipe EVERYTHING — the auto-cache AND the manual downloads (pinned). Used by
  /// "clear offline" so nothing is left half-cleared: every cached file is gone,
  /// both id sets are empty. The caller also clears any list badges.
  Future<void> clearAll() async {
    await _ensure();
    try {
      final dir = await _cacheDir();
      for (final f in dir.listSync().whereType<File>()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    } catch (_) {}
    _ids = {};
    _pinned = {};
    await _persist();
    await _persistPinned(); // else the pinned ids reload on restart
    if (kDebugMode) debugPrint('Mehfil: audio cache fully cleared (downloads too)');
  }
}
