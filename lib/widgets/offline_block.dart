import 'package:flutter/material.dart';
import '../nav.dart';
import '../theme.dart';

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
        // The twin of BlockedBlock's ⊘, and the reason both exist: dimming on
        // its own said "something is wrong with this row" and left which
        // problem — no connection, or a block you made — to guesswork. A cloud
        // with a line through it is the one people already read as offline.
        Positioned(
          left: 8,
          top: 8,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppInk.c900.withValues(alpha: 0.82),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.cloud_off_rounded,
                size: 13, color: Cream.c200),
          ),
        ),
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
