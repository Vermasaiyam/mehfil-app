import 'dart:async';

import 'package:flutter/foundation.dart';

/// How good the connection FEELS, independent of the player state (a POOR
/// network with a song PLAYING from buffer is a perfectly valid combination).
/// Deliberately NOT merged into the playback enum.
enum NetworkQuality { good, poor, veryPoor, offline }

/// Pure classifier from PASSIVE signals only — it makes no network calls of its
/// own, so it costs nothing. Fed by things the app already does: connectivity,
/// how long playback buffered, and the latency/failures of requests already in
/// flight. `now`-free, so it is unit-tested directly.
///
/// Thresholds are intentionally forgiving: the point is to tell "fine" from
/// "struggling", not to measure Mbps. Empty signals ⇒ GOOD (assume fine until
/// something says otherwise), so a quiet app never looks degraded.
NetworkQuality classifyQuality({
  required bool online,
  required List<int> recentLatenciesMs,
  required int recentFailures,
}) {
  if (!online) return NetworkQuality.offline;
  if (recentLatenciesMs.isEmpty && recentFailures == 0) return NetworkQuality.good;
  final avg = recentLatenciesMs.isEmpty
      ? 0
      : recentLatenciesMs.reduce((a, b) => a + b) ~/ recentLatenciesMs.length;
  if (recentFailures >= 3 || avg > 2500) return NetworkQuality.veryPoor;
  if (recentFailures >= 1 || avg > 1000) return NetworkQuality.poor;
  return NetworkQuality.good;
}

/// The live quality, from a rolling 60-second window of passive samples. A cheap
/// timer re-evaluates so a bad spell decays back to GOOD once it's over — no
/// probes, no Firebase, no Spotify, no backend traffic of any kind.
class NetworkQualityService extends ChangeNotifier {
  NetworkQualityService() {
    _decay = Timer.periodic(const Duration(seconds: 15), (_) => _reclassify());
  }

  static const _windowMs = 60_000;

  final List<(int, int)> _latencies = []; // (ts, latencyMs) of good requests/buffers
  final List<int> _failures = []; // ts of timeouts/errors
  bool _online = true;
  NetworkQuality _quality = NetworkQuality.good;
  Timer? _decay;

  NetworkQuality get quality => _quality;
  bool get online => _online;

  /// From the connectivity layer. Offline dominates every other signal.
  void setOnline(bool value) {
    if (value == _online) return;
    _online = value;
    _reclassify();
  }

  /// A request the app already made finished: feed its latency (or a failure).
  void report({required int latencyMs, required bool ok, int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (ok) {
      _latencies.add((now, latencyMs));
    } else {
      _failures.add(now);
    }
    _reclassify(now: now);
  }

  /// A playback buffering episode — the clearest "the network is slow right now"
  /// signal there is, and it costs nothing (just_audio reports it anyway).
  void reportBuffering(Duration d) => report(latencyMs: d.inMilliseconds, ok: true);

  void _reclassify({int? now}) {
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    _latencies.removeWhere((e) => t - e.$1 > _windowMs);
    _failures.removeWhere((f) => t - f > _windowMs);
    final next = classifyQuality(
      online: _online,
      recentLatenciesMs: _latencies.map((e) => e.$2).toList(),
      recentFailures: _failures.length,
    );
    if (next != _quality) {
      _quality = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _decay?.cancel();
    super.dispose();
  }
}
