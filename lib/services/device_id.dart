import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// A stable, random id for THIS device — not the listener, not the account.
///
/// Multi-device listening is summed by giving each device its own slot at
/// `users/{uid}/devices/{deviceId}` and adding the slots up (see
/// services/insights mergeDeviceStats). That only works if a device keeps the
/// same id across sessions, so it overwrites its own slot instead of spawning a
/// new one every launch — which would multiply the totals. Persisted in
/// SharedPreferences; a reinstall is simply a new device, the honest answer.
///
/// Not an identifier of a person: a random value with no meaning, sent only to
/// the listener's own account documents.
class DeviceId {
  static const _key = 'mehfil.deviceId.v1';
  static String? _cached;

  static Future<String> get() async {
    if (_cached != null) return _cached!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_key);
      if (existing != null && existing.isNotEmpty) return _cached = existing;
      final id = _random();
      await prefs.setString(_key, id);
      return _cached = id;
    } catch (_) {
      // Storage unavailable: a per-run id is still stable for the process life,
      // enough not to double-count within a session.
      return _cached ??= _random();
    }
  }

  static String _random() {
    final r = Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
