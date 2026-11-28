/// Build-time configuration.
///
/// The backend base URL is the deployed website; overridable at build with
/// `--dart-define=BACKEND_URL=…` so a fork can point at its own deployment.
class AppConfig {
  static const String backendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'https://mehfilmusic.vercel.app',
  );

  /// Every host our own website answers on. The app is a verified link handler
  /// for all of them, so a link to any of them is OURS — opened in the app, never
  /// bounced to a browser and back.
  static const Set<String> ownHosts = {
    'mehfilmusic.vercel.app',
    'mehfil-mu.vercel.app',
  };

  /// Whether [host] is one of ours (the configured backend, or a known twin).
  static bool isOwnHost(String? host) {
    final h = (host ?? '').toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    if (h.isEmpty) return false;
    return h == (Uri.tryParse(backendUrl)?.host ?? '').toLowerCase() ||
        ownHosts.contains(h);
  }

  /// Shared key proving a backend call came from the real app, sent as the
  /// `X-Mehfil-Key` header. Set at build with `--dart-define=MEHFIL_API_KEY=…`
  /// to match the backend's `APP_API_KEY`. Empty (the default) sends no header,
  /// which is fine while the backend's origin lock is off.
  static const String apiKey = String.fromEnvironment('MEHFIL_API_KEY');
}
