import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// Opens a link that launched or was sent to the app — a shared playlist/song.
///
/// The link can be the app's own web URL (`https://mehfilmusic.vercel.app/?list=…`
/// or `?v=…`), a `mehfil://` link, or any YouTube/Spotify/… URL shared to it.
/// Whatever it is, the raw string is handed to [onLink], which passes it to the
/// player's `open()` — that already knows how to parse every form.
/// A page on Mehfil's own website that has nothing in it to play — /about,
/// /privacy, a page named in a notification.
///
/// Mehfil is a VERIFIED app-link handler for its own domain, which means
/// Android never sends one of those links to a browser: it hands it to this
/// app, even when the app is the thing that asked for it to be opened. The
/// fallthrough then treats the URL as words to search for, and plays a song
/// that has nothing to do with the link — which is exactly what a broadcast
/// notification's "read more" did before this.
bool isOwnSitePage(String url, String siteHost) {
  final u = Uri.tryParse(url);
  if (u == null || u.queryParameters.isNotEmpty) return false;
  if (siteHost.isEmpty || u.host != siteHost) return false;
  return u.path.replaceAll('/', '').isNotEmpty;
}

class DeepLinkService {
  final AppLinks _links = AppLinks();
  StreamSubscription<Uri>? _sub;

  /// Start listening. Fires [onLink] for the launch link (if any) and every
  /// link that arrives while running. Fail-silent: a bad link never crashes.
  Future<void> init(void Function(String url) onLink) async {
    try {
      final initial = await _links.getInitialLink();
      if (initial != null) onLink(_normalize(initial));
      _sub = _links.uriLinkStream.listen(
        (uri) => onLink(_normalize(uri)),
        onError: (_) {},
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: deep-link init failed: $e');
    }
  }

  /// A `mehfil://…` link carries the target in its query/host; a web/http link
  /// is already in the shape `open()` expects. Pass the string through, letting
  /// the existing parser find `list=` / `v=` / a bare id.
  String _normalize(Uri uri) {
    // A voice assistant's App Action arrives as mehfil://open?q=<what was said>
    // (see res/xml/shortcuts.xml). The words themselves are what open() wants —
    // it already searches for a plain phrase — so hand them over unwrapped.
    final spoken = uri.queryParameters['q'];
    if (spoken != null && spoken.trim().isNotEmpty) return spoken.trim();
    if (uri.scheme == 'mehfil') {
      // mehfil://open?list=…  /  mehfil://open?v=…  → hand over just the query.
      if (uri.query.isNotEmpty) return 'https://x/?${uri.query}';
      return uri.path.replaceFirst('/', '');
    }
    return uri.toString();
  }

  void dispose() => _sub?.cancel();
}
