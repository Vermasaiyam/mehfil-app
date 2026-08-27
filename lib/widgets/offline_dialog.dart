import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/connectivity_service.dart';
import '../theme.dart';

/// A friendly "you're offline" popup for the few things that genuinely need a
/// connection — adding new music, signing in, signing out.
Future<void> showOfflineDialog(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppInk.c800,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, color: Gold.c400, size: 20),
          const SizedBox(width: 10),
          const Text("You're offline",
              style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
        ],
      ),
      content: Text(message,
          style: const TextStyle(color: Cream.c200, fontSize: 13.5, height: 1.5)),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(
              backgroundColor: Cream.c50, foregroundColor: AppInk.c900),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
}

/// True (and shows the popup) when offline — a synchronous one-liner guard for
/// network actions: `if (blockedOffline(context, '…')) return;`
bool blockedOffline(BuildContext context, String message) {
  if (context.read<ConnectivityService>().online) return false;
  showOfflineDialog(context, message);
  return true;
}
