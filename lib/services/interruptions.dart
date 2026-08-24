/// What to do when the audio session is interrupted.
///
/// Pure, so the decision can be tested without a device: the platform half is
/// a stream of (begin, type) events and this is the whole policy applied to it.
/// Kept out of [MehfilAudioHandler] because BOTH players need it — just_audio
/// for songs and the Theater's video_player for video — and they must not
/// disagree about what a phone call means.
library;

enum InterruptStep {
  nothing,

  /// Another app took the sound: stop, and remember we did.
  pause,

  /// The interruption is over and it was ours to undo: carry on.
  resume,

  /// A short sound wants to play over us (a notification): drop the volume
  /// rather than stopping, which is what a music player should do.
  duck,
  unduck,
}

/// The policy.
///
/// [transient] separates "a call is coming, you'll get it back" from "another
/// app is playing now, you won't" — resuming is only ever right for the first.
/// [wasInterrupted] is what stops us resuming something the LISTENER paused: if
/// they hit pause during the call, the call ending must not start it again.
InterruptStep interruptStep({
  required bool begin,
  required bool canDuck,
  required bool transient,
  required bool playing,
  required bool wasInterrupted,
}) {
  if (canDuck) return begin ? InterruptStep.duck : InterruptStep.unduck;
  if (begin) return playing ? InterruptStep.pause : InterruptStep.nothing;
  return transient && wasInterrupted ? InterruptStep.resume : InterruptStep.nothing;
}
