import 'package:flutter/material.dart';

import '../services/sync_service.dart';
import '../theme.dart';

/// Asked once, the first time someone signs in on a phone that already has
/// playlists into an account that also has some. Plain language, no jargon:
/// which set do you want — or both?
Future<MergeChoice?> showMergeChoice(
  BuildContext context,
  int deviceCount,
  int accountCount,
) {
  return showDialog<MergeChoice>(
    context: context,
    barrierDismissible: false,
    builder: (context) => Dialog(
      backgroundColor: AppInk.c800,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Welcome back',
                style: TextStyle(color: Cream.c50, fontSize: 22, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'Your account already has ${_lists(accountCount)}, and this phone has '
              '${_lists(deviceCount)}. Which would you like to keep?',
              style: const TextStyle(color: Cream.c400, fontSize: 13.5, height: 1.5),
            ),
            const SizedBox(height: 18),
            _Choice(
              title: 'Keep both',
              subtitle: 'Put everything together — nothing is lost. (Recommended)',
              highlighted: true,
              onTap: () => Navigator.of(context).pop(MergeChoice.merge),
            ),
            const SizedBox(height: 10),
            _Choice(
              title: "Keep my account's playlists",
              subtitle: 'Use the $accountCount from your account. This phone\'s $deviceCount are set aside.',
              onTap: () => Navigator.of(context).pop(MergeChoice.keepAccount),
            ),
            const SizedBox(height: 10),
            _Choice(
              title: "Keep this phone's playlists",
              subtitle: 'Use the $deviceCount on this phone. Your account is replaced with these.',
              onTap: () => Navigator.of(context).pop(MergeChoice.keepDevice),
            ),
          ],
        ),
      ),
    ),
  );
}

String _lists(int n) => '$n playlist${n == 1 ? '' : 's'}';

class _Choice extends StatelessWidget {
  const _Choice({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlighted = false,
  });
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: highlighted ? Gold.c400.withValues(alpha: 0.12) : AppInk.c700,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: highlighted ? Gold.c400.withValues(alpha: 0.4) : Colors.white10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TextStyle(
                    color: highlighted ? Gold.c300 : Cream.c50,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(subtitle,
                style: const TextStyle(color: Cream.c400, fontSize: 11.5, height: 1.35)),
          ],
        ),
      ),
    );
  }
}
