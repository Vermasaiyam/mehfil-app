import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/play_log.dart';
import 'package:mehfil_app/services/taste_profile.dart';

const int _now = 1700000000000;
const int _day = 86400000;

/// A play [ageDays] old. [heard]/[length] in seconds; null heard = an event
/// from before the app measured listening.
PlayEvent play(String artist,
        {String title = 'song', int ageDays = 0, int? heard, int length = 200}) =>
    PlayEvent(
      _now - ageDays * _day,
      '$artist-$title',
      title,
      artist,
      heardMs: heard == null ? null : heard * 1000,
      lengthMs: heard == null ? null : length * 1000,
    );

void main() {
  group('a listen and a skip are not the same thing', () {
    test('playing a song through is positive, walking out is negative', () {
      final p = buildTasteProfile([play('Arijit', heard: 180)], nowMs: _now);
      expect(p.scoreFor('Arijit'), greaterThan(0));

      final q = buildTasteProfile([play('Badshah', heard: 4)], nowMs: _now);
      expect(q.scoreFor('Badshah'), lessThan(0));
    });

    test('half a minute counts, even in a long song', () {
      expect(play('A', heard: 31, length: 600).listened, isTrue);
      expect(play('A', heard: 25, length: 600).listened, isFalse);
    });

    test('half the song counts, even in a short one', () {
      expect(play('A', heard: 16, length: 30).listened, isTrue);
    });

    test('a play from before this existed still counts, just less', () {
      final old = buildTasteProfile([play('A')], nowMs: _now);
      final heard = buildTasteProfile([play('A', heard: 180)], nowMs: _now);
      expect(old.scoreFor('A'), greaterThan(0));
      expect(old.scoreFor('A'), lessThan(heard.scoreFor('A')));
    });

    test('one bad tap cannot outweigh a week of listening', () {
      final events = [
        for (var i = 0; i < 7; i++) play('Arijit', title: 's$i', ageDays: i, heard: 200),
        play('Arijit', title: 'bad', heard: 3),
      ];
      expect(buildTasteProfile(events, nowMs: _now).scoreFor('Arijit'),
          greaterThan(0));
      expect(buildTasteProfile(events, nowMs: _now).isCooled('Arijit'), isFalse);
    });
  });

  group('what gets held back', () {
    test('an artist skipped again and again stops being seeded', () {
      final events = [
        for (var i = 0; i < 4; i++)
          play('Noise', title: 'n$i', ageDays: i, heard: 3),
      ];
      final p = buildTasteProfile(events, nowMs: _now);
      expect(p.isCooled('Noise'), isTrue);
      expect(p.topArtists(), isNot(contains('Noise')));
    });

    test('three skips with real listens between them is not a verdict', () {
      final events = [
        for (var i = 0; i < 3; i++) play('Mix', title: 'x$i', heard: 3),
        for (var i = 0; i < 6; i++)
          play('Mix', title: 'y$i', ageDays: i, heard: 200),
      ];
      expect(buildTasteProfile(events, nowMs: _now).isCooled('Mix'), isFalse);
    });

    test('a skipped song is remembered by name', () {
      final p = buildTasteProfile([play('A', title: 'Thump', heard: 2)],
          nowMs: _now);
      expect(p.skippedSongs, contains('thump'));
    });

    test('a song sat through once is never a skipped song again', () {
      final p = buildTasteProfile([
        play('A', title: 'Kesariya', heard: 2),
        play('A', title: 'Kesariya', heard: 200),
      ], nowMs: _now);
      expect(p.skippedSongs, isEmpty);
    });

    test('a liked song is never a skipped song', () {
      final p = buildTasteProfile(
        [play('A', title: 'Kesariya', heard: 2)],
        likedSongKeys: {'kesariya'},
        nowMs: _now,
      );
      expect(p.skippedSongs, isEmpty);
    });
  });

  group('what wins', () {
    test('this month outweighs last year', () {
      final p = buildTasteProfile([
        play('Fresh', heard: 200),
        for (var i = 0; i < 3; i++)
          play('Stale', title: 's$i', ageDays: 200, heard: 200),
      ], nowMs: _now);
      expect(p.topArtists().first, 'Fresh');
    });

    test('a like counts for more than a listen, and does not fade', () {
      final liked = buildTasteProfile(const [],
          likedArtists: const ['Shreya Ghoshal'], nowMs: _now);
      final played = buildTasteProfile([play('Shreya Ghoshal', heard: 200)],
          nowMs: _now);
      expect(liked.scoreFor('Shreya Ghoshal'),
          greaterThan(played.scoreFor('Shreya Ghoshal')));
    });

    test('a shared credit counts for both singers, not for the joined string', () {
      final p = buildTasteProfile(
          [play('Arijit Singh, Shreya Ghoshal', heard: 200)], nowMs: _now);
      expect(p.scoreFor('Arijit Singh'), greaterThan(0));
      expect(p.scoreFor('Shreya Ghoshal'), greaterThan(0));
      expect(p.artists.containsKey('Arijit Singh, Shreya Ghoshal'), isFalse);
    });

    test('a device with tomorrow\'s clock does not outrank today', () {
      final p = buildTasteProfile([
        play('Future', ageDays: -30, heard: 200),
        play('Today', heard: 200),
      ], nowMs: _now);
      expect(p.scoreFor('Future'), closeTo(p.scoreFor('Today'), 0.0001));
    });

    test('nothing listened to is an empty profile, not an opinion', () {
      final p = buildTasteProfile(const [], nowMs: _now);
      expect(p.isEmpty, isTrue);
      expect(p.topArtists(), isEmpty);
      expect(p.isCooled('anyone'), isFalse);
    });
  });
}
