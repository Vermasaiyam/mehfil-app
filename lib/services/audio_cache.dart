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
  static const _maxFiles = 300; // a generous ceiling; oldest evicted

  Directory? _dir;
  Set<String> _ids = {};
  bool _loaded = false;

  Future<Directory> _cacheDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/mehfil_audio');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _ids = (prefs.getStringList(_idsKey) ?? const []).toSet();
    } catch (_) {
      _ids = {};
    }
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

  /// Keep the cache bounded: drop the oldest files past the ceiling.
  Future<void> _evictIfNeeded() async {
    try {
      final dir = await _cacheDir();
      final files = dir
          .listSync()
          .whereType<File>()
          .toList()
        ..sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
      if (files.length <= _maxFiles) return;
      for (final f in files.take(files.length - _maxFiles)) {
        final id = f.uri.pathSegments.last;
        _ids.remove(id);
        try {
          await f.delete();
        } catch (_) {}
      }
      await _persist();
    } catch (_) {/* eviction is best-effort */}
  }

  /// Total bytes on disk, for a Settings readout.
  Future<int> sizeBytes() async {
    try {
      final dir = await _cacheDir();
      var total = 0;
      for (final f in dir.listSync().whereType<File>()) {
        total += f.statSync().size;
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clear() async {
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
    await _persist();
    if (kDebugMode) debugPrint('Mehfil: audio cache cleared');
  }
}
