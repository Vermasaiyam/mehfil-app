import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/connectivity_service.dart';
import '../theme.dart';

/// A quiet strip that appears only when the phone is offline — the website's
/// network note. Saved music keeps playing; this just explains why new music
/// won't load, and slides away the moment the connection is back.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final offline = context.watch<ConnectivityService>().offline;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      child: !offline
          ? const SizedBox(width: double.infinity, height: 0)
          : Container(
              width: double.infinity,
              color: const Color(0xFF3A2A2A),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.wifi_off_rounded, color: Color(0xFFE58B8B), size: 15),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      "Offline — saved music still plays. New music needs a connection.",
                      style: TextStyle(color: Cream.c200, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
