import 'package:flutter/material.dart';

import '../theme.dart';

/// THE END OF A FEED, IN EVERY TAB.
///
/// The महफ़िल wordmark, "Crafted with ❤️ in India" and a small copyright line —
/// the sign-off Blinkit, Zepto and Instamart all put at the bottom of a scroll,
/// and the thing that tells you a list has genuinely ended rather than failed
/// to load. It began as a private widget at the foot of the home feed; Search
/// and Library scroll just as far and ended on nothing, which read as a list
/// that had been cut off.
///
/// Purely presentational: no state, no controller, safe to drop at the end of
/// any scrollable.
class BrandedFooter extends StatelessWidget {
  const BrandedFooter({
    super.key,
    this.message = 'Your everyday music companion',
  });

  /// The one line that changes between tabs.
  ///
  /// The wordmark and "Crafted with ❤️ in India" are the brand and stay put —
  /// repeating them is the point of a sign-off. This line is not: the same
  /// sentence under Search, Library, Liked and History reads as a template
  /// nobody looked at twice, so each end says something true about the list
  /// that just ended.
  final String message;

  @override
  Widget build(BuildContext context) {
    // Full width, always: inside a parent Column that aligns its children to
    // the start (Search, Library) this used to shrink to its widest line and
    // sit against the left edge — centred within itself, not on the screen.
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 34, 20, 28),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 1,
              constraints: const BoxConstraints(maxWidth: 220),
              margin: const EdgeInsets.only(bottom: 22),
              color: Cream.c50.withValues(alpha: 0.06),
            ),
            Text(
              'महफ़िल',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.0,
                height: 1.0,
                color: Cream.c50.withValues(alpha: 0.16),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Crafted with ',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Cream.c200.withValues(alpha: 0.55),
                  ),
                ),
                const Icon(Icons.favorite, size: 13, color: Color(0xFFE53935)),
                Text(
                  ' in India',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Cream.c200.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: Cream.c400.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '© ${DateTime.now().year} महफ़िल',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                letterSpacing: 0.2,
                color: Cream.c400.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
