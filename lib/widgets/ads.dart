import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../main.dart' show audioHandler;
import '../models/ad_config.dart';
import '../services/audio_handler.dart';
import '../services/ads_service.dart';
import '../services/deep_link_service.dart' show openLink;
import '../theme.dart';
import 'foreground_ticker.dart';

/// The NirmaanAI promo surfaces.
///
/// Every widget here answers the same way when its format is off, its screen
/// is not ticked, or the config could not be read: `SizedBox.shrink()` — no
/// padding, no empty box, no layout change. That is the contract the whole
/// feature rests on, because the master switch ships OFF.
///
/// What is drawn is never hardcoded: the creatives, the links, the timings and
/// the placements all come from `config/ads` (see models/ad_config.dart). The
/// only built-in is the house card, which is what "default" means.

/// Flat indigo, the NirmaanAI house colour (matches the ecommerce app's card).
const Color _houseIndigo = Color(0xFF4F46E5);

/// Opens an ad's link, by the SAME rule as a notification's link ([openLink]):
/// somebody else's page goes to the browser, one of our own web-only pages is
/// named to a browser so our verified app-link handler cannot bounce it back,
/// and our three in-app pages stay inside. A promo that pointed at our own
/// /download used to relaunch the app instead of opening anything.
Future<void> _open(String link) async {
  if (link.isEmpty) return;
  await openLink(link); // never throws — a promo must not take the app down
}

/// One creative: the built-in card, a network image, or a muted looping video.
///
/// Video pauses whenever the widget is off the visible route (Flutter turns
/// `TickerMode` off for routes that are not on top) and whenever the app is
/// not resumed. A video scrolled out of view inside a list keeps playing
/// muted — acceptable for a ≤5 MB muted clip, and the alternative is a
/// visibility package this app does not carry.
class AdCreative extends StatefulWidget {
  const AdCreative({
    super.key,
    required this.item,
    required this.format,
    this.height,
    this.radius = 14,
    this.showSponsored = true,
    this.showCtaInside = true,
    this.compact = false,
    this.onTapOverride,
    this.withSound = false,
  });

  final AdItem item;

  /// Used for the UTM medium and the analytics event only.
  final String format;
  final double? height;
  final double radius;
  final bool showSponsored;

  /// Draw the creative's own button. Off where the frame around it already
  /// has one — the popup's full-width button — so there are not two.
  final bool showCtaInside;

  /// The 50-high banner slot: smaller type, no CTA pill.
  final bool compact;
  final VoidCallback? onTapOverride;

  /// A video plays WITH its sound (the enlarged corner reel), with a mute
  /// button on it. The song pauses meanwhile and comes back on close. Every
  /// other slot stays muted so an ad never interrupts the music.
  final bool withSound;

  @override
  State<AdCreative> createState() => _AdCreativeState();
}

class _AdCreativeState extends State<AdCreative> with WidgetsBindingObserver {
  VideoPlayerController? _video;
  bool _resumed = true;
  bool _muted = false;
  bool _slow = false; // the clip has not loaded in 10 s: show the card
  Timer? _slowTimer;
  bool _pausedMusic = false;

  /// The primary URL, then each fallback in order — one dead host falls
  /// through to the next rather than sitting on the house card.
  int _srcIdx = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadVideo();
  }

  @override
  void didUpdateWidget(covariant AdCreative old) {
    super.didUpdateWidget(old);
    if (old.item.url != widget.item.url || old.item.kind != widget.item.kind) {
      _disposeVideo();
      _srcIdx = 0;
      _loadVideo();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncVideo();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _slowTimer?.cancel();
    if (_pausedMusic && audioHandler.mediaItem.value != null) audioHandler.play();
    _disposeVideo();
    super.dispose();
  }

  void _loadVideo() {
    final candidates = widget.item.mediaCandidates;
    if (!widget.item.isVideo || _srcIdx >= candidates.length) return;
    // mixWithOthers: a muted ad must not take audio focus — play() on cover or
    // uncover (opening or closing the full player) paused the song.
    final c = VideoPlayerController.networkUrl(Uri.parse(candidates[_srcIdx]),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _video = c;
    _slow = false;
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 10), () {
      if (mounted && !(_video?.value.isInitialized ?? false)) setState(() => _slow = true);
    });
    c.initialize().then((_) {
      if (!mounted || _video != c) {
        c.dispose();
        return;
      }
      // Muted unless asked: an ad must never duck or interrupt the music.
      c
        ..setVolume(widget.withSound && !_muted ? 1 : 0)
        ..setLooping(true);
      if (widget.withSound && !_muted && audioHandler.player.playing) {
        _pausedMusic = true;
        audioHandler.pause();
      }
      _syncVideo();
      setState(() {});
    }).catchError((_) {
      if (!mounted || _video != c) return;
      if (_srcIdx + 1 < candidates.length) {
        // This host failed — try the next one before falling back to the card.
        setState(() => _srcIdx++);
        _loadVideo();
      } else {
        // Every candidate failed: the house card rather than a black box.
        setState(() => _video = null);
      }
    });
  }

  void _syncVideo() {
    final c = _video;
    if (c == null || !c.value.isInitialized) return;
    final visible = _resumed && TickerMode.of(context);
    visible ? c.play() : c.pause();
  }

  void _disposeVideo() {
    _video?.dispose();
    _video = null;
  }

  @override
  Widget build(BuildContext context) {
    _syncVideo();
    final ads = context.read<AdsService>();
    final link = ads.config.linkFor(widget.item, widget.format);
    final body = ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            _content(),
            if (widget.withSound && (_video?.value.isInitialized ?? false))
              Positioned(
                right: 8,
                bottom: 8,
                child: GestureDetector(
                  onTap: () {
                    setState(() => _muted = !_muted);
                    _video?.setVolume(_muted ? 0 : 1);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: const BoxDecoration(
                        color: Colors.black54, shape: BoxShape.circle),
                    child: Icon(
                        _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                        size: 20,
                        color: Colors.white),
                  ),
                ),
              ),
            if (widget.showSponsored)
              Positioned(
                // On a 50-high banner the card is one line of text starting at
                // the left edge, so a top-left badge lands on top of the title.
                // There is nothing on the right of it — put it there.
                top: widget.compact ? null : 6,
                bottom: widget.compact ? 4 : null,
                left: widget.compact ? null : 6,
                right: widget.compact ? 6 : null,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  // Play's ads policy: an ad must be tellable from content.
                  child: const Text(
                    'Sponsored',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (widget.onTapOverride == null && link.isEmpty) return body;
    return GestureDetector(
      onTap: () {
        ads.trackAd('promo_click', widget.format, 0);
        if (widget.onTapOverride != null) {
          widget.onTapOverride!();
        } else {
          _open(link);
        }
      },
      child: body,
    );
  }

  /// The picture or the card. An image or a video whose text fields are
  /// filled in gets those words drawn over it, under a scrim so they stay
  /// readable on any picture — so an admin can use their own artwork AND the
  /// wording, instead of choosing between them. Clearing the fields, or
  /// turning the overlay off, leaves the picture bare.
  Widget _content() {
    final item = widget.item;
    // A video that has not loaded — still fetching, or a clip that never
    // arrives on a slow or filtered network — used to leave a dead rectangle
    // sitting in the layout. Show the card instead: an ad that cannot load
    // should look like the default ad, never like a hole.
    final loaded = _video?.value.isInitialized ?? false;
    // Still fetching (and not yet slow): a plain dark frame with a spinner,
    // NOT the default card, which flashed for a few seconds before the video.
    if (item.isVideo && !loaded && _video != null && !_slow) {
      return Container(
        color: AppInk.c700,
        alignment: Alignment.center,
        child: const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54)),
      );
    }
    final waiting = item.isVideo && !loaded;
    if (item.isBuiltin || waiting) {
      return _HouseCard(
          item: item, compact: widget.compact, showCta: widget.showCtaInside);
    }
    final media = _media();
    if (!item.overlay || !item.hasWords) return media;
    return Stack(
      fit: StackFit.expand,
      children: [
        media,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.black.withValues(alpha: 0.72),
                Colors.black.withValues(alpha: 0.15),
              ],
            ),
          ),
        ),
        _HouseCard(
          item: item,
          compact: widget.compact,
          transparent: true,
          showCta: widget.showCtaInside,
        ),
      ],
    );
  }

  Widget _media() {
    final item = widget.item;
    if (item.isImage) {
      final candidates = item.mediaCandidates;
      if (_srcIdx >= candidates.length) {
        return _HouseCard(item: kHouseAds.first, compact: widget.compact);
      }
      return CachedNetworkImage(
        key: ValueKey(_srcIdx),
        imageUrl: candidates[_srcIdx],
        fit: BoxFit.cover,
        errorWidget: (_, __, ___) {
          // This host failed — try the next one before falling back to the card.
          if (_srcIdx + 1 < candidates.length) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _srcIdx++);
            });
            return Container(color: AppInk.c700);
          }
          return _HouseCard(item: kHouseAds.first, compact: widget.compact);
        },
        placeholder: (_, __) => Container(color: AppInk.c700),
      );
    }
    if (item.isVideo) {
      final c = _video;
      if (c != null && c.value.isInitialized) {
        return FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: c.value.size.width,
            height: c.value.size.height,
            child: VideoPlayer(c),
          ),
        );
      }
      return Container(color: AppInk.c700);
    }
    return _HouseCard(
        item: item, compact: widget.compact, showCta: widget.showCtaInside);
  }
}

/// The built-in NirmaanAI card — self-contained, so it needs no network and
/// renders identically on every device.
class _HouseCard extends StatelessWidget {
  const _HouseCard({
    required this.item,
    this.compact = false,
    this.transparent = false,
    this.showCta = true,
  });
  final AdItem item;
  final bool compact;

  /// The frame around this card may own the button instead — see
  /// AdCreative.showCtaInside.
  final bool showCta;

  /// Laid over an admin's own picture rather than standing on its own: no
  /// background of its own, no icon tile, and the text fields are shown
  /// exactly as typed (no house wording filling the gaps).
  final bool transparent;

  @override
  Widget build(BuildContext context) {
    final title = transparent
        ? item.title
        : (item.title.isEmpty ? kHouseAds.first.title : item.title);
    final subtitle = transparent
        ? item.subtitle
        : (item.subtitle.isEmpty ? kHouseAds.first.subtitle : item.subtitle);
    return Container(
      color: transparent ? null : _houseIndigo,
      padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 16, vertical: compact ? 6 : 10),
      // The corner reel is 96 wide and 170 tall. A row of icon + two lines of
      // text in there leaves room for "Wa…", so a narrow box stacks instead.
      child: LayoutBuilder(builder: (context, c) {
        // Stacked when the box is narrow (the 96-wide reel) and when it is
        // roughly square or taller (the player takeover, a popup picture):
        // a thin row of text floating in a big square reads as a mistake.
        // `maxHeight` is infinite where the card sizes itself (the popup),
        // and an infinite box is not a tall one — checking that first is what
        // keeps the popup a compact row.
        final tall = c.maxHeight.isFinite && c.maxHeight >= c.maxWidth * 0.9;
        final stacked = c.maxWidth < 140 || tall;
        // A 360-wide square (the player takeover) can carry real type; the
        // 96-wide reel cannot.
        final big = stacked && c.maxWidth >= 200;
        // A tall card (the search promo, the popup) has room for the whole
        // sentence; a 50-high banner strip does not.
        final roomy = c.maxHeight >= 70;
        final iconSide = big ? 64.0 : (compact && !stacked ? 30.0 : 40.0);
        final icon = transparent
            ? const SizedBox.shrink()
            : Container(
          height: iconSide,
          width: iconSide,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(compact && !stacked ? 8 : 12),
          ),
          child: Icon(Icons.bolt,
              color: Colors.white, size: big ? 34 : (compact && !stacked ? 18 : 22)),
        );
        final words = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: roomy || stacked ? 2 : 1,
              textAlign: stacked ? TextAlign.center : TextAlign.start,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: big ? 22 : (stacked ? 12 : (compact ? 13 : 14)),
                height: 1.2,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: roomy || stacked ? 2 : 1,
              textAlign: stacked ? TextAlign.center : TextAlign.start,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: big ? 14 : (stacked ? 10 : (compact ? 10.5 : 11.5)),
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        );
        final cta = Container(
          padding: EdgeInsets.symmetric(
              horizontal: big ? 18 : (stacked ? 8 : 10),
              vertical: big ? 10 : (stacked ? 4 : 6)),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            item.cta.isEmpty ? 'Get started' : item.cta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _houseIndigo,
              fontSize: big ? 13 : (stacked ? 9.5 : 11),
              fontWeight: FontWeight.w800,
            ),
          ),
        );

        if (stacked) {
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(height: 8),
              Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: words)),
              if (showCta && item.showCta) ...[
                const SizedBox(height: 8),
                cta,
              ],
            ],
          );
        }
        return Row(
          children: [
            icon,
            if (!transparent) SizedBox(width: compact ? 10 : 12),
            Expanded(
              child: Padding(
                // The "Sponsored" badge sits bottom-right on a short card, and
                // the words would otherwise run underneath it. Reserve its
                // width so the text truncates before it instead.
                padding: EdgeInsets.only(right: compact ? 62 : 0),
                child: words,
              ),
            ),
            if (showCta &&
                item.showCta &&
                !compact &&
                (!transparent || item.cta.isNotEmpty)) ...[
              const SizedBox(width: 8),
              cta,
            ],
          ],
        );
      }),
    );
  }
}

/// A rotating slot: the creatives of one format, one at a time.
class _AdRotator extends StatefulWidget {
  const _AdRotator({
    required this.items,
    required this.format,
    required this.height,
    this.radius = 14,
    this.compact = false,
  });

  final List<AdItem> items;
  final String format;
  final double height;
  final double radius;
  final bool compact;

  @override
  State<_AdRotator> createState() => _AdRotatorState();
}

class _AdRotatorState extends State<_AdRotator> {
  int _i = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _arm();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AdsService>().trackAd('promo_impression', widget.format, 0);
    });
  }

  @override
  void didUpdateWidget(covariant _AdRotator old) {
    super.didUpdateWidget(old);
    if (old.items.length != widget.items.length) {
      _i = 0;
      _arm();
    }
  }

  void _arm() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    final secs = context.read<AdsService>().config.banner.rotateSeconds;
    _timer = Timer.periodic(Duration(seconds: secs), (_) {
      if (!mounted) return;
      setState(() => _i = (_i + 1) % widget.items.length);
      context.read<AdsService>().trackAd('promo_impression', widget.format, _i);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final item = widget.items[_i % widget.items.length];
    return AdCreative(
      key: ValueKey('${widget.format}-$_i'),
      item: item,
      format: widget.format,
      height: widget.height,
      radius: widget.radius,
      compact: widget.compact,
    );
  }
}

/// The inline banner for one screen. Draws nothing unless the master switch
/// AND the banner are on AND the admin ticked this screen.
class AdBannerSlot extends StatelessWidget {
  const AdBannerSlot({super.key, required this.screen});

  /// home | search | library | playlist | account
  final String screen;

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final items = ads.config.creativesFor('banner');
    if (items.isEmpty || !screenTicked(ads.config.banner.screens, screen)) {
      return const SizedBox.shrink();
    }
    // 320×50 on a phone, 728×90 from a tablet width up — the two standard
    // slots, centred and never wider than the screen.
    final wide = MediaQuery.sizeOf(context).width >= 768;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 728 : 320),
          child: _AdRotator(
            items: items,
            format: 'banner',
            height: wide ? 90 : 50,
            radius: 8,
            compact: !wide,
          ),
        ),
      ),
    );
  }
}

/// Wraps a screen's content with its banner, above or below as configured.
/// With ads off this returns the child itself — the tree is unchanged, which
/// is what "byte-identical when off" means in practice.
class AdBannerWrap extends StatelessWidget {
  const AdBannerWrap({super.key, required this.screen, required this.child});
  final String screen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final on = ads.config.creativesFor('banner').isNotEmpty &&
        screenTicked(ads.config.banner.screens, screen);
    if (!on) return child;
    final banner = AdBannerSlot(screen: screen);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: ads.config.banner.position == 'top'
          ? [banner, Expanded(child: child)]
          : [Expanded(child: child), banner],
    );
  }
}

/// A sponsored row for a list: `AdListCard(screen: 'home', row: i)` draws the
/// card after every Nth row and nothing in between.
class AdListCard extends StatelessWidget {
  const AdListCard({super.key, required this.screen, required this.row});
  final String screen;
  final int row;

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final cfg = ads.config.listCard;
    final items = ads.config.creativesFor('listCard');
    if (items.isEmpty ||
        !screenTicked(cfg.screens, screen) ||
        cfg.everyRows <= 0 ||
        (row + 1) % cfg.everyRows != 0) {
      return const SizedBox.shrink();
    }
    final item = items[((row + 1) ~/ cfg.everyRows - 1) % items.length];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: AdCreative(item: item, format: 'list', height: 72, radius: 12),
    );
  }
}

/// The thin strip under the full player's artwork.
class AdPlayerStrip extends StatelessWidget {
  const AdPlayerStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final items = ads.config.creativesFor('playerStrip');
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      // Room on BOTH sides: with nothing underneath it the strip sat flush
      // against the song's title, and an ad touching the title reads as part
      // of the title.
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: _AdRotator(
        items: items,
        format: 'player',
        height: 44,
        radius: 10,
        compact: true,
      ),
    );
  }
}

/// The promo on the search screen's empty state.
class AdSearchEmpty extends StatelessWidget {
  const AdSearchEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final items = ads.config.creativesFor('searchEmpty');
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: _AdRotator(items: items, format: 'search', height: 84, radius: 14),
    );
  }
}

/// The floating corner reel: a small 9:16 card over the bottom corner.
///
/// It sits ABOVE the mini player and the tab bar by construction — the shell
/// passes [bottomInset] as the height of whatever is docked down there, so the
/// reel can never cover a transport control.
class AdCornerReel extends StatefulWidget {
  const AdCornerReel({super.key, required this.bottomInset});

  final double bottomInset;

  @override
  State<AdCornerReel> createState() => _AdCornerReelState();
}

class _AdCornerReelState extends State<AdCornerReel> {
  static const double _w = 96;
  static const double _h = 170;
  static const double _gap = 12;

  /// Where the listener dragged it to, as the card's top-left. Null until
  /// they move it, which is while the admin's corner still applies.
  ///
  /// A ValueNotifier rather than setState: a finger produces a pointer event
  /// every frame, and rebuilding the whole reel — the image or the video
  /// inside it — sixty times a second is what makes a drag stutter. Only the
  /// Positioned rebuilds; the card itself is passed through untouched.
  final ValueNotifier<Offset?> _at = ValueNotifier<Offset?>(null);

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  /// Everywhere the card is allowed to be: the screen, less the status bar at
  /// the top and whatever is docked at the bottom, less a gap all round. The
  /// card can be dragged anywhere in here and nowhere else, so it can never
  /// end up half off the screen or on top of the transport.
  Rect _allowed(BuildContext context) {
    final media = MediaQuery.of(context);
    final left = _gap + media.padding.left;
    final top = _gap + media.padding.top;
    final right = media.size.width - media.padding.right - _gap - _w;
    final bottom = media.size.height - widget.bottomInset - _gap - _h;
    return Rect.fromLTRB(left, top, right < left ? left : right,
        bottom < top ? top : bottom);
  }

  Offset _clamp(Offset o, Rect box) => Offset(
        o.dx.clamp(box.left, box.right),
        o.dy.clamp(box.top, box.bottom),
      );

  @override
  Widget build(BuildContext context) {
    final ads = context.watch<AdsService>();
    final items = ads.config.creativesFor('corner');
    if (items.isEmpty || ads.cornerClosedThisSession) {
      return const SizedBox.shrink();
    }
    final item = items.first;
    final box = _allowed(context);
    final start = ads.config.corner.side == 'left'
        ? Offset(box.left, box.bottom)
        : Offset(box.right, box.bottom);

    final card = Listener(
      // A Listener, not a GestureDetector: the feed scrolling underneath wins
      // a pan in the gesture arena after a few pixels, so a drag moved the
      // card an inch and then stopped. Raw pointer moves are never
      // arbitrated, and the creative's own tap still works because a tap that
      // moves is rejected by its recognizer anyway.
      onPointerMove: (e) =>
          _at.value = _clamp((_at.value ?? start) + e.delta, _allowed(context)),
      child: SizedBox(
        width: _w,
        height: _h,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: Colors.transparent,
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              child: AdCreative(
                item: item,
                format: 'corner',
                height: _h,
                radius: 12,
                compact: true,
                onTapOverride: () => _enlarge(context, item),
              ),
            ),
            Positioned(
              top: -10,
              right: -10,
              // 44x44 hit area, the platform minimum, even though the dot is
              // smaller — a close button people cannot hit is a dark pattern.
              child: SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  tooltip: 'Close',
                  onPressed: ads.closeCornerForSession,
                  icon: Container(
                    decoration: const BoxDecoration(
                      color: Colors.black87,
                      shape: BoxShape.circle,
                    ),
                    padding: const EdgeInsets.all(4),
                    child: const Icon(Icons.close,
                        size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return ValueListenableBuilder<Offset?>(
      valueListenable: _at,
      // Re-clamped on every build, not only on a drag: a rotation, or the
      // mini player appearing, changes the box underneath it, and a card
      // outside the box is the bug this prevents.
      builder: (context, at, child) {
        final p = _clamp(at ?? start, box);
        return Positioned(left: p.dx, top: p.dy, child: child!);
      },
      child: card,
    );
  }

  void _enlarge(BuildContext context, AdItem item) {
    final ads = context.read<AdsService>();
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => _AdModal(item: item, format: 'corner', ads: ads),
    );
  }
}

class _AdModal extends StatefulWidget {
  const _AdModal({
    required this.item,
    required this.format,
    required this.ads,
    this.closeAfterSeconds = 0,
  });

  final AdItem item;
  final String format;
  final AdsService ads;
  final int closeAfterSeconds;

  @override
  State<_AdModal> createState() => _AdModalState();
}

class _AdModalState extends State<_AdModal> {
  late bool _closable = widget.closeAfterSeconds <= 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.ads.trackAd('promo_impression', widget.format, 0);
    if (!_closable) {
      _timer = Timer(Duration(seconds: widget.closeAfterSeconds), () {
        if (mounted) setState(() => _closable = true);
      });
    }
    // Corner has its OWN sound and opens on top of pages that can already have
    // one playing without touching the song — Spotlight's reel. Deferred a
    // frame: showDialog mounts this while an ancestor (AdsService's own
    // provider) is still building, and notifyListeners during that build
    // throws ("setState() called during build").
    if (widget.format == 'corner') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.ads.backgroundVideoSuspended = true;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    // Same reason as initState's postFrameCallback: Navigator.pop tears this
    // down with the tree locked, and notifyListeners during that throws.
    if (widget.format == 'corner') {
      final ads = widget.ads;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ads.backgroundVideoSuspended = false;
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.ads.config.linkFor(widget.item, widget.format);
    final size = MediaQuery.sizeOf(context);
    final maxW = size.width < 420 ? size.width - 48 : 360.0;
    return Dialog(
      backgroundColor: AppInk.c800,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: size.height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                  child: AdCreative(
                    item: widget.item,
                    format: widget.format,
                    // A popup is a poster, so the creative gets a poster's
                    // shape: the 4:5 the admin screen asks for (1080x1350).
                    // The built-in card stacks and scales itself to fill it,
                    // and an admin's own picture covers it — both end up the
                    // same size instead of a strip and a rectangle.
                    height: (maxW * 1.25).clamp(200.0, size.height * 0.56),
                    radius: 0,
                    // The dialog's own full-width button is the call to
                    // action here; a pill inside the poster as well is the
                    // same offer twice.
                    showCtaInside: false,
                    withSound: widget.format == 'corner',
                  ),
                ),
                if (_closable)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: Container(
                          decoration: const BoxDecoration(
                            color: Colors.black87,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(6),
                          child: const Icon(Icons.close,
                              size: 18, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (link.isNotEmpty && widget.item.showCta)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _houseIndigo,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      widget.ads.trackAd('promo_click', widget.format, 0);
                      _open(link);
                    },
                    child: Text(widget.item.cta.isEmpty
                        ? 'Get started'
                        : widget.item.cta),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Show the launch popup if the config, the frequency cap and the moment all
/// allow it. [blocked] is the caller's veto — the first-run tour, onboarding,
/// a jam, anything that owns the screen already.
Future<void> maybeShowAdPopup(BuildContext context, {bool blocked = false}) async {
  final ads = context.read<AdsService>();
  if (blocked || !ads.popupAllowedNow()) return;
  final items = ads.config.creativesFor('popup');
  if (items.isEmpty) return;
  final cfg = ads.config.popup;
  if (cfg.delaySeconds > 0) {
    await Future<void>.delayed(Duration(seconds: cfg.delaySeconds));
  }
  if (!context.mounted) return;
  ads.markPopupShown();
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    // Android back closes it; so does the barrier. The ✕ is the obvious way.
    barrierDismissible: true,
    builder: (ctx) => _AdModal(
      item: items.first,
      format: 'popup',
      ads: ads,
      closeAfterSeconds: cfg.closeAfterSeconds,
    ),
  );
}

/// What the player shows WHILE an audio spot plays: "Ad · 0:12", the promo's
/// own words, a Skip once it is allowed, and a tap that opens the link.
///
/// Renders nothing at any other time, so the player is untouched unless a spot
/// is actually running.
/// THE SPOT BECOMES THE TRACK.
///
/// While an audio ad is sounding it is the thing playing, so the player screen
/// shows it the way it shows a song: the creative where the artwork goes, the
/// ad's words where the title goes, a progress bar that runs the ad's own
/// length, and one play/pause. There is no next and no previous, because there
/// is nothing on either side of it — the same shape every music app uses for
/// this, so nobody has to learn it.
class AdPlayerTakeover extends StatefulWidget {
  const AdPlayerTakeover({super.key, required this.handler});

  final MehfilAudioHandler handler;

  @override
  State<AdPlayerTakeover> createState() => _AdPlayerTakeoverState();
}

class _AdPlayerTakeoverState extends State<AdPlayerTakeover>
    with WidgetsBindingObserver, ForegroundTicker {
  // A spot is seconds long, so the bar has to move more than once a second to
  // look like the one it replaces.
  @override
  Duration get tickEvery => const Duration(milliseconds: 250);

  @override
  void onForegroundTick() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    startTicker();
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final h = widget.handler;
    final item = h.adItem ?? kHouseAds.first;
    final ads = context.read<AdsService>();
    final link = ads.config.linkFor(item, 'audio');
    final total = h.adDuration.inMilliseconds.toDouble();
    final pos = h.adPosition.inMilliseconds.clamp(0, total.toInt()).toDouble();
    final playing = h.adIsPlaying;

    return Column(
      children: [
        Expanded(
          child: Center(
            child: LayoutBuilder(
              builder: (context, box) {
                final side = box.maxWidth.clamp(0, 360).toDouble();
                return SizedBox(
                  width: side,
                  height: side,
                  child: AdCreative(
                    item: item,
                    format: 'audio',
                    height: side,
                    radius: 20,
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title.isEmpty ? kHouseAds.first.title : item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Cream.c50,
                  fontSize: 26,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                // Where the artist's name goes, in the plainest word there is.
                'Advertisement',
                style: TextStyle(
                  color: Cream.c400,
                  fontSize: 13,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        // The same bar as a song's, and deliberately not draggable: there is
        // nothing to scrub in a spot.
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: SliderComponentShape.noOverlay,
            activeTrackColor: _houseIndigo,
            thumbColor: _houseIndigo,
            inactiveTrackColor: _houseIndigo.withValues(alpha: 0.3),
          ),
          child: Slider(
            value: total <= 0 ? 0 : pos,
            max: total <= 0 ? 1 : total,
            onChanged: null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_fmt(h.adPosition),
                  style: TextStyle(color: Cream.c600, fontSize: 11)),
              Text(_fmt(h.adDuration),
                  style: TextStyle(color: Cream.c600, fontSize: 11)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Semantics(
              button: true,
              label: playing ? 'Pause' : 'Play',
              child: GestureDetector(
                onTap: () => playing ? h.pause() : h.play(),
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Cream.c50,
                    shape: BoxShape.circle,
                    boxShadow: kShadowLift,
                  ),
                  child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: AppInk.c900,
                      size: 32),
                ),
              ),
            ),
            if (h.adSkippable) ...[
              const SizedBox(width: 20),
              OutlinedButton(
                onPressed: h.skipAudioAd,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Cream.c50,
                  side: BorderSide(color: Cream.c400.withValues(alpha: 0.4)),
                  shape: const StadiumBorder(),
                  minimumSize: const Size(44, 44),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                ),
                child: const Text('Skip ad'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        if (link.isNotEmpty && item.showCta)
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _houseIndigo,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                ads.trackAd('promo_click', 'audio', 0);
                _open(link);
              },
              child: Text(item.cta.isEmpty ? 'Get started' : item.cta),
            ),
          ),
        const SizedBox(height: 10),
      ],
    );
  }
}


/// The same takeover, mini-bar sized: the spot where the song's row is, with
/// no like and no next — the two things that mean nothing during an ad.
class AdMiniBar extends StatefulWidget {
  const AdMiniBar({super.key, required this.handler});

  final MehfilAudioHandler handler;

  @override
  State<AdMiniBar> createState() => _AdMiniBarState();
}

class _AdMiniBarState extends State<AdMiniBar>
    with WidgetsBindingObserver, ForegroundTicker {
  @override
  Duration get tickEvery => const Duration(milliseconds: 250);

  @override
  void onForegroundTick() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    startTicker();
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.handler;
    final item = h.adItem ?? kHouseAds.first;
    final total = h.adDuration.inMilliseconds;
    final pos = h.adPosition.inMilliseconds.clamp(0, total);
    final playing = h.adIsPlaying;
    final left = h.adRemaining;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The spot's own progress, in the mini bar's own thin line.
        LinearProgressIndicator(
          value: total <= 0 ? 0 : pos / total,
          minHeight: 2,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
          valueColor: const AlwaysStoppedAnimation<Color>(_houseIndigo),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: AdCreative(
                    item: item,
                    format: 'audio',
                    height: 40,
                    radius: 8,
                    compact: true,
                    showSponsored: false,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title.isEmpty ? kHouseAds.first.title : item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c50, fontSize: 13.5),
                    ),
                    Text(
                      'Advertisement · ${left.inMinutes}:'
                      '${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c400, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              if (h.adSkippable)
                TextButton(
                  onPressed: h.skipAudioAd,
                  style: TextButton.styleFrom(
                    foregroundColor: Cream.c50,
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text('Skip'),
                ),
              GestureDetector(
                onTap: () => playing ? h.pause() : h.play(),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                      color: Cream.c50, shape: BoxShape.circle),
                  child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: AppInk.c900,
                      size: 24),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
