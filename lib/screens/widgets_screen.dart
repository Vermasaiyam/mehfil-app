import 'package:flutter/material.dart';

import '../services/widget_pin_service.dart';
import '../theme.dart';

/// HOME-SCREEN WIDGETS, somewhere people can actually find them.
///
/// Both widgets shipped long before this screen did, and almost nobody had
/// one: finding them meant knowing to touch and hold the home screen and
/// scroll the launcher's drawer. Here they are a card each, with a drawing of
/// what you get and one button that asks the launcher to add it.
///
/// The button is only shown when the launcher will take the request — see
/// [WidgetPinService]. When it will not, the directions to the drawer are
/// shown instead, because a button that silently does nothing is worse than
/// no button.
class WidgetsScreen extends StatefulWidget {
  const WidgetsScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const WidgetsScreen());

  @override
  State<WidgetsScreen> createState() => _WidgetsScreenState();
}

class _WidgetsScreenState extends State<WidgetsScreen> {
  /// Null while we are still asking the launcher.
  bool? _canPin;

  @override
  void initState() {
    super.initState();
    WidgetPinService.supported().then((ok) {
      if (mounted) setState(() => _canPin = ok);
    });
  }

  Future<void> _add(MehfilWidget which, String name) async {
    final raised = await WidgetPinService.pin(which);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          // Careful wording: the platform never tells us whether they accepted.
          raised
              ? 'Look for the "Add widget" prompt on your home screen.'
              : 'Could not ask your home screen. Add $name from its widget list.',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppInk.c900,
        appBar: AppBar(
          backgroundColor: AppInk.c900,
          title: const Text('Home screen widgets'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const Text(
                'Put Mehfil on your home screen — what is playing, or your '
                'playlists, a tap from anywhere.',
                style: TextStyle(color: Cream.c400, fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 18),
              _WidgetCard(
                name: 'Now playing',
                description:
                    'The song, its cover, and like · previous · play · next. '
                    'Updates as the music does.',
                size: '4 × 2',
                preview: const _NowPlayingPreview(),
                canPin: _canPin,
                onAdd: () => _add(MehfilWidget.nowPlaying, 'Now playing'),
              ),
              const SizedBox(height: 16),
              _WidgetCard(
                name: 'Your playlists',
                description:
                    'Liked Songs, your mixes and everything you saved. Tap one '
                    'and it plays.',
                size: '4 × 3',
                preview: const _PlaylistsPreview(),
                canPin: _canPin,
                onAdd: () => _add(MehfilWidget.playlists, 'Your playlists'),
              ),
              const SizedBox(height: 22),
            ],
          ),
        ),
      );
}

class _WidgetCard extends StatelessWidget {
  const _WidgetCard({
    required this.name,
    required this.description,
    required this.size,
    required this.preview,
    required this.canPin,
    required this.onAdd,
  });

  final String name;
  final String description;
  final String size;
  final Widget preview;
  final bool? canPin;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppInk.c700,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            preview,
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Cream.c50, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                Text(size,
                    style: const TextStyle(color: Cream.c600, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              description,
              style: const TextStyle(color: Cream.c400, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            if (canPin == false)
              // NOT A DISABLED BUTTON. "Add it from your home screen", drawn
              // as a pill nobody can press, reads as a broken button and was
              // the first thing anyone asked about this screen. The launcher
              // genuinely will not take widget requests from an app — on this
              // phone NOTHING handles CONFIRM_PIN_APPWIDGET, which is exactly
              // what `isRequestPinAppWidgetSupported` reports — and there is
              // no other API that puts a widget on a home screen. So where the
              // button would have been, say what to do instead.
              const Text(
                'This launcher does not let apps add widgets. Touch and hold '
                'an empty part of your home screen, tap Widgets, and look for '
                'Mehfil.',
                style: TextStyle(color: Cream.c400, fontSize: 12.5, height: 1.45),
              )
            else
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  // Disabled until we know, so the first frame cannot offer a
                  // button that turns out to do nothing.
                  onPressed: canPin == true ? onAdd : null,
                  child: const Text('Add to home screen'),
                ),
              ),
          ],
        ),
      );
}

/// A drawing of the Now playing widget. Not a screenshot — a screenshot would
/// go stale the first time the widget's layout changed, and this only has to
/// say what you are about to get.
class _NowPlayingPreview extends StatelessWidget {
  const _NowPlayingPreview();

  @override
  Widget build(BuildContext context) => _Frame(
        height: 92,
        child: Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppInk.c600,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.music_note_rounded,
                  color: Cream.c600, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Bar(width: 110, height: 9, color: Cream.c200),
                  const SizedBox(height: 7),
                  _Bar(width: 70, height: 7, color: Cream.c600),
                  const SizedBox(height: 11),
                  Row(
                    children: const [
                      Icon(Icons.favorite_border_rounded,
                          color: Gold.c400, size: 17),
                      SizedBox(width: 14),
                      Icon(Icons.skip_previous_rounded,
                          color: Cream.c200, size: 17),
                      SizedBox(width: 14),
                      Icon(Icons.play_arrow_rounded, color: Cream.c50, size: 19),
                      SizedBox(width: 14),
                      Icon(Icons.skip_next_rounded, color: Cream.c200, size: 17),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// A drawing of the Playlists widget.
class _PlaylistsPreview extends StatelessWidget {
  const _PlaylistsPreview();

  @override
  Widget build(BuildContext context) => _Frame(
        // 15 (header) + 12 + 3x24 (rows) + 2x10 (gaps) = 119, and 24 of
        // padding on top of that.
        height: 143,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(Icons.library_music_rounded, color: Gold.c400, size: 15),
                SizedBox(width: 7),
                _Bar(width: 78, height: 8, color: Cream.c200),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < 3; i++) ...[
              Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: AppInk.c600,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(width: 9),
                  _Bar(width: 96.0 - i * 18, height: 7, color: Cream.c600),
                  const Spacer(),
                  const Icon(Icons.play_arrow_rounded,
                      color: Cream.c400, size: 15),
                ],
              ),
              if (i < 2) const SizedBox(height: 10),
            ],
          ],
        ),
      );
}

/// The dark rounded plate both previews sit on — a widget on a home screen.
class _Frame extends StatelessWidget {
  const _Frame({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        // A MINIMUM, NOT A FIXED HEIGHT. The plate's height says which widget
        // this is — 4x2 is shorter than 4x3 — but a hard height silently CLIPS
        // a drawing that outgrows it, and that is what happened: the playlists
        // plate was 118 (94 inside the padding) while its rows needed 119, so
        // the third row was cut in half on a real phone. Growing is ugly at
        // worst; clipping looked like a broken widget.
        constraints: BoxConstraints(minHeight: height),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppInk.c900,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Cream.c600.withValues(alpha: 0.18)),
        ),
        child: child,
      );
}

/// A blurred-out line of text, the way a mock shows words it does not have.
class _Bar extends StatelessWidget {
  const _Bar({required this.width, required this.height, required this.color});

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(4),
        ),
      );
}
