import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/blocklist_service.dart';
import '../theme.dart';

/// Greys out a song the listener has blocked, wherever it is listed, and asks
/// before letting it play again.
///
/// A block used to be invisible: the song sat in History, a mix or a search
/// result looking exactly like every other row, and tapping it either did
/// nothing or quietly played the next song instead. Both read as a bug. So a
/// blocked song now LOOKS blocked — dimmed, with the reason a tap away — and
/// the only way past it is to lift the block on purpose.
///
/// Modelled on [OfflineBlock], which solves the same shape of problem for a
/// song that cannot stream: dim, swallow the tap, say why.
class BlockedBlock extends StatelessWidget {
  const BlockedBlock({
    super.key,
    required this.track,
    required this.child,
    this.onAllowed,
    this.enabled = true,
  });

  final Track track;
  final Widget child;

  /// Called after the listener unblocks from the dialog — normally "now play
  /// the song they just asked for", so confirming lands where they expected.
  final VoidCallback? onAllowed;

  /// Off while multi-selecting, where a tap means "tick this", not "play it".
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    // Rebuilds when anything is blocked or unblocked, so a row un-greys the
    // moment the block is lifted — including from another screen.
    return ValueListenableBuilder<int>(
      valueListenable: BlocklistService.instance.revision,
      builder: (context, _, __) {
        if (!BlocklistService.instance.isBlocked(track)) return child;
        return Stack(
          children: [
            Opacity(opacity: 0.4, child: IgnorePointer(child: child)),
            // THE MARK IS WHAT TELLS THE TWO APART. Dimming alone already
            // means "not available offline" everywhere in this app
            // (OfflineBlock), so a blocked song that was ONLY dimmed was
            // indistinguishable from one waiting for a connection — two
            // problems with completely different answers. The ⊘ is the same
            // sign the menu and the Blocked screen use for this.
            const Positioned(left: 8, top: 8, child: BlockedMark()),
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => confirmUnblock(context, track, onAllowed: onAllowed),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The ⊘ badge that says BLOCKED rather than merely unavailable.
///
/// Full strength on purpose — it sits OUTSIDE the dimmed child, because a mark
/// faded to 40% beside faded artwork is exactly the thing that was unreadable.
class BlockedMark extends StatelessWidget {
  const BlockedMark({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppInk.c900.withValues(alpha: 0.82),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.block_rounded, size: 13, color: Cream.c200),
      );
}

/// Ask whether to lift the block on [track], and lift it if they say yes.
///
/// Names what is actually in the way. "Unblock this song" on a song held back
/// by its artist would be a lie — and a button that leaves the row exactly as
/// grey as it was is worse than no button.
Future<bool> confirmUnblock(
  BuildContext context,
  Track track, {
  VoidCallback? onAllowed,
}) async {
  final list = BlocklistService.instance;
  final artists = list.blockedArtistsOf(track);
  final songBlocked = list.isBlockedSong(track);
  if (!songBlocked && artists.isEmpty) return false;

  final messenger = ScaffoldMessenger.of(context);
  final String title;
  final String body;
  if (artists.isEmpty) {
    title = 'Unblock this song?';
    body = '"${track.title}" is blocked, so it never plays. '
        'Unblock it and play it now?';
  } else if (!songBlocked && artists.length == 1) {
    title = 'Unblock ${artists.first}?';
    body = '"${track.title}" is by ${artists.first}, who you blocked. '
        'Unblocking plays this song and lets their other songs back too.';
  } else if (!songBlocked) {
    // Several blocked artists on one credit, none of them the song itself.
    title = 'Unblock these artists?';
    body = '"${track.title}" is by ${artists.join(' and ')}, who you blocked. '
        'Unblocking plays this song and lets their other songs back too.';
  } else {
    final who = artists.join(' and ');
    title = 'Unblock this song?';
    body = '"${track.title}" is blocked, and so ${artists.length == 1 ? 'is' : 'are'} $who. '
        'Unblocking lifts both so it can play.';
  }

  final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep it blocked'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Unblock and play'),
            ),
          ],
        ),
      ) ??
      false;
  if (!yes) return false;

  final lifted = await list.allowAgain(track);
  // Say what was lifted, with a way back: unblocking an ARTIST is a bigger
  // change than the one row they tapped, and they should be able to undo it
  // without hunting through Settings.
  final what = lifted.artists.isEmpty
      ? 'Unblocked.'
      : 'Unblocked ${lifted.artists.join(' and ')}.';
  messenger.showSnackBar(SnackBar(
    content: Text(what),
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () async {
        if (lifted.song) await list.blockSong(track);
        for (final name in lifted.artists) {
          await list.blockArtist(name);
        }
      },
    ),
  ));
  onAllowed?.call();
  return true;
}
