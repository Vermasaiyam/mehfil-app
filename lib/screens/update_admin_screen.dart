import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../main.dart' show updateService;
import '../models/update_policy.dart';
import '../nav.dart';
import '../services/firebase_service.dart';
import '../theme.dart';

/// HOW HARD THE APP PUSHES ITS OWN UPDATES — set here, not in a build.
///
/// Reachable only from the account sheet's admin rows, and the Firestore rules
/// refuse the write to anyone without an `admin/{uid}` document, so this
/// screen is convenience rather than security.
///
/// What it writes is `config/updates`, which every copy of the app reads on
/// launch (see UpdateService.loadPolicy). The numbers are launches, not days:
/// a listener who opens Mehfil once a week has weeks before an allowance of 7
/// runs out.
class UpdateAdminScreen extends StatefulWidget {
  const UpdateAdminScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const UpdateAdminScreen());

  @override
  State<UpdateAdminScreen> createState() => _UpdateAdminScreenState();
}

class _UpdateAdminScreenState extends State<UpdateAdminScreen> {
  UpdatePolicy _policy = updateService.policy;
  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Read the live document rather than trusting this device's cached copy:
  /// another admin may have changed it since this app launched, and saving a
  /// stale page would quietly undo them.
  Future<void> _load() async {
    if (!FirebaseService.enabled) {
      setState(() => _loading = false);
      return;
    }
    try {
      final snap = await FirebaseFirestore.instance
          .collection('config')
          .doc('updates')
          .get();
      final data = snap.data();
      if (!mounted) return;
      setState(() {
        if (data != null) _policy = UpdatePolicy.parse(data);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    var ok = false;
    try {
      await FirebaseFirestore.instance
          .collection('config')
          .doc('updates')
          .set(_policy.toMap());
      ok = true;
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    // This device should obey what was just saved without waiting for a
    // relaunch — the admin is usually testing on it.
    if (ok) updateService.policy = _policy;
    rootMessenger.showSnackBar(SnackBar(
        content: Text(ok
            ? 'Update settings saved.'
            : 'Could not save. Check your connection.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        title: const Text('Updates'),
        actions: [
          TextButton(
            onPressed: _saving || _loading ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: Gold.c400))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _card([
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _policy.enabled,
                      onChanged: (v) =>
                          setState(() => _policy = _policy.copyWith(enabled: v)),
                      title: const Text('Tell people about new versions'),
                      subtitle: const Text(
                          'Off means the app never mentions an update on its '
                          'own — no banner and no forced screen, however far '
                          'behind someone is. Checking by hand in Settings '
                          'still works.'),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  _heading('When "later" runs out'),
                  _note(
                      'Counted in LAUNCHES, not days: 6 means six times they '
                      'opened Mehfil, saw the banner and carried on — the '
                      'seventh asks properly and will not take no. Set a '
                      'number to 0 to force it the first time, or use Never '
                      'to only ever offer.'),
                  _card([
                    _waits(
                      label: 'A big release (1.4 → 2.0)',
                      value: _policy.majorWaits,
                      onChanged: (v) =>
                          setState(() => _policy = _policy.copyWith(majorWaits: v)),
                    ),
                    const Divider(height: 20),
                    _waits(
                      label: 'A feature release (1.4 → 1.5)',
                      value: _policy.minorWaits,
                      onChanged: (v) =>
                          setState(() => _policy = _policy.copyWith(minorWaits: v)),
                    ),
                    const Divider(height: 20),
                    _waits(
                      label: 'A fix (1.5.0 → 1.5.1)',
                      value: _policy.patchWaits,
                      onChanged: (v) =>
                          setState(() => _policy = _policy.copyWith(patchWaits: v)),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  _note(
                      'These apply to the phone app only — the website updates '
                      'itself. A listener on a build older than the one you '
                      'published sees whichever of these matches the size of '
                      'the jump.'),
                ],
              ),
      ),
    );
  }

  /// One allowance: a number the admin types, a Never switch, and a plain
  /// sentence saying what it will actually do — the whole point of the screen
  /// is that nobody should have to work that out.
  Widget _waits({
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    final never = value < 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                color: Cream.c50, fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Row(
          children: [
            SizedBox(
              width: 110,
              child: TextFormField(
                key: ValueKey('$label-$never'),
                initialValue: never ? '' : '$value',
                enabled: !never,
                keyboardType: TextInputType.number,
                style: const TextStyle(fontSize: 14),
                decoration: const InputDecoration(
                  labelText: 'Launches',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final n = int.tryParse(v.trim());
                  if (n == null) return;
                  onChanged(n < 0
                      ? 0
                      : (n > kMaxUpdateWaits ? kMaxUpdateWaits : n));
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: never,
                onChanged: (v) => onChanged(v ? kNeverForce : 6),
                title: const Text('Never force', style: TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          never
              ? 'Always a choice — the banner can be dismissed for ever.'
              : value == 0
                  ? 'Forced the first time they open Mehfil after it is out.'
                  : 'Offered for $value launches, forced on launch ${value + 1}.',
          style: TextStyle(color: Cream.c400, fontSize: 11.5),
        ),
      ],
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Text(text,
            style: const TextStyle(
                color: Cream.c50, fontSize: 15, fontWeight: FontWeight.w700)),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text(text,
            style: TextStyle(color: Cream.c400, fontSize: 12, height: 1.35)),
      );

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
        decoration: BoxDecoration(
          color: AppInk.c600,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}
