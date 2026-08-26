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
      NetworkQuality.offline => (
          'Offline — saved music still plays. New music needs a connection.',
          Icons.wifi_off_rounded,
          const Color(0xFF3A2A2A),
          const Color(0xFFE58B8B),
        ),
      NetworkQuality.veryPoor => (
          'Very poor connection — playing from cache where possible.',
          Icons.signal_wifi_statusbar_connected_no_internet_4_rounded,
          const Color(0xFF3A332A),
          const Color(0xFFE5C78B),
        ),
      NetworkQuality.poor => (
          'Poor connection — some things may load slowly.',
          Icons.network_check_rounded,
          const Color(0xFF33332A),
          const Color(0xFFE5DE8B),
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
              color: bg,
              padding: EdgeInsets.fromLTRB(16, 8 + MediaQuery.paddingOf(context).top, 16, 8),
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
