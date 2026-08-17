import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/security_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/artwork.dart';
import '../widgets/glass.dart';
import 'account_sheet.dart';
import 'home_intro.dart';
import 'library_sheet.dart';
import 'player_screen.dart';
import 'queue_sheet.dart';
import 'settings_sheet.dart';
import 'tour.dart';

/// The home surface: the wordmark, the one paste box, and a greeting-lit space
/// below. Whatever is playing sits in a glass bar at the bottom that opens the
/// full player. Browsing and playing are separate rooms, the way an app feels.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _input = TextEditingController();
  final _pasteKey = GlobalKey();
  final _queueKey = GlobalKey();
  final _libraryKey = GlobalKey();
  final _accountKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    replayTour = _startTour; // let the account sheet re-run it
    // First launch: run the tour once, after the first frame so the targets
    // have laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!settings.tourSeen && mounted) {
        settings.markTourSeen();
        _startTour();
      }
    });
  }

  void _startTour() {
    showTour(context, [
      const TourStep(
        title: 'Welcome to Mehfil',
        body:
            'A quiet place to play the playlists you already have — and, unlike a website, it keeps playing with your screen off. This quick tour points everything out. Leave any time.',
      ),
      TourStep(
        target: _pasteKey,
        title: 'Start with a link',
        body:
            'Paste a playlist or song link — YouTube, Spotify, Apple Music, JioSaavn, Gaana or Deezer — or just search. Then press Play, and it runs start to finish.',
      ),
      TourStep(
        target: _queueKey,
        title: 'Everything coming up',
        body:
            'The whole queue, in order. Drag to reorder, tap to jump — and add a song or merge another playlist without stopping the music.',
      ),
      TourStep(
        target: _libraryKey,
        title: 'Keep the ones you like',
        body:
            'Save a playlist and it waits here. Search across every song you have played, too. Sign in and your library follows you to every device.',
      ),
      TourStep(
        target: _accountKey,
        title: 'You',
        body:
            'Sign in, see your listening, and send a word to us — all in here. Signing in is always optional; everything works without it.',
      ),
      const TourStep(
        title: 'The full player',
        body:
            'Whatever is playing sits in the bar at the bottom — tap it for the big player, with lyrics, playback speed, and Watch video. That is everything. Enjoy.',
      ),
    ]);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    final c = context.read<PlayerController>();
    FocusScope.of(context).unfocus();
    await c.open(_input.text);
    if (!mounted) return;
    if (c.tracks.isNotEmpty && c.error == null) {
      _input.clear();
      Navigator.of(context).push(PlayerScreen.route());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              controller: c,
              input: _input,
              onSubmit: _play,
              pasteKey: _pasteKey,
              queueKey: _queueKey,
              libraryKey: _libraryKey,
              accountKey: _accountKey,
            ),
            const Expanded(child: HomeIntro()),
            if (c.tracks.isNotEmpty) _MiniBar(controller: c),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.input,
    required this.onSubmit,
    required this.pasteKey,
    required this.queueKey,
    required this.libraryKey,
    required this.accountKey,
  });
  final PlayerController controller;
  final TextEditingController input;
  final VoidCallback onSubmit;
  final GlobalKey pasteKey;
  final GlobalKey queueKey;
  final GlobalKey libraryKey;
  final GlobalKey accountKey;

  void _sheet(BuildContext context, Widget child) => showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => child,
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('महफ़िल',
                  style: TextStyle(fontSize: 30, color: Cream.c50, height: 1)),
              const Spacer(),
              _HeaderIcon(
                iconKey: accountKey,
                icon: Icons.person_outline_rounded,
                tooltip: 'You',
                onTap: () => _sheet(context, const AccountSheet()),
              ),
              _HeaderIcon(
                icon: Icons.text_fields_rounded,
                tooltip: 'Text size',
                onTap: () => _sheet(context, const SettingsSheet()),
              ),
              _HeaderIcon(
                iconKey: queueKey,
                icon: Icons.queue_music_rounded,
                tooltip: 'Up next',
                onTap: () => _sheet(
                    context,
                    ChangeNotifierProvider.value(
                        value: controller, child: const QueueSheet())),
              ),
              _HeaderIcon(
                iconKey: libraryKey,
                icon: Icons.library_music_outlined,
                tooltip: 'Your library',
                onTap: () => _sheet(
                    context,
                    ChangeNotifierProvider.value(
                        value: controller, child: const LibrarySheet())),
              ),
            ],
          ),
          const _SecurityNotice(),
          const SizedBox(height: 12),
          GlassPanel(
            key: pasteKey,
            radius: 30,
            padding: const EdgeInsets.fromLTRB(18, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    style: const TextStyle(color: Cream.c50),
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => onSubmit(),
                    decoration: const InputDecoration(
                      hintText: 'Paste a link, or search',
                      hintStyle: TextStyle(color: Cream.c600),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    onPressed: controller.loading ? null : onSubmit,
                    style: FilledButton.styleFrom(
                      backgroundColor: Cream.c50,
                      foregroundColor: AppInk.c900,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                    ),
                    child: controller.loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppInk.c900))
                        : const Text('Play'),
                  ),
                ),
              ],
            ),
          ),
          if (controller.error != null) ...[
            const SizedBox(height: 10),
            Text(controller.error!,
                style: const TextStyle(color: Color(0xFFE58B8B), fontSize: 13)),
          ],
        ],
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconKey,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Key? iconKey;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: iconKey,
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, color: Gold.c400),
      visualDensity: VisualDensity.compact,
    );
  }
}

/// A one-time, dismissible heads-up when the device is rooted or has Developer
/// Options on. It never blocks anything — it just explains, once, why some ROMs
/// kill background audio on such a device.
class _SecurityNotice extends StatefulWidget {
  const _SecurityNotice();
  @override
  State<_SecurityNotice> createState() => _SecurityNoticeState();
}

class _SecurityNoticeState extends State<_SecurityNotice> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = SecurityService.last;
    if (_dismissed || !status.anyFlag) return const SizedBox.shrink();

    final what = status.rooted && status.developerMode
        ? 'Developer options and a rooted device'
        : status.rooted
            ? 'A rooted device'
            : 'Developer options';

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Gold.c400.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Gold.c400.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: Gold.c400, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$what detected. Music still plays — but such settings can make some phones stop background audio.',
              style: TextStyle(color: Cream.c200, fontSize: 11.5, height: 1.35),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _dismissed = true),
            child: Icon(Icons.close, color: Cream.c600, size: 16),
          ),
        ],
      ),
    );
  }
}

/// The glass bar pinned to the bottom while something is loaded — a thin gold
/// progress line, the current song, and play/pause. Tapping it opens the full
/// player; the whole bar is the handle.
class _MiniBar extends StatelessWidget {
  const _MiniBar({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(PlayerScreen.route()),
        child: GlassPanel(
          radius: 18,
          strong: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _MiniProgress(),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                child: Row(
                  children: [
                    Artwork(track: track, size: 44, radius: 10, shadow: false),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(track?.title ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c50, fontSize: 14)),
                          if (track?.artist != null)
                            Text(track!.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Cream.c400, fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: controller.prev,
                      icon: const Icon(Icons.skip_previous_rounded, color: Cream.c200),
                    ),
                    StreamBuilder<bool>(
                      stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
                      builder: (context, snap) {
                        final playing = snap.data ?? false;
                        return GestureDetector(
                          onTap: controller.toggle,
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: const BoxDecoration(
                                color: Cream.c50, shape: BoxShape.circle),
                            child: Icon(
                                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                color: AppInk.c900,
                                size: 24),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      onPressed: controller.next,
                      icon: const Icon(Icons.skip_next_rounded, color: Cream.c200),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniProgress extends StatelessWidget {
  const _MiniProgress();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: audioHandler.player.positionStream,
      builder: (context, snap) {
        final dur = audioHandler.player.duration ?? Duration.zero;
        final pos = snap.data ?? Duration.zero;
        final frac = dur.inMilliseconds <= 0
            ? 0.0
            : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          child: LinearProgressIndicator(
            value: frac,
            minHeight: 2.5,
            backgroundColor: Colors.white.withValues(alpha: 0.10),
            valueColor: const AlwaysStoppedAnimation(Gold.c400),
          ),
        );
      },
    );
  }
}
