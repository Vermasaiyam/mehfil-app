import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/network_quality.dart';
import '../theme.dart';

/// A quiet strip that appears when the connection is offline OR poor. Playback
/// is never touched — saved/buffered music keeps going; this just explains why
/// new music or search may be slow, and slides away when the connection is fine.
/// Graded from NetworkQualityService (offline / very poor / poor).
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final q = context.watch<NetworkQualityService>().quality;

    final (String? message, IconData icon, Color bg, Color fg) = switch (q) {
      // On-theme ink, not a red alarm bar — offline is a normal state here
      // (saved music plays), so the strip is a calm note, tinted by a thin
      // accent underline rather than a full red wash.
      NetworkQuality.offline => (
          'Offline — showing your downloads. New music needs a connection.',
          Icons.wifi_off_rounded,
          AppInk.c700,
          Gold.c400,
        ),
      NetworkQuality.veryPoor => (
          'Very poor connection — playing from your downloads where possible.',
          Icons.signal_wifi_statusbar_connected_no_internet_4_rounded,
          AppInk.c700,
          Gold.c400,
        ),
      NetworkQuality.poor => (
          'Poor connection — some things may load slowly.',
          Icons.network_check_rounded,
          AppInk.c700,
          Gold.c400,
        ),
      NetworkQuality.good => (null, Icons.wifi_rounded, Colors.transparent, Colors.transparent),
    };

    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      child: message == null
          ? const SizedBox(width: double.infinity, height: 0)
          // The status-bar inset lives HERE rather than around this widget in
          // the shell, because a SafeArea pads even when its child is empty.
          : Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: bg,
                border: Border(bottom: BorderSide(color: fg.withValues(alpha: 0.5), width: 1)),
              ),
              padding: EdgeInsets.fromLTRB(16, 6 + MediaQuery.paddingOf(context).top, 16, 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: fg, size: 15),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(message, style: TextStyle(color: Cream.c200, fontSize: 11.5)),
                  ),
                ],
              ),
            ),
    );
  }
}
