import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/track.dart';
import '../nav.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// The whole download journey from a tap: pick a format, watch progress, then
/// the share sheet to save the file(s). One call, used by the player and the
/// multi-select bars.
Future<void> downloadFlow(BuildContext context, List<Track> tracks) async {
  if (tracks.isEmpty) return;
  if (tappedTwice('download')) return; // ignore a double-tap on the download button
  final c = context.read<PlayerController>();
  final messenger = ScaffoldMessenger.of(context);
  if (!c.online) {
    messenger.showSnackBar(const SnackBar(
        content: Text("You're offline — connect to download.")));
    return;
  }

  final video = await _pickFormat(context, tracks.length);
  if (video == null || !context.mounted) return;

  final progress = ValueNotifier<String>('Preparing…');
  // Flipped by the dialog's Cancel button; downloadSongs polls it and stops.
  final cancelled = ValueNotifier<bool>(false);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProgressDialog(progress, cancelled),
  );

  final result = await c.downloadSongs(
    tracks,
    video: video,
    cancelled: () => cancelled.value,
    progress: (done, total) => progress.value = cancelled.value
        ? 'Cancelling…'
        : total <= 1
            ? 'Downloading…'
            : 'Downloading $done of $total…',
  );

  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  progress.dispose();
  cancelled.dispose();

  if (result.offline) {
    messenger.showSnackBar(const SnackBar(
        content: Text("You're offline — connect to download.")));
    return;
  }
  // Share whatever completed before a cancel, but do not badger with a failure
  // message — the user asked to stop.
  if (result.paths.isNotEmpty) {
    await SharePlus.instance.share(
        ShareParams(files: result.paths.map((p) => XFile(p)).toList()));
  }
  final msg = result.cancelled
      ? (result.ok == 0
          ? 'Download cancelled.'
          : 'Cancelled — ${result.ok} already saved.')
      : result.ok == 0
          ? 'Could not download that. Try again.'
          : result.failed == 0
              ? (result.ok == 1
                  ? 'Ready — choose where to save it.'
                  : '${result.ok} songs ready — choose where to save them.')
              : '${result.ok} ready, ${result.failed} could not be downloaded.';
  messenger.showSnackBar(SnackBar(content: Text(msg)));
}

/// Returns true for video (.mp4), false for audio (.m4a), null if cancelled.
Future<bool?> _pickFormat(BuildContext context, int count) {
  final what = count == 1 ? 'this song' : '$count songs';
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 16),
            Text('Download $what',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 18, fontFamily: 'Georgia')),
            const SizedBox(height: 4),
            Text('Saved to your device — pick a format.',
                style: TextStyle(color: Cream.c400, fontSize: 12.5)),
            const SizedBox(height: 16),
            _FormatTile(
              icon: Icons.music_note_rounded,
              title: 'Audio (.m4a)',
              subtitle: 'Just the song — smaller, plays everywhere',
              onTap: () => Navigator.of(context).pop(false),
            ),
            const SizedBox(height: 10),
            _FormatTile(
              icon: Icons.movie_rounded,
              title: 'Video (.mp4)',
              subtitle: 'The full video with sound',
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    ),
  );
}

class _FormatTile extends StatelessWidget {
  const _FormatTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppInk.c700,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, color: Gold.c400, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                  Text(subtitle,
                      style: const TextStyle(color: Cream.c600, fontSize: 11.5)),
                ],
              ),
            ),
            const Icon(Icons.download_rounded, color: Cream.c400, size: 20),
          ],
        ),
      ),
    );
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog(this.label, this.cancelled);
  final ValueListenable<String> label;
  final ValueNotifier<bool> cancelled;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppInk.c800,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400)),
                const SizedBox(width: 16),
                Flexible(
                  child: ValueListenableBuilder<String>(
                    valueListenable: label,
                    builder: (_, text, __) => Text(text,
                        style: const TextStyle(color: Cream.c200, fontSize: 14)),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              // Stops the download — the loop and the current transfer both check
              // this flag, so it takes effect within a moment even mid-transfer.
              child: ValueListenableBuilder<bool>(
                valueListenable: cancelled,
                builder: (_, isCancelling, __) => TextButton(
                  onPressed: isCancelling ? null : () => cancelled.value = true,
                  child: Text(isCancelling ? 'Cancelling…' : 'Cancel',
                      style: TextStyle(color: isCancelling ? Cream.c600 : Cream.c200)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
