import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../nav.dart';
import '../services/auth_service.dart';
import '../services/firebase_service.dart';
import 'insights_screen.dart';
import '../services/greeting.dart';
import '../services/stats_service.dart';
import '../theme.dart';
import '../widgets/offline_dialog.dart';
import 'about_screen.dart';
import 'auth_sheet.dart';
import 'feedback_sheet.dart';

/// You: a greeting, your listening (counted only on your device, and carried to
/// your account when signed in), sign-in/out, and a word to us.
class AccountSheet extends StatelessWidget {
  const AccountSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final stats = context.watch<StatsService>().stats;
    final user = auth.user;
    final hello = greetingFor(DateTime.now()).hello;

    return SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          color: AppInk.c800,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            Text(user == null ? hello : '$hello, ${user.name}',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 20, fontFamily: 'Georgia')),
            if (user != null && user.email.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(user.email, style: const TextStyle(color: Cream.c400, fontSize: 12.5)),
            ],
            const SizedBox(height: 18),

            // ── your listening ──
            // Combined across your devices when signed in; this device's own
            // until that lands, and for a guest.
            _CombinedStatsCard(stats),
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const InsightsScreen()),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                decoration: BoxDecoration(
                  color: AppInk.c600,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.insights_rounded, color: Gold.c400, size: 20),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text('See your Insights',
                          style: TextStyle(
                              color: Cream.c50,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600)),
                    ),
                    Icon(Icons.chevron_right_rounded, color: Cream.c400, size: 22),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            if (FirebaseService.enabled) ...[
              if (user == null)
                FilledButton(
                  onPressed: () {
                    if (blockedOffline(context,
                        'Signing in needs a connection. Come back online to link your account.')) {
                      return;
                    }
                    _open(context, const AuthSheet());
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: Cream.c50,
                    foregroundColor: AppInk.c900,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Sign in — carry your library between devices'),
                )
              else
                OutlinedButton(
                  onPressed: () {
                    if (blockedOffline(context,
                        'Signing out sends your latest changes to your account first, so it needs a connection. Try again when you are online.')) {
                      return;
                    }
                    auth.signOut();
                    Navigator.of(context).pop();
                  },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Sign out', style: TextStyle(color: Cream.c200)),
                ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: () => _open(context, const FeedbackSheet()),
                child: Text('Tell us what you think',
                    style: TextStyle(color: Gold.c400, fontSize: 13)),
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    replayTour?.call();
                  },
                  child: Text('Take the tour', style: TextStyle(color: Cream.c400, fontSize: 13)),
                ),
                Text('·', style: TextStyle(color: Cream.c600)),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    pushOnce(context, AboutScreen.route());
                  },
                  child: Text('About', style: TextStyle(color: Cream.c400, fontSize: 13)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context, Widget sheet) {
    if (tappedTwice(sheet.runtimeType.toString())) return; // ignore a double-tap
    Navigator.of(context).pop();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => sheet,
    );
  }
}

/// Shows the account-wide listening (every device summed) when signed in,
/// falling back to this device's own figures. Fetches once — a cross-device
/// total does not need per-frame freshness, and this keeps reads negligible.
class _CombinedStatsCard extends StatefulWidget {
  const _CombinedStatsCard(this.local);
  final Stats local;

  @override
  State<_CombinedStatsCard> createState() => _CombinedStatsCardState();
}

class _CombinedStatsCardState extends State<_CombinedStatsCard> {
  Stats? _combined;

  @override
  void initState() {
    super.initState();
    if (syncService.auth.user != null) {
      syncService.fetchCombinedInsights().then((c) {
        if (mounted && c != null) setState(() => _combined = c.stats);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _combined ?? widget.local;
    return _StatsCard(
      songs: s.songs,
      time: StatsService.humanTime(s.seconds),
      days: s.days,
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.songs, required this.time, required this.days});
  final int songs;
  final String time;
  final int days;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: AppInk.c700,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _stat('$songs', songs == 1 ? 'song' : 'songs'),
          _divider(),
          _stat(time, 'listened'),
          _divider(),
          _stat('$days', days == 1 ? 'day' : 'days'),
        ],
      ),
    );
  }

  Widget _divider() =>
      Container(width: 1, height: 28, color: Colors.white12);

  Widget _stat(String value, String label) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Gold.c400, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: Cream.c400, fontSize: 11)),
        ],
      );
}
