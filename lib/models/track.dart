/// One entry in the queue.
///
/// A track knows its display fields and, once resolved, the YouTube video it
/// maps to. Imported tracks (from a Spotify/Apple/… list) arrive with only a
/// title+artist and are matched to a [videoId] on demand as the queue reaches
/// them — the same lazy model the website uses.
class Track {
  Track({
    this.videoId,
    required this.title,
    this.artist,
    this.artUrl,
    this.query,
    this.missing = false,
  });

  /// The YouTube video id, once known. Null for an unresolved import entry.
  String? videoId;

  final String title;
  final String? artist;

  /// Cover art URL. Falls back to the video thumbnail when null.
  String? artUrl;

  /// What to search for when [videoId] is null (artist + title).
  final String? query;

  /// Nothing playable was found for this track; the queue skips it.
  bool missing;

  String get searchQuery =>
      query ?? [artist, title].where((s) => s != null && s.isNotEmpty).join(' ');

  String get thumbnail =>
      artUrl ??
      (videoId != null ? 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg' : '');

  Map<String, dynamic> toJson() => {
        'videoId': videoId,
        'title': title,
        'artist': artist,
        'artUrl': artUrl,
        'query': query,
        'missing': missing,
      };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        videoId: j['videoId'] as String?,
        title: (j['title'] as String?) ?? 'Unknown',
        artist: j['artist'] as String?,
        artUrl: j['artUrl'] as String?,
        query: j['query'] as String?,
        missing: (j['missing'] as bool?) ?? false,
      );
}
