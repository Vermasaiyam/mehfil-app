import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// Albums and playlists out of JioSaavn's autocomplete response (the shape seen
/// live for "dhurandhar"): albums first, covers bumped to 500×500, entities
/// decoded, anything without a public URL dropped — there'd be nothing to open.
void main() {
  final body = {
    'albums': {
      'data': [
        {
          'title': 'Dhurandhar',
          'image': 'https://c.saavncdn.com/475/Dhurandhar-50x50.jpg',
          'music': 'Shashwat Sachdev',
          'url': 'https://www.jiosaavn.com/album/dhurandhar/ft4MGKjYem0_',
          'type': 'album',
        },
        {'title': 'No link', 'image': '', 'url': ''},
      ]
    },
    'playlists': {
      'data': [
        {
          'title': 'Dhurandhar Gym Mode On &amp; More',
          'image': 'https://c.saavncdn.com/editorial/Gym_150x150.jpg',
          'description': 'Saavn Editor',
          'url': 'https://www.jiosaavn.com/featured/dhurandhar-gym-mode-on/Fo3t__',
        }
      ]
    },
    'songs': {'data': []},
  };

  test('albums then playlists, decoded, hi-res, linkless dropped', () {
    final lists = JioSaavnService().parseLists(body);
    expect(lists.length, 2);
    expect(lists[0].kind, 'Album');
    expect(lists[0].title, 'Dhurandhar');
    expect(lists[0].subtitle, 'Shashwat Sachdev');
    expect(lists[0].image, 'https://c.saavncdn.com/475/Dhurandhar-500x500.jpg');
    expect(lists[0].url, startsWith('https://www.jiosaavn.com/album/'));
    expect(lists[1].kind, 'Playlist');
    expect(lists[1].title, 'Dhurandhar Gym Mode On & More');
    expect(lists[1].image, contains('500x500'));
  });

  test('garbage in, nothing out', () {
    expect(JioSaavnService().parseLists(null), isEmpty);
    expect(JioSaavnService().parseLists({'albums': 'nope'}), isEmpty);
  });

  test('fuzzy: filler words are stripped into a second query', () {
    expect(listQueries('dhurandar songs'), ['dhurandar songs', 'dhurandar']);
    expect(listQueries('Animal movie all songs'), ['Animal movie all songs', 'Animal']);
    expect(listQueries('dhurandhar'), ['dhurandhar']);
    expect(listQueries('songs'), ['songs']); // nothing left → only as typed
    expect(listQueries('  '), isEmpty);
  });

  test('merge: one entry per URL, albums before playlists, ranks kept', () {
    SaavnList l(String kind, String url) =>
        (title: url, subtitle: null, image: null, url: url, kind: kind);
    final merged = mergeLists([
      [l('Playlist', 'p1'), l('Album', 'a1')],
      [l('Album', 'a1'), l('Album', 'a2'), l('Playlist', 'p2')],
    ]);
    expect(merged.map((e) => e.url), ['a1', 'a2', 'p1', 'p2']);
  });
}
