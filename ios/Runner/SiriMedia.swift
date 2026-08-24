import Flutter
import Foundation
import Intents

/// Siri, handled inside the app — deliberately without an Intents extension.
///
/// `INPlayMediaIntent` is one of the few intents iOS lets the app itself handle
/// (`UIApplicationDelegate.application(_:handlerFor:)`): Siri launches Mehfil in
/// the background and calls straight into here. That is what makes "Hey Siri,
/// play Tum Se Hi on Mehfil" work, and it means there is no second target whose
/// copy of the search logic could drift out of step with the app's.
///
/// The phrase leaves here on the same `ai.mehfil/voice` channel Android's media
/// voice intents use, so Dart has one code path for both stores.
@available(iOS 13.0, *)
final class MehfilMediaIntentHandler: NSObject, INPlayMediaIntentHandling {

  /// Siri wants a resolved media item before it will hand the intent over.
  /// Mehfil has no local catalogue to resolve against — the search runs in the
  /// app, across the listener's own playlists and then YouTube — so the spoken
  /// phrase is echoed back as the item and resolved in full later.
  func resolveMediaItems(
    for intent: INPlayMediaIntent,
    with completion: @escaping ([INPlayMediaMediaItemResolutionResult]) -> Void
  ) {
    let phrase = MehfilVoice.phrase(from: intent)
    guard !phrase.isEmpty else {
      // A bare "play something on Mehfil": nothing to resolve, and the app will
      // resume whatever is loaded. Saying so beats making Siri ask a question.
      completion([INPlayMediaMediaItemResolutionResult.unsupported()])
      return
    }
    let item = INMediaItem(identifier: phrase, title: phrase, type: .song, artwork: nil)
    completion(INPlayMediaMediaItemResolutionResult.successes(with: [item]))
  }

  func handle(
    intent: INPlayMediaIntent,
    completion: @escaping (INPlayMediaIntentResponse) -> Void
  ) {
    MehfilVoice.deliver(MehfilVoice.phrase(from: intent))
    completion(INPlayMediaIntentResponse(code: .success, userActivity: nil))
  }
}

/// The bridge between a platform voice hand-off and Dart.
///
/// Deliberately mirrors `MainActivity`'s Android half: a phrase that arrives
/// before Dart is listening is HELD rather than pushed and lost — Siri can
/// launch the app and hand over the intent well before `main()` has run — and
/// Dart pulls it once on startup with `pending`.
enum MehfilVoice {
  private static var pending: String?
  private static var channel: FlutterMethodChannel?
  /// True once Dart has asked for `pending`, i.e. its handler is installed.
  private static var dartReady = false

  static func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "ai.mehfil/voice", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      guard call.method == "pending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      dartReady = true
      result(pending)
      pending = nil
    }
    channel = ch
  }

  static func deliver(_ phrase: String) {
    let query = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return }
    DispatchQueue.main.async {
      if dartReady, let ch = channel {
        ch.invokeMethod("play", arguments: query)
      } else {
        pending = query
      }
    }
  }

  /// What was actually asked for. Siri splits a request across the search's
  /// name / artist / album, and a request that named nothing at all ("play
  /// music on Mehfil") legitimately yields an empty string.
  @available(iOS 13.0, *)
  static func phrase(from intent: INPlayMediaIntent) -> String {
    if let search = intent.mediaSearch {
      let parts = [search.mediaName, search.artistName, search.albumName]
        .compactMap { $0 }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
      if !parts.isEmpty { return parts.joined(separator: " ") }
    }
    if let title = intent.mediaItems?.first?.title, !title.isEmpty { return title }
    return ""
  }
}
