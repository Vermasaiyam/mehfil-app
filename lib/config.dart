/// Build-time configuration.
///
/// The backend base URL is the deployed website; overridable at build with
/// `--dart-define=BACKEND_URL=…` so a fork can point at its own deployment.
class AppConfig {
  static const String backendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'https://mehfilmusic.vercel.app',
  );

  /// Shared key proving a backend call came from the real app, sent as the
  /// `X-Mehfil-Key` header. Set at build with `--dart-define=MEHFIL_API_KEY=…`
  /// to match the backend's `APP_API_KEY`. Empty (the default) sends no header,
  /// which is fine while the backend's origin lock is off.
  static const String apiKey = String.fromEnvironment('MEHFIL_API_KEY');
}
