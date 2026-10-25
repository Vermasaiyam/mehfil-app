import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/settings_service.dart';
import '../theme.dart';
import '../widgets/sheet_frame.dart';

/// A graphic equalizer (Android). Reads the device's band set from the audio
/// engine, draws a vertical fader per band plus a bass-boost slider, and writes
/// changes live. Gains and the on/off state persist via [SettingsService], and
/// are re-applied on launch by main._applySavedEq.
class EqualizerSheet extends StatefulWidget {
  const EqualizerSheet({super.key});

  @override
  State<EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<EqualizerSheet> {
  AndroidEqualizerParameters? _params;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // The effects are not in this session's pipeline — they are attached only
    // when the saved settings already use one (see
    // MehfilAudioHandler.withAudioEffects), because merely having them there
    // stops some devices playing at all. Switching the equalizer on below
    // saves that choice; the effects are built on the next launch.
    if (!audioHandler.withAudioEffects) {
      setState(() => _error =
          'Switch the equalizer on here, then reopen Mehfil — the equalizer '
          'and bass boost start with the app.');
      return;
    }
    try {
      // Parameters are only readable while the effect is active — turn it on to
      // read the band layout, then (in the finally) honour the saved on/off state.
      await audioHandler.equalizer.setEnabled(true);
      // Some devices never resolve `parameters` until audio has loaded — cap the
      // wait so the sheet shows a clear message instead of spinning forever.
      final p = await audioHandler.equalizer.parameters
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _params = p);
    } catch (e) {
      if (mounted) setState(() => _error = 'Equalizer not available on this device.');
    } finally {
      // Always restore the persisted state — even on a timeout or if the sheet
      // was closed mid-read — so reading the layout never leaves the EQ on.
      if (!settings.eqEnabled) {
        try {
          await audioHandler.equalizer.setEnabled(false);
        } catch (_) {/* effect gone — nothing to restore */}
      }
    }
  }

  void _saveGains() {
    final p = _params;
    if (p == null) return;
    settings.setEqGains(p.bands.map((b) => b.gain).toList());
  }

  @override
  Widget build(BuildContext context) {
    final set = context.watch<SettingsService>();
    return SheetFrame(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Equalizer',
                    style: TextStyle(color: Cream.c50, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                const Spacer(),
                Switch(
                  value: set.eqEnabled,
                  activeColor: Gold.c400,
                  onChanged: (on) {
                    set.setEqEnabled(on);
                    audioHandler.setEqualizerEnabled(on);
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(_error!, style: TextStyle(color: Cream.c400, fontSize: 13)),
              )
            else if (_params == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator(color: Gold.c400)),
              )
            else ...[
              Opacity(
                opacity: set.eqEnabled ? 1 : 0.4,
                child: IgnorePointer(
                  ignoring: !set.eqEnabled,
                  child: SizedBox(
                    height: 220,
                    // Each band takes an equal share of the width, so any number
                    // of bands (5 on most phones, up to 10+) always fits — a plain
                    // Row of intrinsic-width faders would overflow on a narrow one.
                    child: Row(
                      children: [
                        for (final band in _params!.bands)
                          Expanded(
                            child: _BandFader(
                              band: band,
                              min: _params!.minDecibels,
                              max: _params!.maxDecibels,
                              onChanged: (v) {
                                band.setGain(v);
                                setState(() {});
                              },
                              onDone: _saveGains,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text('Bass boost', style: TextStyle(color: Cream.c200, fontSize: 13)),
              Slider(
                value: set.bassBoost,
                activeColor: Gold.c400,
                onChanged: (v) {
                  set.setBassBoost(v);
                  audioHandler.setBassBoost(v);
                },
              ),
            ],
          ],
        ),
    );
  }
}

/// One vertical band fader — a rotated Slider with its centre frequency below.
class _BandFader extends StatelessWidget {
  const _BandFader({
    required this.band,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onDone,
  });

  final AndroidEqualizerBand band;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final VoidCallback onDone;

  String get _label {
    final hz = band.centerFrequency;
    return hz >= 1000 ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k' : hz.toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: RotatedBox(
            quarterTurns: -1,
            child: Slider(
              value: band.gain.clamp(min, max),
              min: min,
              max: max,
              activeColor: Gold.c400,
              onChanged: onChanged,
              onChangeEnd: (_) => onDone(),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(_label, style: TextStyle(color: Cream.c400, fontSize: 10)),
      ],
    );
  }
}
