/// Build-time configuration.
///
/// The backend base URL is the deployed website; overridable at build with
/// `--dart-define=BACKEND_URL=…` so a fork can point at its own deployment.
class AppConfig {
  static const String backendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'https://mehfil-mu.vercel.app',
  );
}
