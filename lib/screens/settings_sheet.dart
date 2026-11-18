import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../nav.dart';
import '../services/settings_service.dart';
import '../services/update_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'about_screen.dart';
import 'report_sheet.dart';
import 'blocked_screen.dart';
import 'equalizer_sheet.dart';
import 'onboarding_screen.dart';
import 'widgets_screen.dart';
import 'playlist_share_sheet.dart' show showAppShareSheet;

/// The listener's own controls — text size, playback (crossfade, equalizer,
/// canvas) and offline. A full screen (not a bottom sheet) wrapped in SafeArea,
/// so every control has room and the whole page scrolls correctly.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
        settings: const RouteSettings(name: 'settings'),
        builder: (_) => const SettingsScreen(),
      );

  @override
  Widget build(BuildContext context) {
    final set = context.watch<SettingsService>();
    final upd = context.watch<UpdateService>();

    return Scaffold(
      backgroundColor: AppInk.c800,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Cream.c50),
        title: const Text('Settings',
            style: TextStyle(
                color: Cream.c50,
                fontSize: 18,
                fontFamily: 'Montserrat',
                fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your music',
              style: TextStyle(
                  color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
              set.hasTaste
                  ? 'Personalized from the genres and artists you picked.'
                  : 'Tell us what you like for a home made for you.',
              style: TextStyle(color: Cream.c400, fontSize: 13)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                final nav = Navigator.of(context);
                nav.pop(); // close this sheet first so the wizard is on top
                nav.push(OnboardingScreen.route());
              },
              icon: const Icon(Icons.tune_rounded, size: 18, color: Gold.c400),
              label: Text(set.hasTaste ? 'Update your taste' : 'Personalize your music',
                  style: const TextStyle(color: Cream.c50, fontSize: 14)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Text size',
              style: TextStyle(
                  color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Larger text, across the whole app.',
              style: TextStyle(color: Cream.c400, fontSize: 13)),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final entry in SettingsService.steps.entries)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _Choice(
                      label: entry.key,
                      selected: (set.userScale - entry.value).abs() < 0.01,
                      onTap: () => set.setUserScale(entry.value),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Text('Crossfade',
                  style: TextStyle(
                      color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
              const _InfoButton(
                message:
                    'Blends the end of one song into the start of the next so there\'s no silent gap between them. The slider sets how many seconds they overlap — higher means a longer, smoother blend. Off means songs change with a clean cut.',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              set.crossfadeSeconds == 0
                  ? 'Off — songs change with a clean cut.'
                  : 'Songs fade into each other over ${set.crossfadeSeconds}s.',
              style: TextStyle(color: Cream.c400, fontSize: 13)),
          Slider(
            value: set.crossfadeSeconds.toDouble(),
            min: 0,
            max: 12,
            divisions: 12,
            activeColor: Gold.c400,
            label: set.crossfadeSeconds == 0 ? 'Off' : '${set.crossfadeSeconds}s',
            onChanged: (v) => set.setCrossfadeSeconds(v.round()),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    builder: (_) => ChangeNotifierProvider.value(
                        value: set, child: const EqualizerSheet()),
                  ),
                  icon: const Icon(Icons.equalizer_rounded, color: Gold.c400, size: 18),
                  label: Text('Equalizer',
                      style: TextStyle(color: Cream.c50, fontSize: 14)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const _InfoButton(
                message:
                    'Shapes the sound to your taste. Each slider is a frequency band — drag it up to make those tones louder, down to make them quieter (bass on the left, treble on the right). Bass boost adds extra low-end punch. Android only.',
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: set.canvasEnabled,
            onChanged: (v) => set.setCanvasEnabled(v),
            activeColor: Gold.c400,
            title: Row(
              children: [
                Flexible(
                  child: Text('Canvas (animated cover)',
                      style: TextStyle(color: Cream.c50, fontSize: 14)),
                ),
                const _InfoButton(
                  message:
                      'Gives the cover art on the now-playing screen a slow, gentle zoom so it feels alive while music plays. It\'s purely visual and does not change the sound or use extra data.',
                ),
              ],
            ),
            subtitle: Text(
                'A slow, living motion on the now-playing artwork while a song plays.',
                style: TextStyle(color: Cream.c400, fontSize: 12, height: 1.3)),
          ),
          const SizedBox(height: 24),
          Text('Offline music',
              style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Songs you play are kept on this device so they can play again with no connection.',
              style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.4)),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: set.autoBackupEnabled,
            onChanged: (v) => set.setAutoBackupEnabled(v),
            activeColor: Gold.c400,
            title: Text('Automatic backup',
                style: TextStyle(color: Cream.c50, fontSize: 14)),
            subtitle: Text(
                'Off keeps the app from using storage on its own. "Save offline" on a song or playlist still works.',
                style: TextStyle(color: Cream.c400, fontSize: 12, height: 1.3)),
          ),
          const SizedBox(height: 4),
          const _CacheRow(),
          const SizedBox(height: 24),
          Text('App updates',
              style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Mehfil updates itself outside the Play Store. Keep it current automatically.',
              style: TextStyle(color: Cream.c400, fontSize: 13, height: 1.4)),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: upd.autoUpdate,
            onChanged: (v) => upd.setAutoUpdate(v),
            activeColor: Gold.c400,
            title: Text('Auto-update',
                style: TextStyle(color: Cream.c50, fontSize: 14)),
            subtitle: Text(
                'Downloads a new version in the background and opens the installer for you. Android still asks you to confirm the install once.',
                style: TextStyle(color: Cream.c400, fontSize: 12, height: 1.3)),
          ),
          const SizedBox(height: 10),
          _LinkCard(children: [
            _LinkRow(
              icon: Icons.system_update_rounded,
              title: 'Check for updates',
              subtitle: 'See if a newer version is out',
              onTap: () async {
                final messenger = rootMessenger;
                messenger.showSnackBar(
                    const SnackBar(content: Text('Checking for updates…')));
                final msg = await upd.checkNow();
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(SnackBar(content: Text(msg)));
              },
            ),
            _LinkRow(
              icon: Icons.block_rounded,
              title: 'Blocked songs & artists',
              subtitle: 'What will never play, and how to undo it',
              onTap: () => pushOnce(context, BlockedScreen.route()),
            ),
            // Both widgets shipped long before this row did, and almost
            // nobody had one — the launcher's widget drawer is not somewhere
            // people look.
            if (!kIsWeb && Platform.isAndroid)
              _LinkRow(
                icon: Icons.widgets_rounded,
                title: 'Home screen widgets',
                subtitle: 'Now playing, and your playlists',
                onTap: () => pushOnce(context, WidgetsScreen.route()),
              ),
            // A report that is NOT about a song. The song sheet lives behind
            // the player's "…", so until this existed the only way to tell us
            // anything was to be playing something.
            _LinkRow(
              icon: Icons.flag_outlined,
              title: 'Report a problem',
              subtitle: 'Something wrong with the app itself',
              onTap: () => showReportSheet(
                  context, context.read<PlayerController>(),
                  general: true),
            ),
            _LinkRow(
              icon: Icons.ios_share_rounded,
              title: 'Share Mehfil',
              subtitle: 'Send a friend the app',
              onTap: () => showAppShareSheet(context),
            ),
            _LinkRow(
              icon: Icons.info_outline_rounded,
              title: 'About Mehfil',
              subtitle: 'Version, what it is, and links',
              onTap: () => pushOnce(context, AboutScreen.route()),
            ),
          ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// A rounded card that stacks tappable rows with hairline dividers between them
/// — the "beautifully aligned" list for Share / Check for updates / About.
class _LinkCard extends StatelessWidget {
  const _LinkCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(Divider(
            color: Colors.white.withValues(alpha: 0.06),
            height: 1,
            indent: 56));
      }
      rows.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

/// One row of [_LinkCard]: a gold icon, a title and one-line subtitle, a chevron.
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onTap(),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Gold.c400.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: Gold.c400, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Cream.c400, fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded,
                color: Cream.c600, size: 22),
          ],
        ),
      ),
    );
  }
}

/// A small "i" that explains a feature in plain words. Tapping it shows a
/// tooltip (tap trigger, so it works on a phone with no hover/long-press).
class _InfoButton extends StatelessWidget {
  const _InfoButton({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: message,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 8),
      preferBelow: true,
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(12),
      textStyle: const TextStyle(color: Cream.c50, fontSize: 12.5, height: 1.35),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(Icons.info_outline_rounded, size: 17, color: Cream.c400),
      ),
    );
  }
}

/// Shows how much audio is cached, with a way to clear it.
class _CacheRow extends StatefulWidget {
  const _CacheRow();
  @override
  State<_CacheRow> createState() => _CacheRowState();
}

class _CacheRowState extends State<_CacheRow> {
  int? _bytes; // the tracked (removable) offline set — the headline figure
  int _total = 0; // every byte on disk, incl. orphans — drives Clear visibility
  PlayerController? _c;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-measure whenever offline data changes (a song saved or removed), so the
    // readout — and Clear — update live without reopening the sheet.
    final c = context.read<PlayerController>();
    if (c != _c) {
      _c?.removeListener(_refresh);
      _c = c..addListener(_refresh);
    }
  }

  @override
  void dispose() {
    _c?.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final u = await audioHandler.audioCache.usage();
    if (mounted) {
      setState(() {
        _bytes = u.tracked;
        _total = u.total;
      });
    }
  }

  String _human(int b) {
    if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.download_done_rounded, color: Gold.c400, size: 18),
        const SizedBox(width: 10),
        Text(_bytes == null ? 'Measuring…' : 'Saved for offline: ${_human(_bytes!)}',
            style: const TextStyle(color: Cream.c200, fontSize: 13)),
        const Spacer(),
        if (_total > 0)
          TextButton(
            // A FULL clear — downloads and auto-cache both — routed through the
            // controller so the Downloads card, playlist ticks and offline gating
            // all update together (not left showing "saved" with no file behind).
            onPressed: () async {
              await context.read<PlayerController>().clearAllOffline();
              await _refresh();
            },
            child: Text('Clear', style: TextStyle(color: Gold.c400, fontSize: 13)),
          ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Cream.c50 : AppInk.c700,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppInk.c900 : Cream.c200,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
