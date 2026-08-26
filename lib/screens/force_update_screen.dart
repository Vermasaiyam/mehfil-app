import 'package:flutter/material.dart';

import '../services/update_service.dart';
import '../theme.dart';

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
                        color: Cream.c50, fontSize: 22, fontFamily: 'Georgia'),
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
                      onPressed: () async {
                        final ok = await service.openUpdate();
                        if (!ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                              content: Text(
                                  'Could not open the download. Check your connection and try again.')));
                        }
                      },
                      child: const Text('Update now',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Opens the download in your browser, then Android installs it over the app.',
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
