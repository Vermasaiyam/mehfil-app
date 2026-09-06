import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../state/player_controller.dart';
import '../services/auth_service.dart';
import 'auth_sheet.dart';
import '../services/jam.dart';
import '../services/jam_service.dart';
import '../theme.dart';
import 'jam_scan_screen.dart';
import 'playlist_share_sheet.dart';

/// Starting a jam, or joining one.
///
/// A jam is a room every device plays from: the same song at the same second,
/// on as many phones as are in it. Mirrors the website's components/JamSheet.
///
/// What it is NOT is a search for devices nearby. Finding them would mean
/// Bluetooth and a permission prompt, and the website could not do it at all —
/// so the room has a short code, read out or sent. Devices in the same room is
/// what the feature is FOR; being in the same room is not how they find it.
///
/// The code alphabet has no I, O, 0, 1, 8 or B in it (see services/jam.dart).
/// This is the screen where that earns its keep, because the code gets read
/// aloud over music.
Future<void> showJamSheet(BuildContext context) {
  final jam = context.read<JamService>();
  final auth = context.read<AuthService>();
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: jam),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: const _JamSheet(),
    ),
  );
}

class _JamSheet extends StatefulWidget {
  const _JamSheet();

  @override
  State<_JamSheet> createState() => _JamSheetState();
}

class _JamSheetState extends State<_JamSheet> {
  final TextEditingController _code = TextEditingController();
  bool _busy = false;
  // Feedback shows INSIDE the sheet — a snackbar renders behind the still-open
  // sheet, so a "not a code" / "no such jam" error was never seen.
  String? _note;
  Timer? _noteTimer;

  @override
  void initState() {
    super.initState();
    // A code that arrived by link is filled in, so accepting it is one tap and
    // nobody retypes something they were sent.
    final invite = context.read<JamService>().invite;
    if (invite != null) _code.text = invite;
  }

  @override
  void dispose() {
    _code.dispose();
    _noteTimer?.cancel();
    super.dispose();
  }

  void _say(String message) {
    if (!mounted) return;
    setState(() => _note = message);
    _noteTimer?.cancel();
    _noteTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _note = null);
    });
  }

  Future<void> _start(JamService jam, {required bool open}) async {
    setState(() => _busy = true);
    final code = await jam.create(open: open);
    if (!mounted) return;
    setState(() => _busy = false);
    if (code == null) _say('Could not start a jam — check your connection.');
  }

  Future<void> _join(JamService jam) async {
    final wanted = readJamCode(_code.text);
    // Checked here rather than after a round trip: a mistyped code is the
    // common case, and "that is not a code" is a better answer than "no such
    // room" for something with an O in it.
    if (wanted == null) {
      _say('That is not a jam code — six letters and numbers.');
      return;
    }
    setState(() => _busy = true);
    final room = await jam.join(wanted);
    if (!mounted) return;
    setState(() => _busy = false);
    jam.invite = null;
    _say(room == null ? 'No jam with that code. It may have ended.' : "Joined ${room.hostName}'s jam.");
  }

  @override
  Widget build(BuildContext context) {
    final jam = context.watch<JamService>();
    final signedIn = context.watch<AuthService>().user != null;

    return SafeArea(
      // Lift the whole sheet above the on-screen keyboard so the join-code field
      // is never hidden behind it.
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Jam',
                style: TextStyle(color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            const Text('One song, every device, at the same moment',
                style: TextStyle(color: Cream.c600, fontSize: 12)),
            if (_note != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Gold.c400.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(_note!,
                    style: const TextStyle(color: Gold.c400, fontSize: 12.5)),
              ),
            ],
            const SizedBox(height: 16),
            if (!signedIn) ...[
              const Text(
                'A jam needs to know who is who — sign in to start or join one.',
                style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => showAuthSheet(context),
                  style: FilledButton.styleFrom(
                      backgroundColor: Gold.c400, foregroundColor: AppInk.c900),
                  child: const Text('Sign in'),
                ),
              ),
            ]
            else if (jam.room != null)
              _InRoom(jam: jam, say: _say)
            else
              ..._startOrJoin(jam),
          ],
        ),
        ),
      ),
    );
  }

  List<Widget> _startOrJoin(JamService jam) => [
        const Text(
          'Start a room and read out the code. Everyone who joins hears the same song, together.',
          style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: _busy ? null : () => _start(jam, open: true),
            icon: const Icon(Icons.groups_rounded, size: 17),
            label: const Text('Start — anyone can change it'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _start(jam, open: false),
            child: const Text('Start — only me'),
          ),
        ]),
        const SizedBox(height: 6),
        // Said here rather than in a tooltip, because it is the decision being
        // made and it can be changed afterwards.
        const Text('You can switch this later.',
            style: TextStyle(color: Cream.c600, fontSize: 11)),
        const Divider(height: 32, color: Colors.white12),
        const Text('Or join one', style: TextStyle(color: Cream.c400, fontSize: 12)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              maxLength: 9,
              style: const TextStyle(color: Cream.c50, fontSize: 14, letterSpacing: 4),
              decoration: const InputDecoration(
                counterText: '',
                // Only characters the alphabet actually has, so the hint is
                // never an example of a code that would be refused.
                hintText: 'KQ4M7X',
                hintStyle: TextStyle(color: Cream.c600, letterSpacing: 1),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: _busy ? null : () => _join(jam), child: const Text('Join')),
        ]),
        const SizedBox(height: 10),
        // Scan a friend's jam QR right here — no leaving the app for the camera.
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _scan(jam),
          icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
          label: const Text('Scan a QR'),
        ),
      ];

  Future<void> _scan(JamService jam) async {
    final raw = await JamScanScreen.open(context);
    if (raw == null || !mounted) return;
    // A QR holds the ?jam= link (or, if someone made one of the bare code, the
    // code itself) — accept either, the same as a pasted link or typed code.
    final code = jamFromUrl(raw) ?? readJamCode(raw);
    if (code == null) {
      _say('That QR is not a Mehfil jam code.');
      return;
    }
    _code.text = code;
    await _join(jam);
  }
}

class _InRoom extends StatelessWidget {
  const _InRoom({required this.jam, required this.say});

  final JamService jam;
  final void Function(String) say;

  @override
  Widget build(BuildContext context) {
    final room = jam.room!;
    // The host is the device that STARTED the room (not merely the account), so
    // a second device on the same account sees the guest UI, not host controls.
    final host = jam.isHost;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!jam.approved) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(
                width: 14, height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Waiting for ${room.hostName} to let you in. Nothing plays until they do.',
                style: const TextStyle(color: Cream.c200, fontSize: 12, height: 1.4),
              ),
            ),
          ]),
          const SizedBox(height: 16),
        ],
        const Text('Room code', style: TextStyle(color: Cream.c400, fontSize: 12)),
        const SizedBox(height: 4),
        SelectableText(
          room.code,
          style: const TextStyle(
              color: Gold.c400, fontSize: 28, letterSpacing: 8, fontFeatures: []),
        ),
        const SizedBox(height: 14),
        // A QR of the join link, so a friend just points a camera (or Google
        // Lens) at it — that opens the ?jam= link → the app, and joins them.
        // The same link the "Share" button sends. Centred, on white so it scans.
        Center(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: Colors.white, borderRadius: BorderRadius.circular(14)),
                child: QrImageView(
                  data: context.read<PlayerController>().linkForJam(room.code),
                  version: QrVersions.auto,
                  size: 168,
                  gapless: true,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              const Text('Point a camera here to join',
                  style: TextStyle(color: Cream.c400, fontSize: 11)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: () => showJamShareSheet(context, room.code),
            icon: const Icon(Icons.ios_share_rounded, size: 16),
            label: const Text('Share the code'),
          ),
          OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: room.code));
              say('Code copied');
            },
            child: const Text('Copy the code'),
          ),
          OutlinedButton(
            onPressed: () async {
              await jam.leave();
              say(host ? 'Jam ended.' : 'Left the jam.');
            },
            child: Text(host ? 'End the jam' : 'Leave'),
          ),
        ]),
        const SizedBox(height: 18),
        _Members(jam: jam, host: host),
        const SizedBox(height: 18),
        if (host)
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => jam.setOpen(!room.open),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(room.open ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    size: 20, color: Gold.c400),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Anyone can change the music',
                        style: TextStyle(color: Cream.c200, fontSize: 13)),
                    const SizedBox(height: 2),
                    Text(
                      room.open
                          ? 'Everyone in the room can skip, pause and pick songs.'
                          : 'Only you can. Everyone else listens along.',
                      style: const TextStyle(color: Cream.c600, fontSize: 11.5, height: 1.4),
                    ),
                  ]),
                ),
              ]),
            ),
          )
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.sync_alt_rounded, size: 16, color: Gold.c400),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                jam.canDrive
                    ? 'Everyone here can skip, pause and pick songs — including you.'
                    : 'Only ${room.hostName} can change the music. '
                        'Your own queue comes back when you leave.',
                style: const TextStyle(color: Cream.c400, fontSize: 11.5, height: 1.4),
              ),
            ),
          ]),
      ],
    );
  }
}

/// Who is in the room, and who is asking.
///
/// THE HOST DECIDES, and this is where — see [JamMember] for why a person and
/// not a distance. Mirrors the website's Members section.
class _Members extends StatelessWidget {
  const _Members({required this.jam, required this.host});

  final JamService jam;
  final bool host;

  @override
  Widget build(BuildContext context) {
    final waiting = jam.members.where((m) => !m.approved).toList();
    final inside = jam.members.where((m) => m.approved).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (host && waiting.isNotEmpty) ...[
          Text(waiting.length == 1 ? 'Someone wants in' : '${waiting.length} want in',
              style: const TextStyle(color: Cream.c400, fontSize: 12)),
          const SizedBox(height: 6),
          for (final m in waiting)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(
                  child: Text(m.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c50, fontSize: 13)),
                ),
                FilledButton(
                  onPressed: () => jam.decide(m.uid, true),
                  style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
                  child: const Text('Let in'),
                ),
                const SizedBox(width: 6),
                TextButton(onPressed: () => jam.decide(m.uid, false), child: const Text('No')),
              ]),
            ),
          const SizedBox(height: 10),
        ],
        const Text('In the room', style: TextStyle(color: Cream.c400, fontSize: 12)),
        const SizedBox(height: 4),
        Text(host ? 'You · started it' : 'The host · started it',
            style: const TextStyle(color: Cream.c200, fontSize: 13)),
        for (final m in inside)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(children: [
              Expanded(
                child: Text(m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Cream.c200, fontSize: 13)),
              ),
              if (host)
                TextButton(
                  onPressed: () => jam.decide(m.uid, false),
                  child: const Text('Remove', style: TextStyle(fontSize: 11.5)),
                ),
            ]),
          ),
        if (inside.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text('Nobody else yet — read the code out.',
                style: TextStyle(color: Cream.c600, fontSize: 12)),
          ),
      ],
    );
  }
}
