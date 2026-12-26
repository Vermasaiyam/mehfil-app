import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/track.dart';
import '../services/debug_log.dart';
import '../services/report_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/sheet_frame.dart';
import '../nav.dart';

/// The song NAME a report should carry — '' for a general (app-level) report
/// even when one is playing (naming it would send whoever reads this chasing
/// a song that has nothing to do with the fault), '' with nothing playing,
/// else title, artist and videoId. Pure: the one bit of `_send` worth a test
/// on its own, without a `BuildContext`/Firestore/`PackageInfo` in the way.
String reportSongName({required bool general, required Track? current}) {
  if (general || current == null) return '';
  final t = current;
  return '${t.title}'
      '${(t.artist?.isNotEmpty ?? false) ? ' — ${t.artist}' : ''}'
      '${t.videoId != null ? ' (${t.videoId})' : ''}';
}

/// "Something is wrong with this song" in one tap.
///
/// WHY IT ASKS ONLY ONE QUESTION: a free-text box is answered by almost nobody,
/// and when it is answered it says "not working" — which is what we already
/// knew. Four buttons cost a tap, and everything that would actually explain
/// the fault is collected without asking: the song, what the player thought it
/// was doing, the connection, the device, the build, and the tail of the
/// playback log (resolve → url → setUrl → play), which for "it keeps stopping"
/// is usually the whole answer.
///
/// The listener is never shown any of it and never asked to describe it. The
/// one thing they know that we cannot is WHICH KIND of wrong it was.
/// [general] reports the APP rather than the song: the same one-question sheet
/// and the same evidence, with no song attached and the app-level choices. Not
/// everything that goes wrong is a song, and until this existed the only way to
/// report anything was to be playing something.
Future<void> showReportSheet(BuildContext context, PlayerController c,
        {bool general = false}) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) =>
          SafeArea(top: false, child: _ReportSheet(controller: c, general: general)),
    );

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.controller, this.general = false});
  final PlayerController controller;
  final bool general;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  IssueKind? _busy;

  Future<void> _send(IssueKind issue) async {
    if (_busy != null) return;
    setState(() => _busy = issue);
    final c = widget.controller;
    final nav = Navigator.of(context);
    // Read from the context BEFORE any await — after one it may be gone.
    final media = MediaQuery.maybeOf(context);
    // The technical flags below (missing/audioUnplayable/…) don't identify a
    // song, so they stay real even on a general report — zeroing them too (by
    // reading `current` as null) only threw away evidence a general report
    // needed just as much as a song report does. Only the song's NAME
    // (reportSongName) is blanked for a general one.
    final t = c.current;
    final song = reportSongName(general: widget.general, current: t);

    var version = '';
    try {
      final pkg = await PackageInfo.fromPlatform();
      version = '${pkg.version}+${pkg.buildNumber}';
    } catch (_) {/* a build without package info still reports */}

    final ok = await ReportService.send(
      issue: issue,
      song: song,
      trace: recentLog(),
      appVersion: version,
      device: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      screen: media == null
          ? ''
          : '${media.size.width.round()}x${media.size.height.round()}'
              '@${media.devicePixelRatio}',
      detail: {
        // What was playing, and what the player believed about it
        'at': c.handler.player.position.inSeconds,
        'duration': c.handler.player.duration?.inSeconds ?? 0,
        'playing': c.playing,
        'videoMode': c.handler.videoMode,
        'speed': c.speed,
        'index': c.currentIndex,
        'queue': c.tracks.length,
        'list': c.listTitle,
        'missing': t?.missing ?? false,
        'audioUnplayable': t?.audioUnplayable ?? false,
        'seconds': t?.seconds ?? 0,
        'hasVideoId': t?.videoId != null,
        // The connection, which is the usual answer for "it keeps stopping"
        'online': c.online,
        'restrictedToOffline': c.offlineRestricted,
      },
    );

    if (!mounted) return;
    nav.pop();
    rootMessenger.showSnackBar(SnackBar(
      content: Text(ok
          ? 'Thank you — that is on its way with everything we need.'
          : 'That could not be sent. Please try again in a moment.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return SheetFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(widget.general ? 'Report a problem' : 'What went wrong?',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              widget.general
                  ? 'One tap is all we need — the build, the device and what the '
                      'app was doing go with it.'
                  : 'One tap is all we need — the song and everything the player '
                      'was doing go with it.',
              style: const TextStyle(color: Cream.c400, fontSize: 13, height: 1.4),
            ),
          ),
          for (final i in (widget.general ? appIssues : songIssues))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                onPressed: _busy != null ? null : () => _send(i),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(
                  _busy == i ? 'Sending…' : i.label,
                  style: const TextStyle(color: Cream.c200, fontSize: 13.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
