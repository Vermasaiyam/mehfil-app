import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../main.dart' show audioHandler;
import '../models/ad_config.dart';
import '../services/ads_service.dart';
import '../services/deep_link_service.dart' show openLink;
import '../theme.dart';

/// THE SPOTLIGHT FEED — the fourth tab, swiped like Instagram's reels.
///
/// Every other promo format in this app meets the listener somewhere they went
/// for something else, so all of them are small, muted and easy to ignore. This
/// one is the opposite: the listener came HERE, so a reel gets the whole screen
/// and may have sound — once they ask for it.
///
/// Three rules it is built around:
///  * **Only the reel on screen plays.** Everything else is paused, including
///    when the app goes to the background or the listener switches tab, so a
///    feed left open is never a video playing to nobody over the music.
///  * **Instagram's audio flow.** Opening this tab pauses the song; reels play
///    with their own sound, and the speaker button mutes the reels only. Leaving
///    the tab (or the app) gives the song back — but only if this screen is
///    what stopped it. A song the listener paused themselves stays paused.
///  * **Nothing here is hardcoded.** The reels, their words, their links and
///    even the tab's name come from `config/ads` (see [ReelsConfig]). With the
///    format off, or with nothing in it, the tab does not exist at all and the
///    app is exactly the three-tab app it was.
class ReelsTab extends StatefulWidget {
  const ReelsTab({super.key, required this.active});

  /// Whether this tab is the one on screen. The PageView keeps every tab
  /// alive, so a reel has to be told to stop rather than being disposed.
  final bool active;

  @override
  State<ReelsTab> createState() => _ReelsTabState();
}

class _ReelsTabState extends State<ReelsTab> with WidgetsBindingObserver {
  final _pages = PageController();
  int _index = 0;
  bool? _muted; // null until the config says what it should start as
  bool _resumed = true;
  int _lastSeen = -1;

  /// One impression per reel actually brought on screen: a swipe to it, or the
  /// tab being opened on it — not every rebuild, and not while it is hidden.
  void _impression(int n) {
    if (!widget.active || !_resumed || n == 0 || _lastSeen == _index) return;
    _lastSeen = _index;
    context.read<AdsService>().trackAd('promo_impression', 'reels', _index % n);
  }

  /// Whether THIS screen is what paused the music. Only then does it restart
  /// it: a listener who paused the song themselves before opening the feed
  /// would not thank us for starting it again.
  bool _pausedMusic = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    setState(() => _resumed = resumed);
    // Going to the background with the sound on is the one case where the
    // music should come straight back: the reel has stopped making any.
    if (!resumed) {
      _restoreMusic();
    } else if (widget.active) {
      _takeMusic(); // back in front on this tab: the feed owns the sound again
    }
  }

  @override
  void didUpdateWidget(covariant ReelsTab old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active) _restoreMusic();
    if (old.active && !widget.active) _lastSeen = -1; // seeing it again counts again
    if (!old.active && widget.active) _takeMusic();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restoreMusic();
    _pages.dispose();
    super.dispose();
  }

  /// Give the music back, if this screen is what took it.
  void _restoreMusic() {
    if (!_pausedMusic) return;
    _pausedMusic = false;
    audioHandler.play();
  }

  /// INSTAGRAM'S FLOW: being on this tab is what pauses the song, not the
  /// speaker button. Reels play with their own sound (or silently if muted),
  /// and the song stays out of the way until the listener leaves the tab.
  void _takeMusic() {
    if (!audioHandler.player.playing) return;
    _pausedMusic = true;
    audioHandler.pause();
  }

  /// Mute applies to the reels only — the song stays paused while we are here.
  void _toggleMute() => setState(() => _muted = !(_muted ?? false));

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final reels = ads.config.reels;
    final items = ads.config.creativesFor('reels');
    _muted ??= reels.startMuted;

    if (items.isEmpty) return const _NothingHere();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _impression(items.length);
    });

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pages,
            scrollDirection: Axis.vertical,
            // ENDLESS, like Instagram: past the last reel comes the first again.
            // No itemCount, and the page number wraps onto the list. One reel
            // has nothing to wrap to.
            itemCount: items.length > 1 ? null : 1,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) => _Reel(
              item: items[i % items.length],
              // Only the reel on screen, only while this tab is the one being
              // looked at, only while the app is in front.
              active: i == _index && widget.active && _resumed,
              muted: _muted ?? false,
              onToggleMute: _toggleMute,
              label: reels.label,
              onOpen: () {
                final link = ads.config.linkFor(items[i % items.length], 'reels');
                if (link.isEmpty) return;
                ads.trackAd('promo_click', 'reels', i % items.length);
                openLink(link);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One full-screen reel: a video or a picture, the words over it, the controls.
class _Reel extends StatefulWidget {
  const _Reel({
    required this.item,
    required this.active,
    required this.muted,
    required this.onToggleMute,
    required this.onOpen,
    required this.label,
  });

  final AdItem item;
  final bool active;
  final bool muted;
  final VoidCallback onToggleMute;
  final VoidCallback onOpen;
  final String label;

  @override
  State<_Reel> createState() => _ReelState();
}

class _ReelState extends State<_Reel> {
  VideoPlayerController? _video;

  /// Paused BY THE LISTENER, which is not the same as paused because the reel
  /// is off screen — tapping play on a reel you then swipe away from must not
  /// leave the next one paused.
  bool _heldPaused = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _Reel old) {
    super.didUpdateWidget(old);
    if (old.item.url != widget.item.url) {
      _video?.dispose();
      _video = null;
      _heldPaused = false;
      _failed = false;
      _load();
    }
    if (!old.active && widget.active) _heldPaused = false;
    _sync();
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  void _load() {
    if (!widget.item.isVideo || widget.item.url.isEmpty) return;
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.item.url));
    _video = c;
    c.initialize().then((_) {
      if (!mounted || _video != c) {
        c.dispose();
        return;
      }
      c.setLooping(true);
      _sync();
      setState(() {});
    }).catchError((_) {
      // A clip that will not load shows its words on a plain backdrop rather
      // than a black rectangle the listener cannot tell from a broken app.
      if (mounted && _video == c) setState(() => _failed = true);
    });
  }

  /// Make the controller agree with what the screen is doing.
  void _sync() {
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    c.setVolume(widget.muted ? 0 : 1);
    final shouldPlay = widget.active && !_heldPaused;
    if (shouldPlay && !c.value.isPlaying) {
      c.play();
    } else if (!shouldPlay && c.value.isPlaying) {
      c.pause();
      // Off screen means back to the start, so coming back to a reel plays it
      // from the beginning instead of resuming someone else's half-watch.
      if (!widget.active) c.seekTo(Duration.zero);
    }
  }

  void _tap() {
    if (_video == null) return;
    setState(() => _heldPaused = !_heldPaused);
    _sync();
  }

  /// Press and hold, as on Instagram: the video pauses and every word and
  /// button gets out of the way until the finger lifts.
  bool _holding = false;

  void _hold(bool on) {
    if (_video == null && !widget.item.isImage) return;
    setState(() => _holding = on);
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    if (on) {
      c.pause();
    } else if (!_heldPaused && widget.active) {
      c.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    _sync();
    final item = widget.item;
    final c = _video;
    final ready = c != null && c.value.isInitialized;

    return GestureDetector(
      onTap: _tap,
      onLongPressStart: (_) => _hold(true),
      onLongPressEnd: (_) => _hold(false),
      onLongPressCancel: () => _hold(false),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // ── the reel itself ────────────────────────────────────────────
          if (ready)
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: c.value.size.width,
                height: c.value.size.height,
                child: VideoPlayer(c),
              ),
            )
          else if (item.isImage)
            CachedNetworkImage(
              imageUrl: item.url,
              fit: BoxFit.cover,
              placeholder: (_, __) => const ColoredBox(color: Colors.black),
              errorWidget: (_, __, ___) => const _Backdrop(),
            )
          else if (_failed)
            const _Backdrop()
          else
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),

          // The words need a dark floor under them whatever the picture is.
          if (!_holding) const _Scrim(),

          // ── paused marker ──────────────────────────────────────────────
          if (ready && _heldPaused && !_holding)
            const Center(
              child: Icon(Icons.play_arrow_rounded,
                  size: 76, color: Colors.white70),
            ),

          if (!_holding)
          SafeArea(
            child: Stack(
              children: [
                // ── what this is ───────────────────────────────────────────
                Positioned(
                  top: 10,
                  left: 14,
                  right: 14,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Play's ads policy: an ad must be tellable from content.
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Sponsored',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // ── the controls ───────────────────────────────────────────
                Positioned(
                  right: 10,
                  bottom: 120,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Round(
                        icon: widget.muted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        tip: widget.muted ? 'Sound on' : 'Sound off',
                        onTap: widget.onToggleMute,
                      ),
                    ],
                  ),
                ),

                // ── the words ──────────────────────────────────────────────
                Positioned(
                  left: 16,
                  right: 72,
                  bottom: 18,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.title.isNotEmpty)
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                      if (item.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          item.subtitle,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.86),
                            fontSize: 13.5,
                            height: 1.35,
                          ),
                        ),
                      ],
                      if (!item.noLink && item.showCta) ...[
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: widget.onOpen,
                          style: FilledButton.styleFrom(
                            backgroundColor: Gold.c400,
                            foregroundColor: AppInk.c900,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 10),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999)),
                          ),
                          child: Text(
                            item.cta.isNotEmpty ? item.cta : 'Learn more',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── how far through ────────────────────────────────────────────
          if (ready && !_holding)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(
                c,
                allowScrubbing: true,
                padding: EdgeInsets.zero,
                colors: VideoProgressColors(
                  playedColor: Gold.c400,
                  bufferedColor: Colors.white24,
                  backgroundColor: Colors.white10,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A plain backdrop for a reel whose picture will not load — its words still
/// read, which is the whole point of the creative.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF241A12), Color(0xFF0C0907)],
          ),
        ),
      );
}

/// Dark at the top and the bottom so white text reads over any picture.
class _Scrim extends StatelessWidget {
  const _Scrim();

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.45),
                Colors.transparent,
                Colors.transparent,
                Colors.black.withValues(alpha: 0.72),
              ],
              stops: const [0, 0.22, 0.52, 1],
            ),
          ),
        ),
      );
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.tip, required this.onTap});

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tip,
        child: InkResponse(
          onTap: onTap,
          radius: 26,
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.42),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      );
}

/// The tab is only built when the feed has something in it, so this is the
/// one-frame case where the config changed under a listener standing here.
class _NothingHere extends StatelessWidget {
  const _NothingHere();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text('Nothing here yet.',
              style: TextStyle(color: Cream.c400, fontSize: 14)),
        ),
      );
}
