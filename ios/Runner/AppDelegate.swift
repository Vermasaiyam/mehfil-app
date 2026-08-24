import Flutter
import Intents
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    let started = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    // The channel Siri hands a spoken phrase over on. Attached after super so
    // the Flutter view controller exists, including on a background launch.
    if let controller = window?.rootViewController as? FlutterViewController {
      MehfilVoice.attach(controller.binaryMessenger)
    }
    return started
  }

  /// Siri asking who handles an intent. Media intents are the ones iOS allows
  /// an app to answer itself, which is why Mehfil needs no Intents extension.
  override func application(
    _ application: UIApplication,
    handlerFor intent: INIntent
  ) -> Any? {
    if #available(iOS 13.0, *), intent is INPlayMediaIntent {
      return MehfilMediaIntentHandler()
    }
    return nil
  }
}
