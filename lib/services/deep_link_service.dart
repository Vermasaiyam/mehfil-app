import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// Opens a link that launched or was sent to the app — a shared playlist/song.
///
/// The link can be the app's own web URL (`https://mehfilmusic.vercel.app/?list=…`
/// or `?v=…`), a `mehfil://` link, or any YouTube/Spotify/… URL shared to it.
/// Whatever it is, the raw string is handed to [onLink], which passes it to the
/// player's `open()` — that already knows how to parse every form.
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
