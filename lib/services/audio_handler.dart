import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'resolver.dart';

/// The playback engine, running behind a foreground service + MediaSession.
///
/// THIS is what the website could never have: because playback lives in an OS
/// media service driving a real audio stream, the phone keeps it going with the
/// screen off, and the lock screen / notification / Bluetooth / Android Auto
/// controls all work — like Spotify, and unlike any web page playing YouTube's
/// embed.
///
/// The queue is ours (like the website's "virtual" mode): each track is
/// resolved to an audio URL only when it is about to play, so an imported list
/// of a thousand song names costs nothing until you reach each one.
class MehfilAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  MehfilAudioHandler() {
    _player.playbackEventStream.listen(_broadcastState, onError: (_) {});

    // Advance the queue ourselves when a track ends — we own the order, so
    // just_audio plays one source at a time and we decide what comes next.
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) skipToNext();
    });

    // Keep position fresh in the notification/lock screen even mid-track.
    _player.positionStream.listen((_) => _broadcastState(_player.playbackEvent));
  }

  final AudioPlayer _player = AudioPlayer();
  final Resolver _resolver = Resolver();

  final List<Track> _queue = [];
  int _index = 0;
  /// Guards against a slow resolve for track A winning after the user has
  /// already skipped to track B.
  int _loadToken = 0;

  List<Track> get tracks => List.unmodifiable(_queue);
  int get currentIndex => _index;
  Track? get current => _index >= 0 && _index < _queue.length ? _queue[_index] : null;
  AudioPlayer get player => _player;

  /// Replace the whole queue and start at [startIndex].
  Future<void> setQueue(List<Track> tracks, {int startIndex = 0}) async {
    _queue
      ..clear()
      ..addAll(tracks);
    _publishQueue();
    await playAt(startIndex);
  }

  /// Add to the end without disturbing what is playing.
  void addAll(List<Track> tracks) {
    _queue.addAll(tracks);
    _publishQueue();
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _index = index;
    final token = ++_loadToken;
    final track = _queue[index];

    _setMediaItem(track, buffering: true);

    final videoId = await _resolver.ensureVideoId(track);
    if (token != _loadToken) return; // user moved on while we searched
    final url = videoId == null ? null : await _resolver.audioUrl(videoId);
    if (token != _loadToken) return;

    if (url == null) {
      track.missing = true;
      _publishQueue();
      // Nothing to play here — move on, unless the whole list is unplayable.
      if (_queue.any((t) => !t.missing)) {
        await skipToNext();
      }
      return;
    }

    _setMediaItem(track, buffering: false);
    try {
      await _player.setUrl(url);
      await _player.play();
    } catch (_) {
      track.missing = true;
      await skipToNext();
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    if (_queue.isEmpty) return;
    final next = _nextPlayable(forward: true);
    if (next != null) await playAt(next);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queue.isEmpty) return;
    // Restart the track if we're more than 3s in — the universal behaviour.
    if (_player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final prev = _nextPlayable(forward: false);
    if (prev != null) await playAt(prev);
  }

  @override
  Future<void> skipToQueueItem(int index) => playAt(index);

  int? _nextPlayable({required bool forward}) {
    final step = forward ? 1 : -1;
    for (var i = _index + step; i >= 0 && i < _queue.length; i += step) {
      if (!_queue[i].missing) return i;
    }
    // Loop the list, like the website's repeat-all default.
    if (forward) {
      for (var i = 0; i < _index; i++) {
        if (!_queue[i].missing) return i;
      }
    }
    return null;
  }

  void _setMediaItem(Track track, {required bool buffering}) {
    mediaItem.add(MediaItem(
      id: track.videoId ?? track.searchQuery,
      title: track.title,
      artist: track.artist ?? 'Mehfil',
      artUri: track.thumbnail.isNotEmpty ? Uri.parse(track.thumbnail) : null,
      duration: _player.duration,
    ));
  }

  void _publishQueue() {
    queue.add(_queue
        .map((t) => MediaItem(
              id: t.videoId ?? t.searchQuery,
              title: t.title,
              artist: t.artist ?? 'Mehfil',
              artUri: t.thumbnail.isNotEmpty ? Uri.parse(t.thumbnail) : null,
            ))
        .toList());
  }

  /// Mirror just_audio's state into the MediaSession so the lock screen,
  /// notification and remote controls stay correct.
  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: switch (_player.processingState) {
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _index,
    ));
  }

  Future<void> disposeHandler() async {
    await _player.dispose();
    _resolver.dispose();
  }
}
