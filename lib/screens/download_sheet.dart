import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../main.dart';
import '../models/track.dart';
import '../nav.dart';
import '../services/usb_export.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/sheet_frame.dart';

/// The whole download journey from a tap: pick a format, then a live list of
/// every song being downloaded — each cancellable on its own, plus Cancel all —
/// and finally the share sheet to save the finished files.
///
/// It does NOT block the screen: the run happens in the background (on the
/// controller), the list is a dismissible sheet, and closing it leaves a banner
/// that reopens the list or cancels everything.
Future<void> downloadFlow(BuildContext context, List<Track> tracks) async {
  if (tracks.isEmpty) return;
  if (tappedTwice('download')) return; // ignore a double-tap on the download button
  final c = context.read<PlayerController>();
  final messenger = rootMessenger;
  if (!c.online) {
    messenger.showSnackBar(const SnackBar(
        content: Text("You're offline — connect to download.")));
    return;
  }

  final pick = await _pickFormat(context, tracks);
  if (pick == null || !context.mounted) return;
  final video = pick.video;
  final quality = pick.quality;

  // A download already running? APPEND into it so both land in one list/view
  // (an audio song and a video song together), instead of a separate run that
  // would clobber the first. The original flow below owns its completion.
  final existing = c.exportRun;
  if (existing != null && existing.active) {
    existing.append(tracks, video: video, quality: quality);
    if (context.mounted) await _showList(context, existing);
    return;
  }

  final mgr = DownloadManager(tracks, video: video, quality: quality);
  c.exportRun = mgr;
  // Start the run in the background — it keeps going whether or not the sheet
  // (or the banner) is on screen.
  final run = c.runDownloads(mgr);

  // Show the live list. Dismissible: the run continues if it's swiped away.
  if (context.mounted) await _showList(context, mgr);

  // Closed early while still working → a BOTTOM strip to reopen the list, not a
  // MaterialBanner (which Material pins to the top and covered the app). Stays up
  // until the run ends; tapping View opens the list and, if it's still going when
  // that's dismissed, the strip comes back so there's always a way in.
  void showProgress() {
    if (!mgr.active) return;
    messenger.showSnackBar(SnackBar(
      duration: const Duration(days: 1),
      backgroundColor: AppInk.c700,
      content: AnimatedBuilder(
        animation: mgr,
        builder: (_, __) => Text('Downloading ${mgr.doneCount}/${mgr.items.length}…',
            style: const TextStyle(color: Cream.c50, fontSize: 13.5)),
      ),
      action: SnackBarAction(
        label: 'View',
        textColor: Gold.c400,
        onPressed: () async {
          final ctx = navigatorKey.currentContext;
          if (ctx != null) await _showList(ctx, mgr);
          showProgress(); // reopen affordance persists while it's still working
        },
      ),
    ));
  }

  showProgress();

  // Wait for the run to finish, then clear the strip, offer the files, report.
  await run;
  if (identical(c.exportRun, mgr)) c.exportRun = null; // this run is done
  messenger.hideCurrentSnackBar();
  final saved = await _saveToDownloads(mgr);
  messenger.showSnackBar(SnackBar(content: Text(saved ?? _resultMessage(mgr))));
}

/// Save the finished files straight into the phone's Downloads folder
/// (Download/Mehfil, via MediaStore), once. On non-Android there's no MediaStore,
/// so it falls back to the share sheet. Returns a result message to show, or null
/// when there was nothing to save (the caller reports the download result then).
Future<String?> _saveToDownloads(DownloadManager mgr) async {
  if (mgr.shared) return null;
  final paths = mgr.donePaths;
  if (paths.isEmpty) return null;
  mgr.shared = true;

  if (!Platform.isAndroid) {
    await SharePlus.instance
        .share(ShareParams(files: paths.map((p) => XFile(p)).toList()));
    return null;
  }

  // Something plugged in? Then there is a choice worth offering, and it is only
  // offered when there IS one: with nothing connected — which is nearly always
  // — nothing is asked and the files go to the phone exactly as before.
  final drive = await UsbExport.drive();
  if (drive != null && await _askForDrive(drive) == true) {
    final onDrive = await UsbExport.save(paths);
    if (onDrive != null) return onDrive.message;
    // The picker was backed out of, the drive was pulled, the copy failed —
    // say so rather than quietly putting the songs somewhere else. The files
    // are still downloaded; Save can be tapped again.
    return 'Nothing was written to $drive.';
  }

  final store = MediaStore();
  var saved = 0;
  for (var i = 0; i < paths.length; i++) {
    final p = paths[i];
    try {
      // Route each file to the collection matching its type, so the OS indexes
      // it where apps look: a video (.mp4) into Movies/ (the Gallery's video
      // collection) and audio (.m4a) into Music/ (music apps' audio collection).
      // Dumping everything in Download/ registers them but leaves both invisible
      // to Gallery and music apps.
      final isVideo = p.toLowerCase().endsWith('.mp4');
      final info = await store.saveFile(
        tempFilePath: p,
        dirType: isVideo ? DirType.video : DirType.audio,
        dirName: isVideo ? DirName.movies : DirName.music,
      );
      if (info != null) {
        saved++;
        // A notification per saved file — tapping it opens the song in the music
        // player / the video in the Gallery. Open the MediaStore entry (its
        // content:// URI), NOT the staged temp file: saveFile deletes that temp
        // source, so it would no longer exist by the time the notification is tapped.
        await reminderService.notifyDownloadSaved(
            uri: info.uri.toString(), video: isVideo, title: _titleFromPath(p), index: i);
      }
    } catch (_) {/* one file failed to save — keep going */}
  }
  if (saved == 0) return 'Could not save to your device.';
  return saved == 1 ? 'Saved to your device.' : '$saved files saved to your device.';
}

/// Phone or drive? Asked only when a drive is actually connected.
///
/// A dialog and not a silent default, because either answer is reasonable and
/// only the person holding the phone knows which they meant: the pendrive is
/// usually the whole reason it was plugged in, and the phone is what every
/// download before this one did.
Future<bool?> _askForDrive(String drive) async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppInk.c700,
      title: const Text('Where should these go?', style: TextStyle(color: Cream.c50)),
      content: Text(
        '$drive is connected. Songs can go straight onto it, or into this '
        "phone's own music and downloads as usual.",
        style: const TextStyle(color: Cream.c200, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('This phone', style: TextStyle(color: Cream.c400)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(
              backgroundColor: Gold.c400, foregroundColor: AppInk.c900),
          child: Text(drive),
        ),
      ],
    ),
  );
}

/// A readable title from a staged file path — its basename without the extension.
String _titleFromPath(String path) {
  final base = path.split('/').last;
  final dot = base.lastIndexOf('.');
  return dot > 0 ? base.substring(0, dot) : base;
}

String _resultMessage(DownloadManager mgr) {
  final done = mgr.doneCount;
  final failed = mgr.items.where((i) => i.status == DlStatus.failed).length;
  if (done == 0) {
    return mgr.cancelledAll ? 'Download cancelled.' : 'Could not download that. Try again.';
  }
  if (failed == 0) return done == 1 ? 'Saved.' : '$done songs saved.';
  return '$done saved, $failed could not be downloaded.';
}

/// Open the live per-song download list for an in-flight run — used by the
/// offline "Save offline" ring on a playlist card, which otherwise shows only
/// the overall progress. Same sheet the export flow opens.
Future<void> showDownloadsList(BuildContext context, DownloadManager mgr) =>
    _showList(context, mgr);

Future<void> _showList(BuildContext context, DownloadManager mgr) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _DownloadsSheet(mgr),
  );
}

/// The live list of songs being downloaded — each with its status, a per-song
/// cancel (when there is more than one), Cancel all, and Save when finished.
class _DownloadsSheet extends StatelessWidget {
  const _DownloadsSheet(this.mgr);
  final DownloadManager mgr;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.35,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scroll) => Container(
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: AnimatedBuilder(
            animation: mgr,
            builder: (context, _) {
              final many = mgr.items.length > 1;
              // Reflect the real state — a stuck "Downloading" with no Cancel-all
              // button (hidden once nothing is active) read as a frozen sheet.
              final title = mgr.active
                  ? 'Downloading'
                  : (mgr.cancelledAll ? 'Cancelled' : 'Downloaded');
              return Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  style: const TextStyle(
                                      color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                              Text('${mgr.doneCount} of ${mgr.items.length} done',
                                  style: const TextStyle(color: Cream.c400, fontSize: 12)),
                            ],
                          ),
                        ),
                        if (mgr.active)
                          TextButton(
                            onPressed: () =>
                                context.read<PlayerController>().cancelDownloads(mgr),
                            child: const Text('Cancel all',
                                style: TextStyle(color: Cream.c200)),
                          ),
                      ],
                    ),
                  ),
                  // One overall bar for the whole run — how much of the playlist
                  // is backed up so far — above the per-song list.
                  if (mgr.active)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: mgr.overallProgress,
                          minHeight: 6,
                          backgroundColor: AppInk.c600,
                          valueColor: const AlwaysStoppedAnimation(Gold.c400),
                        ),
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: mgr.items.length,
                      itemBuilder: (_, i) => _Row(mgr: mgr, item: mgr.items[i], showCancel: many),
                    ),
                  ),
                  // No "Save to Downloads" button: an export lands in Downloads
                  // on its own when it finishes, and an offline save is already
                  // kept in the app — the button did nothing either case needed.
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.mgr, required this.item, required this.showCancel});
  final DownloadManager mgr;
  final DlItem item;
  final bool showCancel;

  @override
  Widget build(BuildContext context) {
    final active = item.status == DlStatus.queued || item.status == DlStatus.downloading;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: _StatusIcon(item),
      title: Row(
        children: [
          Flexible(
            child: Text(item.track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c50, fontSize: 14)),
          ),
          const SizedBox(width: 8),
          // A small tag so it's clear which is being saved as video and which as
          // audio, now that both can share one list.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: Gold.c400.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(item.video ? Icons.videocam_rounded : Icons.music_note_rounded,
                    color: Gold.c400, size: 11),
                const SizedBox(width: 3),
                Text(
                    item.video
                        ? (item.quality == null ? 'Video' : 'Video · ${item.quality}')
                        : 'Audio',
                    style: TextStyle(color: Gold.c400, fontSize: 10)),
              ],
            ),
          ),
        ],
      ),
      subtitle: Text(_label(item),
          style: const TextStyle(color: Cream.c400, fontSize: 12)),
      // Cancel just this one — only while it can still be stopped, and only when
      // the run has more than one song (a single one uses Cancel all).
      trailing: (showCancel && active)
          ? IconButton(
              tooltip: 'Cancel this song',
              icon: const Icon(Icons.close_rounded, color: Cream.c400, size: 20),
              onPressed: () => mgr.cancelOne(item),
            )
          : null,
    );
  }

  static String _label(DlItem i) {
    switch (i.status) {
      case DlStatus.queued:
        return 'Waiting…';
      case DlStatus.downloading:
        return i.progress > 0 ? 'Downloading… ${(i.progress * 100).round()}%' : 'Downloading…';
      case DlStatus.done:
        return 'Ready';
      case DlStatus.failed:
        return 'Could not download';
      case DlStatus.cancelled:
        return 'Cancelled';
    }
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon(this.item);
  final DlItem item;

  @override
  Widget build(BuildContext context) {
    switch (item.status) {
      case DlStatus.downloading:
        return SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Gold.c400,
            value: item.progress > 0 ? item.progress : null,
          ),
        );
      case DlStatus.done:
        return const Icon(Icons.check_circle_rounded, color: Gold.c400, size: 22);
      case DlStatus.failed:
        return const Icon(Icons.error_outline_rounded, color: Cream.c600, size: 22);
      case DlStatus.cancelled:
        return const Icon(Icons.block_rounded, color: Cream.c600, size: 22);
      case DlStatus.queued:
        return const Icon(Icons.schedule_rounded, color: Cream.c600, size: 22);
    }
  }
}

/// The listener's pick: audio, or video at a quality (null = best available).
/// Null when the sheet was dismissed.
typedef FormatPick = ({bool video, String? quality});

/// Pick a format. For ONE song the sheet also says what each would weigh, and
/// Video opens into the qualities on offer, each with its size — so the choice
/// is made knowing the cost. For many songs sizes would mean one YouTube read
/// per song before anything starts, so the options stay as they are.
Future<FormatPick?> _pickFormat(BuildContext context, List<Track> tracks) {
  final sizes = tracks.length == 1
      ? context.read<PlayerController>().downloadSizes(tracks.single)
      : null;
  return showModalBottomSheet<FormatPick>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => _FormatPicker(count: tracks.length, sizes: sizes),
  );
}

/// "48.3 MB" / "950 KB" — what a download tile shows next to its format.
String formatBytes(int bytes) {
  if (bytes < 1000 * 1000) return '${(bytes / 1000).round()} KB';
  final mb = bytes / (1000 * 1000);
  if (mb < 1000) return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
  return '${(mb / 1000).toStringAsFixed(2)} GB';
}

class _FormatPicker extends StatefulWidget {
  const _FormatPicker({required this.count, required this.sizes});
  final int count;
  /// Sizes being looked up (one song only); null when not looked up at all.
  final Future<DownloadSizes?>? sizes;

  @override
  State<_FormatPicker> createState() => _FormatPickerState();
}

class _FormatPickerState extends State<_FormatPicker> {
  DownloadSizes? _sizes;
  bool _looking = false;
  bool _qualities = false; // Video tapped → its quality list is open

  @override
  void initState() {
    super.initState();
    final f = widget.sizes;
    if (f != null) {
      _looking = true;
      f.then((v) {
        if (!mounted) return;
        setState(() {
          _sizes = v;
          _looking = false;
        });
      });
    }
  }

  void _pick(bool video, [String? quality]) =>
      Navigator.of(context).pop((video: video, quality: quality));

  /// Video: open the quality list when there is one to choose from (or one is
  /// still being looked up); otherwise the best available, as for many songs.
  void _tapVideo() {
    if (widget.sizes == null || (!_looking && (_sizes?.video.isEmpty ?? true))) {
      return _pick(true);
    }
    setState(() => _qualities = true);
  }

  String _withSize(String base, int? bytes) {
    if (bytes != null) return '$base · ${formatBytes(bytes)}';
    if (_looking) return '$base · checking size…';
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.count == 1 ? 'this song' : '${widget.count} songs';
    final audioBytes = _sizes?.audio;
    final video = _sizes?.video ?? const <({String label, int bytes})>[];
    return SheetFrame(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Download $what',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(_qualities ? 'Pick a video quality.' : 'Saved to your device — pick a format.',
                style: TextStyle(color: Cream.c400, fontSize: 12.5)),
            const SizedBox(height: 16),
            if (!_qualities) ...[
              _FormatTile(
                icon: Icons.music_note_rounded,
                title: 'Audio (.m4a)',
                subtitle: _withSize('Just the song — smaller, plays everywhere', audioBytes),
                onTap: () => _pick(false),
              ),
              const SizedBox(height: 10),
              _FormatTile(
                icon: Icons.movie_rounded,
                title: 'Video (.mp4)',
                subtitle: _withSize(
                    'The full video with sound',
                    video.isEmpty ? null : video.first.bytes),
                trailing: widget.sizes == null ? null : Icons.chevron_right_rounded,
                onTap: _tapVideo,
              ),
            ] else if (_looking && video.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Center(
                    child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400))),
              )
            else
              for (var i = 0; i < video.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _FormatTile(
                  icon: Icons.hd_rounded,
                  title: video[i].label,
                  subtitle: i == 0
                      ? 'Best quality · ${formatBytes(video[i].bytes)}'
                      : formatBytes(video[i].bytes),
                  onTap: () => _pick(true, video[i].label),
                ),
              ],
          ],
        ),
    );
  }
}

class _FormatTile extends StatelessWidget {
  const _FormatTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.trailing});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  /// Right-hand icon; the download arrow by default.
  final IconData? trailing;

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
            Icon(trailing ?? Icons.download_rounded, color: Cream.c400, size: 20),
          ],
        ),
      ),
    );
  }
}
