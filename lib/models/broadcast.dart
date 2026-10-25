/// ONE MESSAGE SENT TO EVERYONE WITH MEHFIL, as this app receives it.
///
/// The website composes it and the server sends it to the `all` topic; this is
/// the other end — what arrives in the `data` block of an FCM message, and
/// what the app is allowed to do with it.
///
/// EVERYTHING HERE IS UNTRUSTED. It is written by an admin, but it arrives
/// over the network as a map of strings, so a link that is not `https://`, a
/// title that is a paragraph, or a field that is missing entirely all have to
/// be handled without the app misbehaving. Anything that fails simply is not
/// used: a bad link means a message with no button, not a crash.
///
/// Pure — no Firebase, no widgets — so it is testable. The twin on the website
/// is lib/broadcast.ts; change one, change the other.
library;

const int kMaxBroadcastTitle = 80;
const int kMaxBroadcastBody = 240;
const int kMaxBroadcastUrl = 500;

enum BroadcastMedia { image, video }

class Broadcast {
  const Broadcast({
    required this.id,
    required this.title,
    required this.body,
    this.imageUrl = '',
    this.mediaUrl = '',
    this.mediaKind = BroadcastMedia.image,
    this.link = '',
  });

  /// The sender's id for this message, so the same one arriving twice (a tap
  /// AND a foreground delivery) is only shown once.
  final String id;
  final String title;
  final String body;

  /// The still shown inside the notification itself.
  final String imageUrl;

  /// What the message screen shows — may be a video, which a notification
  /// cannot play.
  final String mediaUrl;
  final BroadcastMedia mediaKind;

  /// Where a tap goes. Empty means "open the app and show the message".
  final String link;

  bool get hasMedia => mediaUrl.isNotEmpty || imageUrl.isNotEmpty;

  /// The picture or clip the message screen should draw, whichever was given.
  String get screenMedia => mediaUrl.isNotEmpty ? mediaUrl : imageUrl;

  /// Read an FCM `data` map. Returns null when there is nothing to show —
  /// every other message the app receives (a future silent one, say) goes
  /// through here too, and "not a broadcast" must be a quiet no.
  static Broadcast? parse(Map<String, dynamic> data) {
    if (data['kind'] != 'broadcast') return null;
    final title = _text(data['title'], kMaxBroadcastTitle);
    if (title.isEmpty) return null;
    final media = safeBroadcastUrl(data['mediaUrl']);
    return Broadcast(
      id: _text(data['id'], 64),
      title: title,
      body: _text(data['body'], kMaxBroadcastBody),
      imageUrl: safeBroadcastUrl(data['imageUrl']),
      mediaUrl: media,
      // The sender's word is taken when it is one of ours, and worked out
      // from the name when it is missing — an older sender, or a hand-made
      // message.
      mediaKind: data['mediaKind'] == 'video'
          ? BroadcastMedia.video
          : (data['mediaKind'] == 'image'
              ? BroadcastMedia.image
              : broadcastMediaKind(media)),
      link: safeBroadcastUrl(data['link']),
    );
  }

  Map<String, Object?> toMap() => {
        'kind': 'broadcast',
        'id': id,
        'title': title,
        'body': body,
        'imageUrl': imageUrl,
        'mediaUrl': mediaUrl,
        'mediaKind': mediaKind.name,
        'link': link,
      };
}

String _text(Object? raw, int max) {
  final s = raw is String ? raw.trim() : '';
  return s.length > max ? s.substring(0, max) : s;
}

/// An https URL, or ''. `javascript:`, `data:` and `intent:` are refused
/// rather than escaped — the same rule as an ad's link, for the same reason.
String safeBroadcastUrl(Object? raw) {
  final s = raw is String ? raw.trim() : '';
  if (s.isEmpty || s.length > kMaxBroadcastUrl) return '';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    return '';
  }
  return uri.toString();
}

/// A video by its extension, so the message screen knows what to draw.
BroadcastMedia broadcastMediaKind(String url) {
  final path = url.split('?').first.toLowerCase();
  const videos = ['.mp4', '.webm', '.mov', '.m4v'];
  return videos.any(path.endsWith) ? BroadcastMedia.video : BroadcastMedia.image;
}
