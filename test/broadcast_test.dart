import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/broadcast.dart';

/// What the app is allowed to do with a message sent to everyone.
///
/// The fields arrive over the network, written by an admin but readable by
/// nobody here — so the rules worth pinning are the ones that stop a bad one
/// doing harm: a link that is not https, text that is a paragraph, a message
/// that is not a broadcast at all. The website's twin is lib/broadcast.test.mts
/// and the two must agree.
void main() {
  group('a message from Mehfil', () {
    test('needs to say it is one, and needs words', () {
      expect(Broadcast.parse({'title': 'Hello'}), isNull,
          reason: 'any other push must not be drawn as a message');
      expect(Broadcast.parse({'kind': 'broadcast', 'body': 'x'}), isNull);
      expect(Broadcast.parse({'kind': 'broadcast', 'title': 'Hello'})?.title,
          'Hello');
    });

    test('long text is cut, not refused', () {
      final b = Broadcast.parse({
        'kind': 'broadcast',
        'title': 'x' * 200,
        'body': 'y' * 900,
      })!;
      expect(b.title.length, kMaxBroadcastTitle);
      expect(b.body.length, kMaxBroadcastBody);
    });

    test('only https links survive', () {
      expect(safeBroadcastUrl('https://mehfilmusic.vercel.app/x'),
          'https://mehfilmusic.vercel.app/x');
      expect(safeBroadcastUrl('http://mehfilmusic.vercel.app'), '');
      expect(safeBroadcastUrl('javascript:alert(1)'), '');
      expect(safeBroadcastUrl('data:text/html;base64,AAAA'), '');
      expect(safeBroadcastUrl('intent://x'), '');
      expect(safeBroadcastUrl(''), '');
      expect(safeBroadcastUrl('https://x.test/${'a' * 600}'), '',
          reason: 'an absurdly long link is a mistake, not a destination');
      // A message with a bad link still opens — it just goes nowhere.
      final b = Broadcast.parse({
        'kind': 'broadcast',
        'title': 'Hi',
        'link': 'javascript:alert(1)',
      })!;
      expect(b.link, '');
    });

    test('a video is told from a picture by its name', () {
      expect(broadcastMediaKind('https://x.test/a.mp4'), BroadcastMedia.video);
      expect(broadcastMediaKind('https://x.test/a.WEBM?v=2'), BroadcastMedia.video);
      expect(broadcastMediaKind('https://x.test/a.jpg'), BroadcastMedia.image);
      expect(broadcastMediaKind(''), BroadcastMedia.image);
      // The sender's own word wins when it is one of ours…
      expect(
          Broadcast.parse({
            'kind': 'broadcast',
            'title': 'Hi',
            'mediaUrl': 'https://x.test/clip',
            'mediaKind': 'video',
          })!.mediaKind,
          BroadcastMedia.video);
      // …and the name decides when it is missing.
      expect(
          Broadcast.parse({
            'kind': 'broadcast',
            'title': 'Hi',
            'mediaUrl': 'https://x.test/clip.mov',
          })!.mediaKind,
          BroadcastMedia.video);
    });

    test('the message screen shows the clip when there is one, else the still',
        () {
      const still = 'https://x.test/a.jpg';
      const clip = 'https://x.test/b.mp4';
      final both = Broadcast.parse({
        'kind': 'broadcast',
        'title': 'Hi',
        'imageUrl': still,
        'mediaUrl': clip,
      })!;
      expect(both.screenMedia, clip);
      expect(both.hasMedia, isTrue);
      final neither =
          Broadcast.parse({'kind': 'broadcast', 'title': 'Hi'})!;
      expect(neither.hasMedia, isFalse);
      expect(neither.screenMedia, '');
    });
  });
}
