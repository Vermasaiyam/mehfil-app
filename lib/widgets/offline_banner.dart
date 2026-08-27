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

    final (String? message, IconData icon) = switch (q) {
      NetworkQuality.offline => (
          'Offline — showing your downloads.',
          Icons.wifi_off_rounded,
        ),
      NetworkQuality.veryPoor => (
          'Very poor connection — playing from downloads.',
          Icons.signal_wifi_statusbar_connected_no_internet_4_rounded,
        ),
      NetworkQuality.poor => (
          'Poor connection — some things load slowly.',
          Icons.network_check_rounded,
        ),
      NetworkQuality.good => (null, Icons.wifi_rounded),
    };

    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      child: message == null
          ? const SizedBox(width: double.infinity, height: 0)
          // A clearly-visible gold-tinted strip — NOT red, but not the near-black
          // it was, which read as an empty gap on the dark home. Slim: the strip
          // itself is only a couple of lines tall, the status-bar inset lives
          // here (a SafeArea would pad even when empty).
          : Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Gold.c400.withValues(alpha: 0.14),
                border: Border(
                    bottom: BorderSide(
                        color: Gold.c400.withValues(alpha: 0.5), width: 1)),
              ),
              padding: EdgeInsets.fromLTRB(16, 5 + MediaQuery.paddingOf(context).top, 16, 5),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Gold.c400, size: 14),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(message,
                        style: const TextStyle(color: Cream.c50, fontSize: 11.5)),
                  ),
                ],
              ),
            ),
    );
  }
}
