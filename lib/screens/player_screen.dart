import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:provider/provider.dart';

import '../main.dart';
import '../models/track.dart';
import '../nav.dart';
import '../services/audio_handler.dart';
import '../services/blocklist_service.dart';
import '../widgets/blocked_block.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../services/perf.dart';
import '../theme.dart';
import '../widgets/artists_sheet.dart';
import '../widgets/ads.dart';
import '../widgets/artwork.dart';
import '../widgets/glass.dart';
import '../widgets/shimmer.dart';
import '../widgets/seek_overlay.dart';
import 'add_to_playlist_sheet.dart';
import 'download_sheet.dart';
import 'library_sheet.dart';
import 'lyrics_screen.dart';
import 'playlist_share_sheet.dart';
import 'queue_sheet.dart';
import 'report_sheet.dart';
import 'theater_screen.dart';

/// The full-screen "now playing" — big artwork over a blurred wash of that same
/// artwork, glass controls, everything one swipe from the queue and the lyrics.
/// This is the room lit up; the website never had a screen this focused.
class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key});

  /// Seek by a signed [delta] from the current position, clamped to the track.
  static void _seekBy(PlayerController c, Duration delta) {
    final dur = audioHandler.player.duration;
    var target = audioHandler.player.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (dur != null && target > dur) target = dur;
    c.seek(target);
  }

  static Route<void> route() => PageRouteBuilder(
        settings: const RouteSettings(name: 'player'),
        opaque: false,
        transitionDuration: const Duration(milliseconds: 360),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, __, ___) => const PlayerScreen(),
        transitionsBuilder: (_, anim, __, child) {
          final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
          return SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
            child: child,
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final track = c.current;

    // Safety net: a video-only song must always present as VIDEO. Every open
    // path already routes it to Theater (see pushNowPlaying), but if the audio
    // screen is reached any other way — the song became video-only while this
    // was open — switch straight over instead of showing a player that can't
    // play. Guarded by isCurrent so the one-frame redirect fires just once.
    if (track != null && track.audioUnplayable && track.videoId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ModalRoute.of(context)?.isCurrent ?? false) {
          Navigator.of(context).pushReplacement(TheaterScreen.route());
        }
      });
      return const SizedBox.shrink();
    }

    return Scaffold(
      body: ArtworkBackdrop(
        imageUrl: track?.thumbnail,
        child: SafeArea(
          child: _SwipeToChange(
            // The WHOLE screen changes songs on a horizontal swipe (right→left
            // next, left→right previous). The Slider keeps its own horizontal
            // drag (it wins in its own strip), and the artwork's double-tap-seek
            // is taps, so neither is disturbed.
            onNext: c.next,
            onPrev: c.prev,
            // The first screenful is the player exactly as it was; scrolling on
            // reveals the lyrics card beneath (Spotify's layout). Closing is
            // _DismissOnPullDown's: a pull that begins at the top and goes past
            // it — never a drag that merely ends up there.
            child: LayoutBuilder(
              builder: (context, box) => _DismissOnPullDown(
                onDismiss: () => Navigator.of(context).pop(),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    children: [
                      SizedBox(
                        // A SLIVER OF THE LYRICS SHOWS. The player used to fill
                        // the screen exactly, so the lyrics beneath it were
                        // invisible until somebody happened to scroll — and
                        // nothing said they were there. Leaving the top of the
                        // card in view is the whole hint: words on the artwork's
                        // colour, asking to be pulled up.
                        height: (box.maxHeight - 58).clamp(320.0, box.maxHeight),
                        child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                children: [
                  _TopRow(controller: c),
                  // While an audio spot is sounding it IS what is playing, so
                  // the whole middle of the player becomes the spot: creative
                  // where the artwork goes, its words where the title goes,
                  // its own progress bar, one play/pause, no next or previous.
                  // The song's half is built once and kept, so coming back
                  // from a spot is not a rebuild of the artwork.
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: audioHandler.adPlaying,
                      builder: (context, onAir, child) => onAir
                          ? AdPlayerTakeover(handler: audioHandler)
                          : child!,
                      child: Column(children: [
                  Expanded(
                    child: Center(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final side = box.maxWidth.clamp(0, 360).toDouble();
                          // Double-tap the artwork to seek, YouTube-style: left
                          // rewinds, right fast-forwards (10s), clamped to the
                          // track. A single tap does nothing here.
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: DoubleTapSeek(
                              onSeek: (delta) => _seekBy(c, delta),
                              // A sweep across the cover rather than a
                              // spinner over it: the picture is still the
                              // right one, and hiding it to say "loading"
                              // loses more than it explains.
                              child: ValueListenableBuilder<int>(
                                // A SNACKBAR IS NOT AN ANSWER HERE. Landing on
                                // the player with a blocked song showed the
                                // cover, the title and a play button that
                                // refused, with one line of toast that was
                                // gone three seconds later — so the screen
                                // read as broken rather than as blocked.
                                valueListenable:
                                    BlocklistService.instance.revision,
                                builder: (context, _, cover) {
                                  if (track == null ||
                                      !BlocklistService.instance
                                          .isBlocked(track)) {
                                    return cover!;
                                  }
                                  return Stack(
                                    fit: StackFit.passthrough,
                                    children: [
                                      Opacity(opacity: 0.3, child: cover),
                                      Positioned.fill(
                                        child: Center(
                                          child: Icon(Icons.block_rounded,
                                              size: (side * 0.28).clamp(40, 96),
                                              color: Cream.c200
                                                  .withValues(alpha: 0.92)),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                                child: _LivingCover(
                                  enabled: context.select<SettingsService, bool>(
                                      (s) => s.canvasEnabled),
                                  animate: c.playing,
                                  child: c.buffering
                                      ? Shimmer.over(child: Artwork(track: track, size: side))
                                      : Artwork(track: track, size: side),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // Admin-configurable promo strip. Draws nothing at all
                  // unless an admin turned it on, so the player is unchanged.
                  const AdPlayerStrip(),
                  _BlockedNotice(controller: c),
                  _TitleBlock(controller: c),
                  const SizedBox(height: 18),
                  const PlayerSeekBar(),
                  const SizedBox(height: 8),
                  _Transport(controller: c),
                  const SizedBox(height: 10),
                  // No in-app volume slider — the phone's own volume buttons do
                  // that, and Spotify's phone player leaves it off too.
                  _BottomBar(controller: c),
                  const SizedBox(height: 8),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
                      ),
                      // The song's lyrics belong to the song. While a spot is
                      // playing it is the spot that is playing, so they go.
                      if (track != null)
                        ValueListenableBuilder<bool>(
                          valueListenable: audioHandler.adPlaying,
                          builder: (context, onAir, child) =>
                              onAir ? const SizedBox.shrink() : child!,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(22, 2, 22, 8),
                            child: LyricsCard(track: track),
                          ),
                        ),
                      // THE SECOND WAY IN, AND THE ONE PEOPLE WILL FIND.
                      // Reporting a broken song also lives in the More menu,
                      // but a listener whose song has no sound is not going to
                      // go hunting through a menu — they are looking straight
                      // at the player. So it sits at the foot of the screen,
                      // under the lyrics: quiet enough to ignore, present
                      // enough to notice. Same sheet either way.
                      if (track != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
                          child: Center(
                            // The SAME outlined pill as "Share Mehfil" on the
                            // home feed. It was faint underlined text, which on
                            // artwork this dark read as a caption nobody could
                            // see — and a report nobody can find reports
                            // nothing. A bordered, full-brightness button is
                            // the shape this app already uses for "here is
                            // something you can do".
                            child: OutlinedButton.icon(
                              onPressed: () => openOnce(
                                  'report', () => showReportSheet(context, c)),
                              icon: const Icon(Icons.flag_outlined, size: 18),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Cream.c50,
                                side: BorderSide(
                                    color: Cream.c400.withValues(alpha: 0.35)),
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 22, vertical: 11),
                              ),
                              label: const Text('Report a problem'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Swipe down to close, on a screen that scrolls. The only way out by gesture:
/// a pull PAST the top, begun there, which is where Spotify closes its player
/// too — and which cannot fire on the way back up out of the lyrics. See
/// [PullToClose] for what that rule had to learn.
class _DismissOnPullDown extends StatefulWidget {
  const _DismissOnPullDown({required this.child, required this.onDismiss});
  final Widget child;
  final VoidCallback onDismiss;
  @override
  State<_DismissOnPullDown> createState() => _DismissOnPullDownState();
}

class _DismissOnPullDownState extends State<_DismissOnPullDown> {
  final _pull = PullToClose();

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // THIS scroll view only. The lyrics list inside the card sends its own
        // notifications up through here, so pulling the lyrics down used to
        // close the player underneath them. `depth` counts the scrollables a
        // notification has bubbled through: the page's own are 0.
        if (n.depth != 0) return false;
        final fired = switch (n) {
          ScrollStartNotification() => _pull.accept(PullEvent.start,
              dragging: n.dragDetails != null, pixels: n.metrics.pixels),
          OverscrollNotification() => _pull.accept(PullEvent.overscroll,
              dragging: n.dragDetails != null,
              pixels: n.metrics.pixels,
              overscroll: n.overscroll),
          ScrollEndNotification() => _pull.accept(PullEvent.end),
          _ => false,
        };
        if (fired) widget.onDismiss();
        return false;
      },
      child: widget.child,
    );
  }
}

/// What a scroll can tell [PullToClose] about.
enum PullEvent { start, overscroll, end }

/// WHEN A PULL PAST THE TOP MEANS "CLOSE", AND WHEN IT MEANS NOTHING.
///
/// Two ways this got it wrong, both the same mistake — taking any overscroll at
/// the top as a request to leave:
///
///  * READING THE LYRICS AND COMING BACK. Scroll down to the words, then drag
///    back up: the drag runs out of page, spills past the top, and the player
///    shut itself. Returning to the top of a screen is the opposite of asking
///    to leave it. A pull now only counts when the FINGER WENT DOWN while
///    already at the top — one gesture, begun there, deliberately.
///  * A FLICK THAT LANDS ON THE TOP. The momentum afterwards overscrolls too,
///    with nobody touching the screen. Only a real drag counts.
///
/// Pure, so the rule can be checked without a finger — see
/// test/pull_to_close_test.dart.
@visibleForTesting
class PullToClose {
  PullToClose({this.distance = 90});

  /// How far past the top the pull must go — far enough not to fire on a nudge.
  final double distance;

  double _pulled = 0;
  bool _fired = false;
  bool _fromTop = false;

  /// True exactly once per gesture, at the moment it becomes a close.
  bool accept(
    PullEvent kind, {
    bool dragging = false,
    double pixels = 0,
    double overscroll = 0,
  }) {
    switch (kind) {
      case PullEvent.start:
        _pulled = 0;
        _fired = false;
        _fromTop = dragging && pixels <= 0;
      case PullEvent.end:
        _pulled = 0;
        _fired = false;
        _fromTop = false;
      case PullEvent.overscroll:
        if (!_fromTop || _fired || !dragging) return false;
        if (overscroll >= 0 || pixels > 0) return false; // only past the TOP
        _pulled += -overscroll;
        if (_pulled > distance) {
          _fired = true;
          return true;
        }
    }
    return false;
  }
}

/// The whole-screen swipe on the player: right→left plays next, left→right
/// plays previous. Stateful (not a plain GestureDetector) so it can measure how
/// FAR you dragged — the screen rebuilds on every position tick, which would
/// reset a distance kept in the parent. A switch fires on a quick flick
/// (velocity) OR a decisive drag (distance), so it works whether you flick fast
/// or drag slowly. Closing the screen is NOT here: see PullToClose.
class _SwipeToChange extends StatefulWidget {
  const _SwipeToChange({
    required this.child,
    required this.onNext,
    required this.onPrev,
  });
  final Widget child;
  final VoidCallback onNext;
  final VoidCallback onPrev;

  @override
  State<_SwipeToChange> createState() => _SwipeToChangeState();
}

class _SwipeToChangeState extends State<_SwipeToChange> {
  double _dx = 0; // accumulated horizontal drag for this gesture

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // Opaque, not the default deferToChild: otherwise the swipe only lands
      // where a child actually paints, and the transparent margins around the
      // cover / the blank space below it swallow the gesture. Child controls
      // (the seek slider, the transport buttons) still win their own gestures
      // through the arena, so only the empty areas start counting as swipes.
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _dx = 0,
      onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (_dx < -60 || v < -300) {
          widget.onNext();
        } else if (_dx > 60 || v > 300) {
          widget.onPrev();
        }
        _dx = 0;
      },
      // NO VERTICAL DISMISS HERE. A quick downward drag used to close the
      // player wherever it happened — including the flick back up out of the
      // lyrics, which is a downward drag by the hand and a "take me back to the
      // player" by the listener. Closing now belongs entirely to PullToClose,
      // which can see where the page actually is: only a pull that BEGINS at
      // the top, and goes past it, means leave.
      child: widget.child,
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final total = controller.tracks.length;
    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Cream.c200, size: 30),
        ),
        Expanded(
          child: Column(
            children: [
              Text('PLAYING FROM',
                  style: TextStyle(
                      color: Gold.c400.withValues(alpha: 0.8),
                      fontSize: 10,
                      letterSpacing: 3,
                      fontFamily: 'Inter')),
              const SizedBox(height: 2),
              Text(
                total == 0
                    ? controller.listTitle
                    : '${controller.listTitle} · ${controller.currentIndex + 1}/$total',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c400, fontSize: 12),
              ),
            ],
          ),
        ),
        // One "⋯" overflow — everything that used to be a strip of seven icons,
        // where Spotify keeps it.
        _OverflowMenu(controller: controller),
      ],
    );
  }
}

/// The player's "⋯" menu — Change playlist, Add to a playlist, Lyrics, Playback
/// speed, Save, Share. Like (title row), queue and video (bottom bar) are the
/// one-tap things and live outside it, as on Spotify.
class _OverflowMenu extends StatelessWidget {
  const _OverflowMenu({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final hasTrack = c.current != null;
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert_rounded, color: Cream.c200),
      color: AppInk.c700,
      onSelected: (v) async {
        final messenger = ScaffoldMessenger.of(context);
        switch (v) {
          case 'playlist':
            showChangePlaylistSheet(context, c);
          case 'add':
            if (c.current != null) {
              openOnce('addToPlaylist',
                  () => showAddToPlaylist(context, c.current!));
            }
          case 'lyrics':
            openLyrics(context);
          case 'speed':
            openOnce('speed', () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => SafeArea(
                      top: false, child: SpeedSheet(controller: c)),
                ));
          case 'sleep':
            openOnce('sleep', () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => ChangeNotifierProvider.value(
                      value: c, child: SleepSheet(controller: c)),
                ));
          case 'save':
            if (c.current != null) downloadFlow(context, [c.current!]);
          case 'share':
            if (c.current != null) {
              showSongShareSheet(context, c.current!);
            } else {
              c.shareCurrent();
            }
          case 'report':
            openOnce('report', () => showReportSheet(context, c));
          // NEVER PLAY THIS AGAIN, from the screen the listener is actually
          // looking at when a song turns up they do not want. The handler
          // leaves the song itself — it does that for a block made anywhere.
          case 'block':
            final t = c.current;
            if (t != null) {
              await BlocklistService.instance.blockSong(t);
              messenger.showSnackBar(SnackBar(
                content: const Text('Blocked. It will not play again.'),
                action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () =>
                      BlocklistService.instance.unblockSongOf(t),
                ),
              ));
            }
          case final String a when a.startsWith('artist:'):
            final name = a.substring('artist:'.length);
            await BlocklistService.instance.blockArtist(name);
            messenger.showSnackBar(SnackBar(
              content: Text('$name will not play again.'),
              action: SnackBarAction(
                label: 'Undo',
                onPressed: () =>
                    BlocklistService.instance.unblockArtist(name),
              ),
            ));
        }
      },
      itemBuilder: (_) => [
        _item('playlist', Icons.swap_horiz_rounded, 'Change playlist'),
        if (hasTrack) _item('add', Icons.playlist_add_rounded, 'Add to a playlist'),
        _item('lyrics', Icons.article_outlined, 'Lyrics'),
        _item('speed', Icons.speed_rounded,
            c.speed == 1.0 ? 'Playback speed' : 'Speed · ${c.speed}×'),
        _item('sleep', Icons.bedtime_rounded, _sleepLabel(c)),
        if (hasTrack) _item('save', Icons.download_rounded, 'Save'),
        _item('share', Icons.ios_share_rounded, 'Share'),
        // Only with a song on screen: the report is ABOUT that song, and an
        // empty player has nothing to be wrong with.
        if (hasTrack)
          _item('report', Icons.error_outline_rounded, 'Report a problem'),
        // The same two blocks the list's "…" offers, because the player is
        // where a song you never want to hear again actually reaches you.
        if (hasTrack &&
            c.current!.title.trim().isNotEmpty &&
            !BlocklistService.instance.isBlockedSong(c.current!))
          _item('block', Icons.block_rounded, 'Never play this song'),
        if (hasTrack)
          for (final name in artistNames(c.current!.artist).take(2))
            if (!BlocklistService.instance.isArtistBlocked(name))
              _item('artist:$name', Icons.person_off_rounded,
                  'Never play $name'),
      ],
    );
  }

  String _sleepLabel(PlayerController c) {
    final left = c.sleepRemaining;
    if (left == null) return 'Sleep timer';
    final m = left.inMinutes;
    return m > 0 ? 'Sleep · ${m}m left' : 'Sleep · ${left.inSeconds}s left';
  }

  PopupMenuItem<String> _item(String value, IconData icon, String label) =>
      PopupMenuItem<String>(
        value: value,
        child: Row(
          children: [
            Icon(icon, color: Cream.c200, size: 19),
            const SizedBox(width: 12),
            Text(label, style: const TextStyle(color: Cream.c50, fontSize: 13.5)),
          ],
        ),
      );
}

/// "Canvas" — a slow living-cover animation on the now-playing artwork: a gentle
/// Ken Burns zoom + drift that loops while the song plays. Purely visual and
/// opt-in ([enabled]); when off it returns the artwork untouched. This is an
/// animated cover, not a per-song video (Mehfil has no canvas video source).
class _LivingCover extends StatefulWidget {
  const _LivingCover({required this.enabled, required this.animate, required this.child});
  final bool enabled;
  final bool animate; // pause the motion when playback is paused
  final Widget child;

  @override
  State<_LivingCover> createState() => _LivingCoverState();
}

class _LivingCoverState extends State<_LivingCover> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  );

  @override
  void initState() {
    super.initState();
    Perf.lite.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(_LivingCover old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// THE MOST EXPENSIVE THING ON THIS SCREEN, and it is decorative.
  ///
  /// A repeating transform on the full-size cover means the GPU composites a
  /// scaled image on every frame for the whole song — the screen never gets to
  /// idle, for the entire time someone is listening with the player open. It is
  /// already off when playback pauses and behind a setting (Canvas, on by
  /// default), and now also off in lite mode, which covers a phone that is
  /// missing frames, a system reduce-motion setting, and battery saver.
  void _sync() {
    if (widget.enabled && widget.animate && !Perf.lite.value) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    Perf.lite.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = Curves.easeInOut.transform(_c.value);
        final scale = 1.0 + 0.08 * t; // slow breathing zoom
        final dx = (t - 0.5) * 10; // gentle horizontal drift
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Transform.scale(scale: scale, child: child),
        );
      },
      child: widget.child,
    );
  }
}

/// Says, on the player, that this song is blocked — and offers the only thing
/// that changes it.
///
/// The engine already refuses to play a blocked song from every transport, so
/// without this the screen simply did nothing: cover, title, a play button
/// that would not start, and a snackbar that had already faded. Reported as
/// "when somehow song got clicked, the full screen should show it blocked
/// clearly, not via snackbar just".
///
/// Draws nothing at all when the song is not blocked, so the player is
/// unchanged for everybody else.
class _BlockedNotice extends StatelessWidget {
  const _BlockedNotice({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    if (track == null) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: BlocklistService.instance.revision,
      builder: (context, _, __) {
        final list = BlocklistService.instance;
        if (!list.isBlocked(track)) return const SizedBox.shrink();
        // Name what is actually in the way, the same way the unblock dialog
        // does: "this song is blocked" on a song held back by its artist is a
        // lie, and the fix for the two is not the same.
        final artists = list.blockedArtistsOf(track);
        final why = artists.isEmpty
            ? 'This song is blocked, so it never plays.'
            : list.isBlockedSong(track)
                ? 'This song is blocked, and so ${artists.length == 1 ? 'is' : 'are'} ${artists.join(' and ')}.'
                : 'Blocked because you blocked ${artists.join(' and ')}.';
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              color: AppInk.c700,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              children: [
                const Icon(Icons.block_rounded, size: 17, color: Cream.c200),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(why,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Cream.c200, fontSize: 12.5, height: 1.35)),
                ),
                TextButton(
                  onPressed: () => confirmUnblock(context, track,
                      // toggle(), not playAt: the engine refused to START this
                      // song, so it is paused on it — and play() consults the
                      // blocklist again, which now says yes.
                      onAllowed: controller.toggle),
                  child: const Text('Unblock'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final t = controller.current;
    // Tapping the title/artist opens the artists in this song — each one leads to
    // that artist's screen. Nothing to open when there's no artist credit.
    final names = artistNames(t?.artist);
    // Title/artist left, the heart on the right — Spotify's single most
    // recognizable row. The like used to be buried in the bottom strip.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: names.isEmpty ? null : () => openArtists(context, names),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t?.title ?? 'Nothing playing',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Cream.c50, fontSize: 24, height: 1.15, fontFamily: 'Montserrat', fontWeight: FontWeight.w700),
                ),
                if (t?.artist != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    t!.artist!.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Cream.c400, fontSize: 11.5, letterSpacing: 2),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        // Download, in the open — the same flow as the menu's Save, one tap
        // closer while the song is on this screen.
        if (t != null)
          IconButton(
            tooltip: 'Download',
            onPressed: () => downloadFlow(context, [t]),
            icon: const Icon(Icons.download_rounded, color: Cream.c200, size: 24),
          ),
        // Share, in the open beside Like — the thing people come to a song
        // screen to do, and it was three taps down the "⋯" menu.
        if (t != null)
          IconButton(
            tooltip: 'Share',
            onPressed: () => showSongShareSheet(context, t),
            icon: const Icon(Icons.ios_share_rounded, color: Cream.c200, size: 22),
          ),
        IconButton(
          tooltip: controller.isCurrentLiked ? 'Remove from liked' : 'Add to liked',
          // Always tappable: a track that plays without a videoId (a catalogue
          // song whose YouTube match never resolved) is liked under its NAME —
          // see songKey — so the like sticks either way.
          onPressed: controller.toggleLikeCurrent,
          icon: Icon(
            controller.isCurrentLiked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: controller.isCurrentLiked ? Gold.c400 : Cream.c200,
            size: 26,
          ),
        ),
      ],
    );
  }
}

/// The seek bar with its time labels. [tint] paints it for a coloured
/// background (the lyrics screen); untinted it takes the theme's gold.
class PlayerSeekBar extends StatefulWidget {
  const PlayerSeekBar({super.key, this.tint});
  final Color? tint;
  @override
  State<PlayerSeekBar> createState() => _SeekState();
}

class _SeekState extends State<PlayerSeekBar> {
  double? _scrub;
  Duration _pos = Duration.zero;
  Duration? _dur;
  String? _itemId;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<MediaItem?>? _itemSub;
  StreamSubscription<PlaybackState>? _stateSub;

  @override
  void initState() {
    super.initState();
    // A fresh player opened WHILE a track is switching (e.g. tapping a global
    // search result from home pushes this screen mid-load) must not seed the bar
    // from the raw player — it still reports the OUTGOING source's position, and
    // if the media item already flipped, the id-change listener below never sees
    // the change, so the old song's time and full progress bar would stick under
    // the new title. Mid-load, seed zero + the new track's known length instead.
    final loading = context.read<PlayerController>().buffering;
    _pos = (loading || audioHandler.engineIdle)
        ? Duration.zero
        : audioHandler.player.position;
    _dur = audioHandler.mediaItem.value?.duration ??
        (loading ? null : audioHandler.player.duration);
    _itemId = audioHandler.mediaItem.value?.id;
    // Reset the bar the INSTANT the track changes. The position/duration streams
    // below still report the previous source until the new one finishes loading
    // (a network resolve happens in between), so on their own the new title
    // would show the old song's elapsed time and progress — the "timing belongs
    // to the previous song" bug. The media item flips immediately, so key off it.
    _itemSub = audioHandler.mediaItem.listen((m) {
      if (!mounted) return;
      // Cleared (queue emptied): forget the old song so replaying the SAME song
      // still resets the bar instead of carrying its stale time over.
      if (m == null) {
        _itemId = null;
        setState(() {
          _pos = Duration.zero;
          _dur = null;
          _scrub = null;
        });
        return;
      }
      if (m.id != _itemId) {
        _itemId = m.id;
        setState(() {
          _pos = Duration.zero;
          _dur = m.duration; // the queue's known length, or null until it loads
          _scrub = null; // drop any half-finished scrub from the old song
        });
      } else if (m.duration != null && m.duration != _dur) {
        setState(() => _dur = m.duration); // real length arrived for this track
      }
    });
    // Listen to BOTH: position ticks while playing, duration changes the instant
    // a new song loads — so skipping a track resets the bar and the times.
    _posSub = audioHandler.player.positionStream.listen((p) {
      // In video mode (a video-only song, in Theater or minimized) the audio
      // engine is cued at 0 — the VIDEO carries the clock — so ignore the engine
      // here and take the position from the media state below, which the video
      // ticker keeps current. Without this the bar sat frozen at 0:00.
      // Idle = no source; stop() leaves the previous song's position on the
      // stream, which would overwrite the reset on a failed/rate-limited switch.
      if (mounted && !audioHandler.videoMode && !audioHandler.engineIdle) {
        setState(() => _pos = p);
      }
    });
    _durSub = audioHandler.player.durationStream.listen((d) {
      // The video's own length is pushed via the media item (below); don't let
      // the idle audio track's duration overwrite it in video mode.
      if (mounted && !audioHandler.videoMode) setState(() => _dur = d);
    });
    // Video mode: the media state's updatePosition IS the video's clock (pushed
    // by the Theater / mini-bar ticker), and its duration follows the song.
    _stateSub = audioHandler.playbackState.listen((s) {
      if (!mounted || !audioHandler.videoMode) return;
      setState(() {
        _pos = s.updatePosition;
        final d = audioHandler.mediaItem.value?.duration;
        if (d != null) _dur = d;
      });
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _itemSub?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    final dur = _dur ?? Duration.zero;
    final max = dur.inMilliseconds.toDouble();
    final pos = _scrub ??
        _pos.inMilliseconds.clamp(0, max <= 0 ? 0 : max.toInt()).toDouble();
    return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: widget.tint,
                thumbColor: widget.tint,
                inactiveTrackColor: widget.tint?.withValues(alpha: 0.3),
              ),
              child: Slider(
                value: max <= 0 ? 0 : pos.clamp(0, max),
                max: max <= 0 ? 1 : max,
                onChanged: max <= 0 ? null : (v) => setState(() => _scrub = v),
                onChangeEnd: max <= 0
                    ? null
                    : (v) {
                        c.seek(Duration(milliseconds: v.toInt()));
                        setState(() => _scrub = null);
                      },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_fmt(Duration(milliseconds: pos.toInt())),
                      style: TextStyle(color: widget.tint?.withValues(alpha: 0.7) ?? Cream.c600, fontSize: 11)),
                  Text(max <= 0 ? '--:--' : _fmt(dur),
                      style: TextStyle(color: widget.tint?.withValues(alpha: 0.7) ?? Cream.c600, fontSize: 11)),
                ],
              ),
            ),
          ],
        );
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    // Roll minutes into hours past an hour (h:mm:ss) — a long video showed
    // "305:48" instead of "5:05:48".
    if (h > 0) {
      final m = (d.inMinutes % 60).toString().padLeft(2, '0');
      return '$h:$m:$s';
    }
    return '${d.inMinutes}:$s';
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final repeatIcon =
        controller.repeat == RepeatMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          onPressed: controller.toggleShuffle,
          tooltip: controller.shuffle ? 'Shuffle on' : 'Shuffle off',
          icon: Icon(Icons.shuffle_rounded,
              color: controller.shuffle ? Gold.c400 : Cream.c400, size: 24),
        ),
        IconButton(
          onPressed: controller.prev,
          tooltip: 'Previous',
          icon: const Icon(Icons.skip_previous_rounded, color: Cream.c50, size: 34),
        ),
        StreamBuilder<bool>(
          stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
          builder: (context, snap) {
            final playing = snap.data ?? false;
            // Semantics: the play/pause is a bare GestureDetector, so a screen
            // reader announces nothing without an explicit button label.
            return Semantics(
              button: true,
              label: playing ? 'Pause' : 'Play',
              child: GestureDetector(
                onTap: controller.toggle,
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Cream.c50,
                    shape: BoxShape.circle,
                    boxShadow: kShadowLift,
                  ),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: AppInk.c900, size: 32),
                ),
              ),
            );
          },
        ),
        IconButton(
          onPressed: controller.next,
          tooltip: 'Next',
          icon: const Icon(Icons.skip_next_rounded, color: Cream.c50, size: 34),
        ),
        IconButton(
          onPressed: controller.cycleRepeat,
          tooltip: controller.repeat == RepeatMode.one
              ? 'Repeat one'
              : controller.repeat == RepeatMode.off
                  ? 'Repeat off'
                  : 'Repeat all',
          icon: Icon(repeatIcon,
              color: controller.repeat == RepeatMode.off ? Cream.c400 : Gold.c400, size: 24),
        ),
      ],
    );
  }
}

/// The slim row under the controls — the two one-tap things Spotify keeps down
/// here: watch the video, and open the queue. Everything else moved into the
/// "⋯" menu and the title-row heart.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _act(
          icon: Icons.smart_display_outlined,
          label: 'Video',
          // The video plays only from YouTube's stream — never from the cache —
          // so with no usable connection it's dead. Grey it out like the rest of
          // the offline UI, and explain on tap rather than opening a black screen.
          onTap: controller.current == null
              ? null
              : controller.offlineRestricted
                  ? () => rootMessenger.showSnackBar(const SnackBar(
                      content: Text('Video needs a connection — audio keeps playing offline.')))
                  : () => pushOnce(context, TheaterScreen.route()),
          dimmed: controller.offlineRestricted,
        ),
        _act(
          icon: Icons.speaker_group_outlined,
          label: 'Play on',
          onTap: () async {
            // The phone's own output picker: speaker, Bluetooth, wired.
            var ok = false;
            try {
              ok = await const MethodChannel('ai.mehfil/device').invokeMethod<bool>('outputSwitcher') ?? false;
            } catch (_) {}
            if (!ok) {
              rootMessenger.showSnackBar(const SnackBar(
                  content: Text('Use your phone’s volume or Bluetooth settings to pick a speaker.')));
            }
          },
        ),
        _act(
          icon: Icons.queue_music_rounded,
          label: 'Queue',
          onTap: () => openOnce('queue', () => showModalBottomSheet(
                context: context,
                backgroundColor: Colors.transparent,
                isScrollControlled: true,
                builder: (_) => ChangeNotifierProvider.value(
                    value: controller, child: const QueueSheet()),
              )),
        ),
      ],
    );
  }

  Widget _act({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool dimmed = false,
  }) {
    final off = onTap == null || dimmed;
    return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: off ? Cream.c600 : Cream.c200, size: 20),
              const SizedBox(width: 8),
              Text(label,
                  style: TextStyle(
                      color: off ? Cream.c600 : Cream.c400, fontSize: 12)),
            ],
          ),
        ),
      );
  }
}

/// The playback-speed picker. Public because the theater opens the same sheet —
/// speed is one setting, so it gets one control and one list of choices, not a
/// second copy that drifts.
/// Stop playback after a chosen time, or at the end of the current song.
/// Stateful only to tick a live countdown while a timer is armed.
class SleepSheet extends StatefulWidget {
  const SleepSheet({super.key, required this.controller});
  final PlayerController controller;

  @override
  State<SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends State<SleepSheet> {
  static const _mins = [5, 10, 15, 30, 45, 60];
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Repaint the countdown once a second while a timer is running.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return m > 0 ? '$m min' : '${s}s';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final left = c.sleepRemaining;
    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Sleep timer',
                    style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                const Spacer(),
                if (left != null)
                  Text('Pausing in ${_fmt(left)}',
                      style: const TextStyle(color: Gold.c400, fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in _mins)
                  _chip('$m min', selected: false, onTap: () {
                    c.setSleepTimer(Duration(minutes: m));
                    Navigator.of(context).pop();
                  }),
                _chip('End of track', selected: false, onTap: () {
                  c.setSleepAtEndOfTrack();
                  Navigator.of(context).pop();
                }),
                if (c.sleepActive)
                  _chip('Off', selected: true, onTap: () {
                    c.setSleepTimer(null);
                    Navigator.of(context).pop();
                  }),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, {required bool selected, required VoidCallback onTap}) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? Gold.c400 : AppInk.c700,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              style: TextStyle(
                  color: selected ? AppInk.c900 : Cream.c200,
                  fontWeight: FontWeight.w600)),
        ),
      );
}

class SpeedSheet extends StatelessWidget {
  const SpeedSheet({super.key, required this.controller});
  final PlayerController controller;

  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Playback speed',
                style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in speeds)
                  GestureDetector(
                    onTap: () {
                      controller.setSpeed(s);
                      Navigator.of(context).pop();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        // Same pill shape/colour as the Library filter chips, so
                        // every pill control in the app reads alike.
                        color: (controller.speed - s).abs() < 0.01 ? Gold.c400 : AppInk.c700,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(s == 1.0 ? '1×' : '$s×',
                          style: TextStyle(
                              color: (controller.speed - s).abs() < 0.01
                                  ? AppInk.c900
                                  : Cream.c200,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
