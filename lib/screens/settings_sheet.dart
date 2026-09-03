import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'equalizer_sheet.dart';
import 'onboarding_screen.dart';

/// The listener's own controls — currently text size, matching the website's
/// Normal / Large / Larger. Kept behind a sheet so the main screen stays quiet.
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final set = context.watch<SettingsService>();

    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 20),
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
          Text('Crossfade',
              style: TextStyle(
                  color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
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
          SizedBox(
            width: double.infinity,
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: set.canvasEnabled,
            onChanged: (v) => set.setCanvasEnabled(v),
            activeColor: Gold.c400,
            title: Text('Canvas (animated cover)',
                style: TextStyle(color: Cream.c50, fontSize: 14)),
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
        ],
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
