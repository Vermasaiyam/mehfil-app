import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../nav.dart';
import '../services/auth_service.dart';
import '../services/ads_service.dart';
import '../services/firebase_service.dart';
import '../services/update_service.dart';
import 'ads_admin_screen.dart';
import 'moderation_admin_screen.dart';
import 'notify_admin_screen.dart';
import 'update_admin_screen.dart';
import 'insights_screen.dart';
import 'playlist_share_sheet.dart' show showAppShareSheet;
import '../services/greeting.dart';
import '../services/stats_service.dart';
import '../theme.dart';
import '../widgets/sheet_frame.dart';
import '../widgets/offline_dialog.dart';
import '../widgets/recap_card.dart';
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

    return SheetFrame(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(user == null ? hello : '$hello, ${user.name}',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            if (user != null && user.email.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(user.email, style: const TextStyle(color: Cream.c400, fontSize: 12.5)),
            ],
            const SizedBox(height: 18),

            // A guest's first need is to log in — so it sits right under the
            // greeting, not below the stats, and reads as one short word the
            // way Spotify's does.
            if (user == null && FirebaseService.enabled) ...[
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
                child: const Text('Log in'),
              ),
              const SizedBox(height: 16),
            ],

            // ── your listening ──
            // Combined across your devices when signed in; this device's own
            // until that lands, and for a guest.
            _CombinedStatsCard(stats),
            const SizedBox(height: 10),
            // Your Recap (Wrapped) — one tap from here, not buried under
            // Insights. Hides itself until there is enough listening.
            const RecapCard(),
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
            const SizedBox(height: 10),
            // Admins only: the NirmaanAI promos. The row appears for an account
            // with an `admin/{uid}` document and for nobody else; the Firestore
            // rules refuse the write to everyone else regardless.
            if (context.watch<AdsService>().isAdmin) ...[
              _AdminRow(
                icon: Icons.campaign_rounded,
                label: 'Ads',
                route: AdsAdminScreen.route,
              ),
              const SizedBox(height: 10),
              // How hard the app pushes its own updates — the same numbers
              // that used to need a new build to change.
              _AdminRow(
                icon: Icons.system_update_rounded,
                label: 'Updates',
                route: UpdateAdminScreen.route,
              ),
              const SizedBox(height: 10),
              // One message to everyone with Mehfil — phones and browsers,
              // signed in or not.
              _AdminRow(
                icon: Icons.notifications_active_rounded,
                label: 'Notifications',
                route: NotifyAdminScreen.route,
              ),
              const SizedBox(height: 10),
              // What came back: the reviews, and everything reported as
              // broken. The website has had this from the start; a phone
              // could not read a word of it, so answering anyone meant
              // being at a desk.
              _AdminRow(
                icon: Icons.rate_review_rounded,
                label: 'Reviews & reports',
                route: ModerationAdminScreen.route,
              ),
              const SizedBox(height: 10),
            ],
            // Check for a new version by hand — for anyone who dismissed the
            // launch banner and wants to update now. Android only (the update is
            // a sideloaded APK).
            if (!kIsWeb && Platform.isAndroid) ...[
              const _CheckUpdatesRow(),
              const SizedBox(height: 16),
            ],

            // Set a password on a Google-only account, so it can ALSO sign in
            // with email + password. Hidden once the account has one.
            if (user != null && FirebaseService.enabled && !auth.hasPassword) ...[
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _setPassword(context, auth),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                  decoration: BoxDecoration(
                    color: AppInk.c600,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.password_rounded, color: Gold.c400, size: 20),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text('Set a password',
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
            ],

            if (FirebaseService.enabled) ...[
              if (user != null)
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
            const SizedBox(height: 6),
            // Share Mehfil — front and centre on the profile sheet, so it's a
            // one-tap invite from the screen people open to manage themselves.
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                showAppShareSheet(context);
              },
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              style: OutlinedButton.styleFrom(
                foregroundColor: Cream.c50,
                side: BorderSide(color: Cream.c400.withValues(alpha: 0.4)),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              ),
              label: const Text('Share Mehfil'),
            ),
            const SizedBox(height: 2),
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
  ({DateTime? ackAt, DateTime? stuckSince})? _health;

  @override
  void initState() {
    super.initState();
    if (syncService.auth.user != null) {
      syncService.fetchCombinedInsights().then((c) {
        if (mounted && c != null) setState(() => _combined = c.stats);
      });
      syncService.syncHealth().then((h) {
        if (mounted) setState(() => _health = h);
      });
    }
  }

  /// "Saved to your account 12 min ago" — or a warning when this phone's
  /// listening has been stuck on the phone. The one line that would have said,
  /// before an uninstall, that 23 hours had never left the device.
  Widget _healthLine() {
    final h = _health;
    if (h == null) return const SizedBox.shrink();
    final stuck = h.stuckSince;
    final String text;
    final Color color;
    if (stuck != null) {
      text = 'Your listening has not reached your account since ${_ago(stuck)} — '
          'check your connection before signing out or removing the app.';
      color = const Color(0xFFE8A46A);
    } else if (h.ackAt != null) {
      text = 'Saved to your account ${_ago(h.ackAt!)}.';
      color = Cream.c600;
    } else {
      text = 'Not saved to your account yet — it goes up as you listen.';
      color = Cream.c600;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4, right: 4),
      child: Text(text, style: TextStyle(color: color, fontSize: 11.5, height: 1.35)),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} day${d.inDays == 1 ? '' : 's'} ago';
  }

  @override
  Widget build(BuildContext context) {
    final s = _combined ?? widget.local;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatsCard(
          songs: s.songs,
          time: StatsService.humanTime(s.seconds),
          days: s.days,
        ),
        _healthLine(),
      ],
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

/// Ask for a new password and link it to the signed-in (Google) account, so it
/// can also sign in with email + password. Shows the outcome as a snackbar.
Future<void> _setPassword(BuildContext context, AuthService auth) async {
  final messenger = rootMessenger;
  final nav = Navigator.of(context);
  final result = await showDialog<AuthResult>(
    context: context,
    builder: (_) => _SetPasswordDialog(
      email: auth.user?.email ?? '',
      auth: auth,
    ),
  );
  if (result != null && result.message != null) {
    // Close the account sheet first (as the Check-for-updates row does), so the
    // outcome snackbar shows unobstructed instead of behind the sheet.
    nav.maybePop();
    messenger.showSnackBar(SnackBar(content: Text(result.message!)));
  }
}

class _SetPasswordDialog extends StatefulWidget {
  const _SetPasswordDialog({required this.email, required this.auth});
  final String email;
  final AuthService auth;

  @override
  State<_SetPasswordDialog> createState() => _SetPasswordDialogState();
}

class _SetPasswordDialogState extends State<_SetPasswordDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pass = _controller.text;
    if (pass.trim().length < 6) {
      setState(() => _error = 'At least six characters.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.auth.linkPassword(pass);
    if (!mounted) return;
    if (result.ok) {
      Navigator.of(context).pop(result);
    } else {
      setState(() {
        _busy = false;
        _error = result.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppInk.c700,
      title: const Text('Set a password',
          style: TextStyle(color: Cream.c50, fontSize: 18)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.email.isEmpty
                ? 'Choose a password for your account.'
                : 'Choose a password for ${widget.email}. You can then sign in with your email too.',
            style: const TextStyle(color: Cream.c400, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            obscureText: _obscure,
            autofocus: true,
            enabled: !_busy,
            onSubmitted: (_) => _submit(),
            style: const TextStyle(color: Cream.c50),
            decoration: InputDecoration(
              hintText: 'New password',
              hintStyle: const TextStyle(color: Cream.c600),
              errorText: _error,
              enabledBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Colors.white24)),
              focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Gold.c400)),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                    color: Cream.c600, size: 20),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: Cream.c400)),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          style: FilledButton.styleFrom(
              backgroundColor: Cream.c50, foregroundColor: AppInk.c900),
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Set password'),
        ),
      ],
    );
  }
}

/// A manual "Check for updates" row — for anyone who dismissed the launch banner
/// and wants to update now. Checks the releases manifest and either surfaces the
/// update banner (the forced gate takes over on its own) or says it's up to date.
class _CheckUpdatesRow extends StatefulWidget {
  const _CheckUpdatesRow();
  @override
  State<_CheckUpdatesRow> createState() => _CheckUpdatesRowState();
}

class _CheckUpdatesRowState extends State<_CheckUpdatesRow> {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    final messenger = rootMessenger;
    final nav = Navigator.of(context);
    await updateService.check();
    if (!mounted) return;
    setState(() => _busy = false);
    if (updateService.forced) return; // the forced gate takes over the whole app
    final info = updateService.info;
    // Close the sheet either way, so the banner OR the "latest version"
    // snackbar shows unobstructed instead of behind the sheet.
    nav.maybePop();
    if (info != null && info.status == UpdateStatus.optional) {
      showUpdateBanner(updateService);
    } else {
      messenger.showSnackBar(
          const SnackBar(content: Text("You're on the latest version.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _busy ? null : _check,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
        decoration: BoxDecoration(
          color: AppInk.c600,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.system_update_rounded, color: Gold.c400, size: 20),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Check for updates',
                  style: TextStyle(
                      color: Cream.c50,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600)),
            ),
            _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400))
                : const Icon(Icons.chevron_right_rounded, color: Cream.c400, size: 22),
          ],
        ),
      ),
    );
  }
}


/// One row in the admin block: an icon, a name and a chevron, opening a back
/// office screen. The rows only exist for an account with an `admin/{uid}`
/// document, and the Firestore rules refuse every write without one — this is
/// a door, not a lock.
class _AdminRow extends StatelessWidget {
  const _AdminRow({required this.icon, required this.label, required this.route});

  final IconData icon;
  final String label;
  final Route<void> Function() route;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(route()),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
          decoration: BoxDecoration(
            color: AppInk.c600,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(icon, color: Gold.c400, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label,
                    style: const TextStyle(
                        color: Cream.c50,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600)),
              ),
              Icon(Icons.chevron_right_rounded, color: Cream.c400, size: 22),
            ],
          ),
        ),
      );
}
