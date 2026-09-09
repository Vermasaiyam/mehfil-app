import 'package:flutter/material.dart';
import '../nav.dart';

/// Greys out [child] and swallows taps with a short note — Spotify-style locking
/// of content that isn't available offline. Used across the library, home and
/// search so anything you can't play right now reads as unavailable, not broken.
/// "Available" spans BOTH the auto-cache (songs you've played) and manual
/// downloads, so this only ever locks things that genuinely can't play.
class OfflineBlock extends StatelessWidget {
  const OfflineBlock({
    super.key,
    required this.blocked,
    required this.child,
    this.message = 'Not available offline — connect to play this.',
  });

  final bool blocked;
  final Widget child;
  final String message;

  @override
  Widget build(BuildContext context) {
    if (!blocked) return child;
    return Stack(
      children: [
        Opacity(opacity: 0.4, child: IgnorePointer(child: child)),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => rootMessenger.showSnackBar(
              SnackBar(
                content: Text(message),
                duration: const Duration(seconds: 2),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
