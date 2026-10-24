import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// A video-only song has no audio stream, so the background plays the sound out
/// of its muxed (video+audio) file — pulled ahead of time by the prewarm so the
/// song starts the moment the one before it ends, instead of opening a
/// multi-megabyte video in the gap between them.
///
/// That file lives in the same directory as the cached audio, so its name is
/// the one thing that must never be confusable with a song's own.
void main() {
  test('a prewarmed muxed file can never be taken for cached audio', () {
    const id = 'dQw4w9WgXcQ';
    final key = MehfilAudioHandler.muxedKey(id);
    expect(key, isNot(id));
    // Video ids are A-Za-z0-9_- only, so a dot puts this key outside the space
    // of every id there can ever be — no song's audio can land on this file.
    expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(key), isFalse);
    expect(key.startsWith(id), isTrue); // still says which song it belongs to
  });

  test('a pulled-ahead audio file is named outside the space of video ids', () {
    // The key can be a NAME ("q:Kesariya|Arijit Singh"), whose characters a
    // filename cannot take — so the name is hashed, never the key itself.
    final named = MehfilAudioHandler.prewarmName('q:Kesariya|Arijit Singh');
    expect(named.contains(':'), isFalse);
    expect(named.contains('|'), isFalse);
    expect(named.startsWith('pre.'), isTrue);
    // Different songs, different files — or one would be played as the other.
    expect(named, isNot(MehfilAudioHandler.prewarmName('q:Chaleya|Arijit Singh')));
    // THE NAME IS A STORED CONTRACT, not an implementation detail. A song you
    // have listened to is kept under it, so it has to mean the same thing in
    // the next run of the app and in the next build — change the algorithm and
    // every kept song on every phone turns into an orphan nothing can find and
    // the sweep eventually deletes. Hence a literal, not a round trip.
    expect(named, 'pre.35d30b7f');
  });

  test('the sweep knows its own files from a song saved offline', () {
    // Everything this class pulls ahead, and nothing else: a saved song is
    // stored under its bare video id, which neither shape can ever look like.
    expect(MehfilAudioHandler.isPrewarmFile(MehfilAudioHandler.prewarmName('x')), isTrue);
    expect(MehfilAudioHandler.isPrewarmFile(MehfilAudioHandler.muxedKey('dQw4w9WgXcQ')), isTrue);
    expect(MehfilAudioHandler.isPrewarmFile('dQw4w9WgXcQ'), isFalse);
    // A video id is 11 characters of [A-Za-z0-9_-] and can legally begin with
    // the same letters as the prefix. Only the DOT puts these names outside
    // id-space — without it the sweep would delete a saved song.
    expect(MehfilAudioHandler.isPrewarmFile('pre_abc1234'), isFalse);
    expect(MehfilAudioHandler.isPrewarmFile('_pre_fix'), isFalse);
  });
}
