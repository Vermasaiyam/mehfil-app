import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import 'device_zone.dart' show openInBrowser;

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

/// The pages of our own website the APP can actually show.
///
/// Everything else on our domain is a page that exists only on the web — the
/// download page is the one that prompted this — and a page the app has no
/// screen for belongs in a browser, not in a web view with no address bar.
/// Reported as "if the link matches the app link but the full page is not in
/// app then it should open in browser".
///
/// Deliberately a SHORT LIST rather than a guess: these three have in-app
/// equivalents and read correctly inside the app, every other path does not,
/// and a new web page should not silently start opening inside the app because
/// somebody added it to the site.
const Set<String> _inAppSitePages = {'about', 'privacy', 'terms'};

/// True when [url] is one of our pages that the app itself can show.
///
/// Only ever asked about our own host — [isOwnSitePage] has already said so.
bool isInAppSitePage(String url) {
  final path = Uri.tryParse(url)?.path.replaceAll('/', '').toLowerCase();
  return path != null && _inAppSitePages.contains(path);
}

/// THE ONE PLACE THE APP OPENS A WEB PAGE, whatever asked for it — a
/// notification, an ad, a broadcast's "Open", the About screen, the update
/// fallback. They all used to call `launchUrl` themselves and each got the
/// routing slightly wrong; this is the shared rule, so a link behaves the same
/// wherever it is tapped. Returns whether anything took it.
///
/// OUR OWN PAGE, AND ONLY OURS, NEEDS CARE. Mehfil is a VERIFIED app-link
/// handler for its domain, so asking Android to open one of our URLs launches
/// US again — the two hand it back and forth, ten intents a second, until the
/// app is killed (measured on a Redmi). `openWebsiteDownload` did exactly that.
/// So:
///  * one of the three pages the app can show ([isInAppSitePage]) → the in-app
///    view, which resolves nothing and so cannot come back;
///  * any other page of ours → [openInBrowser], which NAMES a browser package
///    so our own handler never sees the intent;
///  * somebody else's page → the browser, like every other app.
Future<bool> openLink(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return false;
  if (AppConfig.isOwnHost(uri.host)) {
    if (!isInAppSitePage(url) && await openInBrowser(url)) return true;
    try {
      return await launchUrl(uri, mode: LaunchMode.inAppWebView);
    } catch (_) {
      return false; // a page of ours that will not open is still not a crash
    }
  }

  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return true;
  } catch (_) {
    // No browser took it — fall back rather than swallow the tap.
  }
  try {
    return await launchUrl(uri, mode: LaunchMode.inAppWebView);
  } catch (_) {
    return false; // a link that will not open is a link that will not open
  }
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
    // ONLY for our own scheme: a web link that happens to carry ?q= is a link.
    final spoken = uri.scheme == 'mehfil' ? uri.queryParameters['q'] : null;
    if (spoken != null && spoken.trim().isNotEmpty) return spoken.trim();
    if (uri.scheme == 'mehfil') {
      // mehfil://spotlight → the Spotlight tab.
      if (uri.host == 'spotlight' || uri.path == '/spotlight') {
        return '${AppConfig.backendUrl}/spotlight';
      }
      // mehfil://recap, mehfil://insights … → the same page on our site.
      if (uri.host.isNotEmpty && uri.host != 'open' && uri.query.isEmpty) {
        return '${AppConfig.backendUrl}/${uri.host}';
      }
      // mehfil://open?list=…  /  mehfil://open?v=…  → hand over just the query.
      if (uri.query.isNotEmpty) return 'https://x/?${uri.query}';
      return uri.path.replaceFirst('/', '');
    }
    return uri.toString();
  }

  void dispose() => _sub?.cancel();
}
