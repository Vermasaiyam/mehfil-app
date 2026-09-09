import 'package:flutter/material.dart';

import '../services/update_service.dart';
import '../theme.dart';
import '../nav.dart';

/// The blocking update gate. Shown OVER the whole app when the installed build
/// is too far behind (see [UpdateService.forced]) — there is no way past it but
/// to update, so very old builds cannot keep running. Dismissing (system back)
/// is swallowed. A quieter, dismissible prompt handles merely-available updates;
/// this is only for the ones that must happen.
class ForceUpdateScreen extends StatelessWidget {
  const ForceUpdateScreen({super.key, required this.service});

  final UpdateService service;

  @override
  Widget build(BuildContext context) {
    final info = service.info;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppInk.c800,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.system_update_rounded, color: Gold.c400, size: 56),
                  const SizedBox(height: 22),
                  const Text(
                    'Time to update Mehfil',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Cream.c50, fontSize: 22, fontFamily: 'Montserrat', fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    info != null && info.versionName.isNotEmpty
                        ? 'Version ${info.versionName} is out, and this build is too old to keep using. Update to carry on — your playlists and listening stay put.'
                        : 'This build is too old to keep using. Update to carry on — your playlists and listening stay put.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Cream.c400, fontSize: 14.5, height: 1.45),
                  ),
                  if (info != null && info.notes.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      info.notes,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Cream.c600, fontSize: 12.5, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Gold.c400,
                        foregroundColor: AppInk.c800,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      // Starts the in-app download+install; the app switches to
                      // the blocking UpdatingScreen while it runs.
                      onPressed: () => service.startUpdate(),
                      child: const Text('Update now',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Downloads and installs the new version — the download keeps going even if you leave.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Cream.c600.withValues(alpha: 0.8), fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The blocking progress screen shown WHILE an update downloads and installs
/// (UpdateService.updating). Nothing else can be done meanwhile — the whole app
/// is gated on it. The download is a direct streamed pull; this screen reflects
/// its progress, offers Cancel while it runs (optional updates only), and — on a
/// failed or finished-downloading state — Retry, a browser fallback, and a way
/// out for a non-forced update.
class UpdatingScreen extends StatelessWidget {
  const UpdatingScreen({super.key, required this.service, required this.forced});

  final UpdateService service;
  final bool forced;

  @override
  Widget build(BuildContext context) {
    final error = service.updateError;
    final installing = service.installing;
    final pct = (service.progress * 100).clamp(0, 100).round();

    final String title;
    final String subtitle;
    if (error != null) {
      title = 'Update failed';
      subtitle = error;
    } else if (installing) {
      title = 'Almost done';
      subtitle = 'Follow the prompt to finish installing. Your playlists and listening stay put.';
    } else {
      title = 'Updating Mehfil';
      subtitle = 'Downloading the new version… $pct%\nThis keeps going even if you leave the app.';
    }

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppInk.c800,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    error != null ? Icons.error_outline_rounded : Icons.system_update_rounded,
                    color: Gold.c400,
                    size: 52,
                  ),
                  const SizedBox(height: 22),
                  Text(title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Cream.c50, fontSize: 21, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  Text(subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Cream.c400, fontSize: 14, height: 1.45)),
                  const SizedBox(height: 24),

                  // The bar: determinate while downloading, indeterminate once the
                  // installer has taken over (there is no percentage for that).
                  if (error == null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: installing ? null : service.progress,
                        minHeight: 6,
                        backgroundColor: AppInk.c600,
                        valueColor: const AlwaysStoppedAnimation(Gold.c400),
                      ),
                    ),

                  // While a download is running, let an optional update be
                  // cancelled outright — a forced one stays a gate.
                  if (error == null && !installing && !forced) ...[
                    const SizedBox(height: 18),
                    TextButton(
                      onPressed: () => service.dismissUpdating(),
                      child: const Text('Cancel',
                          style: TextStyle(color: Cream.c400)),
                    ),
                  ],

                  // Recovery: retry, a browser fallback, and (optional only) exit.
                  if (error != null || installing) ...[
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Gold.c400,
                          foregroundColor: AppInk.c800,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: () => service.retryUpdate(),
                        child: Text(installing ? 'Retry install' : 'Try again',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () async {
                        final ok = await service.openWebsiteDownload();
                        if (!ok && context.mounted) {
                          rootMessenger.showSnackBar(const SnackBar(
                              content: Text('Could not open the website. Try again.')));
                        }
                      },
                      child: const Text('Get the app from the website',
                          style: TextStyle(color: Cream.c400)),
                    ),
                    if (!forced)
                      TextButton(
                        onPressed: () => service.dismissUpdating(),
                        child: const Text('Not now', style: TextStyle(color: Cream.c600)),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
