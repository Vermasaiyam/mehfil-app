import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// Putting a downloaded song straight onto a plugged-in drive.
///
/// A pendrive on OTG (or an SD card) is not a folder this app can write to by
/// path — Android only lets it through the system's own folder picker, and the
/// whole of that lives in android/.../UsbExport.kt. This is the doorway to it.
///
/// Everything here is silent about failure and answers "no drive" when it
/// cannot tell, because the one thing this must never do is get in the way of
/// a download that was going to the phone anyway.
class UsbExport {
  static const _channel = MethodChannel('ai.mehfil/usb');

  /// What is plugged in — "USB drive", "SD card" — or null when there is
  /// nothing, which is the usual answer and the one that leaves the download
  /// flow exactly as it was.
  static Future<String?> drive() async {
    if (!Platform.isAndroid) return null;
    try {
      final label = await _channel.invokeMethod<String>('drive');
      final name = label?.trim();
      return (name == null || name.isEmpty) ? null : name;
    } catch (_) {
      return null;
    }
  }

  /// Copy finished downloads onto the drive, asking for the folder the first
  /// time (the grant is remembered afterwards).
  ///
  /// Returns what landed and where, or null if nothing did — the listener
  /// backing out of the picker, an unplugged drive, a full one. The caller
  /// decides what to do then; it does NOT silently fall back, because "saved"
  /// when it went somewhere else is worse than "could not".
  static Future<UsbSaved?> save(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return null;
    try {
      final answer = await _channel.invokeMethod<String>('save', {'paths': paths});
      return UsbSaved.parse(answer);
    } catch (_) {
      return null;
    }
  }
}

/// How many files landed, and the name of the folder they landed in.
class UsbSaved {
  const UsbSaved(this.count, this.folder);

  final int count;
  final String folder;

  /// The platform's `"<count>|<folder>"`, or null for anything else — an empty
  /// answer, a count of zero, a shape we don't recognise.
  static UsbSaved? parse(String? raw) {
    if (raw == null) return null;
    final at = raw.indexOf('|');
    if (at <= 0) return null;
    final count = int.tryParse(raw.substring(0, at)) ?? 0;
    if (count <= 0) return null;
    final folder = raw.substring(at + 1).trim();
    return UsbSaved(count, folder.isEmpty ? 'the drive' : folder);
  }

  String get message =>
      count == 1 ? 'Saved to $folder.' : '$count files saved to $folder.';
}
