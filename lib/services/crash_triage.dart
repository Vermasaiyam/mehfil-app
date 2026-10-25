import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// WHAT A ZONE ERROR ACTUALLY MEANS, before it is filed as a crash.
///
/// `runZonedGuarded` hands us every async error nothing else caught. Reporting
/// all of them as fatal was wrong in the one way that matters: the app is still
/// running — being caught here is the definition of having survived — so a
/// stream that dropped during a song filed itself as a crash. That inflates
/// nothing useful and costs three real things: crash-free-users stops meaning
/// anything, the dashboard fills with network weather, and an actual crash is
/// buried under it.
///
/// A music player over a mobile connection produces these constantly and by
/// design. Two seen in the wild, both filed as fatal:
///
///  * `PlatformException(abort, Loading interrupted)` — just_audio throws this
///    ITSELF, on purpose, when a load is superseded (just_audio.dart's
///    `checkInterruption`). It fires every time someone taps Next before the
///    last track finished loading, and every time the app skips an unplayable
///    one. It is the library saying "that load is stale", not a failure.
///  * `PlatformException(Platform player … already exists)` — the audio engine
///    asked for a native player before the previous one had finished being
///    taken down. The song reports a failed load and the app plays on.
///  * `HttpException: No content even though contentLength was specified…` —
///    a googlevideo range that ended short. The player already recovers from
///    it: the source reports an error and the play chain skips or falls back.
///  * `Null check operator used on a null value` from just_audio's own loopback
///    proxy — a `!` on a map lookup the library never guards. See the rule.
///
/// Deliberately conservative: anything NOT recognised here stays fatal. The
/// point is to stop lying about known playback weather, not to quieten the
/// dashboard.
enum CrashReport {
  /// Not worth a report at all — normal operation, and frequent enough that
  /// recording it would drown everything else.
  ignore,

  /// Real, worth seeing a trend of, but the app did not die.
  nonFatal,

  /// Unrecognised: report it as a crash, which is what it may well be.
  fatal,
}

/// Classify an error that reached the zone handler.
///
/// [stack] is needed only where the error object alone cannot tell a library's
/// internal slip from our own bug — see the proxy-server rule below. Optional,
/// so a caller that has no stack still gets the conservative answer.
///
/// Pure, so the rule can be tested without a device or a network — see
/// test/crash_triage_test.dart.
CrashReport triageZoneError(Object error, [StackTrace? stack]) {
  /// just_audio's supersede signal. `code` rather than the message, which is
  /// prose and may be reworded; `abort` is the contract.
  if (error is PlatformException && error.code == 'abort') {
    return CrashReport.ignore;
  }

  /// The native player was still registered when just_audio went to build one
  /// again under the same id. A song switch no longer tears the player down
  /// (see AudioHandler.playAt), but a deliberate stop whose teardown the system
  /// delayed can still leave it behind. The app is running and the play chain
  /// reports the failed load — worth a trend, not a crash.
  if (error is PlatformException && error.code.contains('already exists')) {
    return CrashReport.nonFatal;
  }

  /// AN IMAGE STREAM THAT WAS DISPOSED WHILE SOMETHING WAS STILL READING IT.
  ///
  /// Flutter disposes an ImageStreamCompleter as soon as its last listener
  /// leaves; a song changing takes the artwork widget with it, and anything
  /// mid-flight on that image (reading the cover's colour, a fade still
  /// running) then touches a stream that is already gone. The picture is
  /// simply not painted. Nothing about the app has stopped.
  ///
  /// Held to the message deliberately: a StateError is otherwise a programming
  /// error and should stay fatal.
  if (error is StateError && error.message.contains('Stream has been disposed')) {
    return CrashReport.nonFatal;
  }

  /// ANYTHING THROWN INSIDE just_audio's LOOPBACK PROXY.
  ///
  /// just_audio serves anything needing custom headers (every YouTube stream
  /// here) through a local HTTP server, and that server is written as if a
  /// connection never goes away mid-request. Two of its throws arrived as
  /// crashes, from the same listeners and the same stream:
  ///
  ///     final handler = _handlerMap[uriPath]!;        // just_audio.dart:2158
  ///     final originResponse = await originRequest.close();  // …:3371
  ///
  /// The first is a bare `!` on a map lookup, so a GET whose path was never
  /// registered — a retry for a track already torn down — throws. The second
  /// is "Cannot add event after closing": the player gave up on the connection
  /// (`Connection aborted`, then `Source error`, then the next candidate) while
  /// the handler was still talking to googlevideo, and the only `catch` around
  /// it is `on HttpException`. Both are unguarded in 0.9.46 and still
  /// unguarded in 0.10.6, so there is no version to upgrade to.
  ///
  /// Both are survivable: the throw goes to the zone, the server keeps
  /// serving, and the one dead request gets no response — which is what the
  /// player had already concluded. Worth a trend, not a crash.
  ///
  /// SINCE 1.4.9 NEITHER SHOULD FIRE: the player is built with
  /// `useProxyForRequestHeaders: false` (see AudioHandler), so the headers go
  /// to ExoPlayer and that server is never started. The rule stays because a
  /// source that asks for the proxy by another route would bring both back
  /// with it, and this is cheaper than finding out from the dashboard.
  ///
  /// Matched on the FRAME, not the error type, and deliberately so: a failed
  /// null check and a bad state are each exactly the shape of a real bug and
  /// must stay fatal everywhere else. Nothing of ours runs inside those two
  /// functions, so anything thrown there is the library's own weather.
  if (stack != null &&
      (stack.toString().contains('_ProxyHttpServer') ||
          stack.toString().contains('_proxyHandlerForUri'))) {
    return CrashReport.nonFatal;
  }

  /// cloud_firestore COMPLETING THE SAME TRANSACTION TWICE.
  ///
  /// When the native side ends a transaction — its own timeout, or the network
  /// disappearing mid-flight — it completes the Dart completer with that
  /// error. The transaction handler is still awaiting its read, and when that
  /// read finally throws, the plugin reports it the only way it knows:
  ///
  ///     completer.completeError(error, stack);   // method_channel_firestore.dart:290
  ///
  /// with no `isCompleted` guard, so the second completion throws instead.
  /// The one in the wild came off a phone with no DNS at all — every host
  /// lookup in the breadcrumbs ahead of it had already failed.
  ///
  /// Nothing was lost: the write did not happen, the fingerprint stays
  /// unrecorded, and the next push does it again. Scoped to the frame because
  /// a StateError is otherwise a programming error and must stay fatal.
  if (error is StateError &&
      error.message.contains('Future already completed') &&
      stack != null &&
      stack.toString().contains('runTransaction')) {
    return CrashReport.nonFatal;
  }

  /// A FILE SOMETHING ELSE DELETED WHILE THE APP WAS WRITING IT.
  ///
  /// The offline keep streams into `<name>.part` and renames it when the last
  /// byte lands; Clear offline, the cache's own eviction and the pull-ahead
  /// sweep all delete inside that same directory, so a download that finishes
  /// a moment too late finds its file gone — `PathNotFoundException` out of
  /// `renameSync`, five of them on 1.4.8+33. The listener keeps hearing the
  /// song (the player still holds the handle); the copy nobody asked for is
  /// simply not kept.
  ///
  /// 1.5.1 handles it where it happens, so this should not fire. It stays
  /// because every path this app writes — the cache, the downloaded APK, the
  /// log — is one the system or the listener can clear underneath it, and
  /// none of those is the app breaking.
  if (error is FileSystemException) return CrashReport.nonFatal;

  /// AN AUDIO EFFECT THE DEVICE REFUSED.
  ///
  /// `AudioEffect: set/get parameter error` from `LoudnessEnhancer` killed
  /// every play on a Galaxy Tab A9 — thrown inside just_audio's own
  /// initialisation. 1.5.1 stops putting the effects in the pipeline unless
  /// the listener actually uses one; if a device then refuses one that IS
  /// wanted, the sound is unshaped and the music plays on.
  if (error is PlatformException &&
      (error.message ?? '').contains('AudioEffect')) {
    return CrashReport.nonFatal;
  }

  /// The network, in its normal state of being unreliable. None of these is a
  /// programming error and none of them stopped the app.
  ///
  /// `HttpException` covers the truncated-range case above; `ClientException`
  /// is package:http's equivalent, which is what `_ProgressiveAudioSource`
  /// speaks; `HandshakeException` is a captive portal or a broken middlebox.
  if (error is HttpException ||
      error is SocketException ||
      error is HandshakeException ||
      error is TimeoutException ||
      error is http.ClientException) {
    return CrashReport.nonFatal;
  }

  return CrashReport.fatal;
}
