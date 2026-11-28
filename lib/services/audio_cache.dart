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
  // ...AND A CEILING IN BYTES. A count alone is no bound at all: 300 songs at
  // 320 kbps was ~3 GB of automatic cache nobody asked for. Past this, the
  // oldest play-and-forget files go whatever their number. Downloads the
  // listener chose to keep (pinned) are never counted and never dropped.
  static const _maxBytes = 400 * 1024 * 1024;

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
      List<String> idsOldestFirst, Set<String> pinned, int max,
      {Map<String, int>? sizes, int? maxBytes}) {
    final evictable = idsOldestFirst.where((id) => !pinned.contains(id)).toList();
    final over = evictable.length - max;
    final out = over <= 0 ? <String>[] : evictable.take(over).toList();
    // Then by size: drop oldest-first until what is left fits. Only when sizes
    // are given, so the count-only policy (and its tests) is unchanged.
    if (sizes != null && maxBytes != null) {
      final gone = out.toSet();
      var kept = evictable.where((id) => !gone.contains(id)).fold<int>(0, (a, id) => a + (sizes[id] ?? 0));
      for (final id in evictable) {
        if (kept <= maxBytes) break;
        if (gone.add(id)) {
          out.add(id);
          kept -= sizes[id] ?? 0;
        }
      }
    }
    return out;
  }

  /// Keep the cache bounded: drop the oldest files past the ceiling.
  ///
  /// STAT EACH FILE ONCE, AND OFF THE UI THREAD. This used to sort with
  /// `statSync()` inside the comparator, which is a filesystem syscall per
  /// COMPARISON — at the 300-file ceiling that is ~2,500 comparisons, so about
  /// five thousand blocking stats, and `markCached` runs this every time a song
  /// finishes caching. On a phone that is a visible freeze in the middle of
  /// listening, which is exactly what it felt like.
  ///
  /// Now: walk the directory as a stream, take each file's timestamp once, and
  /// sort on the value already in hand — n stats instead of ~2n·log n, none of
  /// them synchronous, and `await for` yields between entries so frames keep
  /// being drawn while it works.
  ///
  /// The POLICY is untouched: same oldest-first order, same [evictionTargets],
  /// same files deleted.
  Future<void> _evictIfNeeded() async {
    try {
      final dir = await _cacheDir();
      final dated = <({File file, DateTime modified})>[];
      final sizes = <String, int>{};
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        try {
          final st = await entry.stat();
          dated.add((file: entry, modified: st.modified));
          sizes[entry.uri.pathSegments.last] = st.size;
        } catch (_) {
          // Vanished mid-walk (a concurrent clear) — it needs no eviction.
        }
      }
      dated.sort((a, b) => a.modified.compareTo(b.modified));
      final targets = evictionTargets(
              dated.map((e) => e.file.uri.pathSegments.last).toList(), _pinned, _maxFiles,
              sizes: sizes, maxBytes: _maxBytes)
          .toSet();
      if (targets.isEmpty) return;
      for (final e in dated) {
        final id = e.file.uri.pathSegments.last;
        if (!targets.contains(id)) continue;
        _ids.remove(id);
        try {
          await e.file.delete();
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
      // Streamed and async: Settings opens straight onto this, and a sync walk
      // of a full cache held the sheet's first frame.
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        final int size;
        try {
          size = (await entry.stat()).size;
        } catch (_) {
          continue; // gone while we walked
        }
        total += size;
        final id = entry.uri.pathSegments.last;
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
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        if (_pinned.contains(entry.uri.pathSegments.last)) continue;
        try {
          await entry.delete();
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
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        try {
          await entry.delete();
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
