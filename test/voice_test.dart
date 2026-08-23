import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/voice.dart';

void main() {
  group('voiceClean', () {
    test('strips the words a person says around a name', () {
      expect(voiceClean('Play my Road Trip playlist'), 'road trip');
      expect(voiceClean('the Sad Songs list'), 'sad songs');
      expect(voiceClean('Shuffle Bollywood Mix'), 'bollywood');
    });
  });

  group('matchListName', () {
    final names = ['Road Trip', 'Road Trip 2', 'Late Night', 'Liked songs'];

    test('exact name wins', () {
      expect(matchListName('Late Night', names), 2);
    });

    test('longest containing name wins', () {
      expect(matchListName('play my road trip 2 playlist', names), 1);
      expect(matchListName('road trip', names), 0);
    });

    test('a song title is not a playlist', () {
      expect(matchListName('Tum Se Hi', names), isNull);
      expect(matchListName('ab', names), isNull);
    });
  });

  group('voiceItemId', () {
    test('round-trips a list id that itself contains punctuation', () {
      const listId = 'https://open.spotify.com/playlist/x?y=1|z';
      final read = readVoiceItemId(voiceItemId(listId, 7));
      expect(read?.listId, listId);
      expect(read?.index, 7);
    });

    test('rejects anything else', () {
      expect(readVoiceItemId('mehfil:song:abc'), isNull);
      expect(readVoiceItemId('mehfil:item:|x'), isNull);
      expect(readVoiceItemId('mehfil:item:notanumber|x'), isNull);
    });
  });
}
