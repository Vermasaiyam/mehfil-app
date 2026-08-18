import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'audio_cache.dart';
import 'resolver.dart';

/// off → play to the end and stop · all → loop the list · one → repeat the song.
/// Matches the website's cycle (off → all → one).
enum RepeatMode { off, all, one }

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
      if (state != ProcessingState.completed) return;
      if (videoMode) return; // Theater's video drives advancement, not audio.
      if (repeat == RepeatMode.one) {
        _player.seek(Duration.zero);
        _player.play();
        return;
      }
      // A "completion" with nothing actually played is a stream that failed to
      // load (a bad/blocked URL) — count it, and stop the cascade if a whole run
      // of tracks is failing, instead of racing through the queue in silence.
      final reallyPlayed =
          _player.duration != null || _player.position > const Duration(seconds: 2);
      if (!reallyPlayed && _bumpFail()) return;
      _advance();
    });

    // Keep position fresh in the notification/lock screen even mid-track. A
    // couple of seconds of real playback clears the failure streak.
    _player.positionStream.listen((pos) {
      if (pos > const Duration(seconds: 2)) _fails = 0;
      _broadcastState(_player.playbackEvent);
    });
  }

  final AudioPlayer _player = AudioPlayer();
  final Resolver _resolver = Resolver();
  final AudioCache audioCache = AudioCache();

  /// Set by [main] from the connectivity service. Offline, playback only uses
  /// what's already cached — nothing is resolved or streamed.
  bool Function() isOnline = () => true;

  /// Raised when an offline track cannot play because it isn't cached, so the UI
  /// can say so once rather than silently skipping everything.
  void Function()? onOfflineMiss;

  /// Called when a list plays to its end with repeat off — the controller uses
  /// it to roll on into the next saved playlist. Null → just stop at the end.
  Future<void> Function()? onQueueEnd;

  /// Raised when several songs in a row fail to play (YouTube blocking a stream,
  /// a network wall) — so the UI can say so once instead of the queue racing
  /// through everything in silence.
  void Function()? onPlaybackTrouble;

  /// Consecutive songs that failed to play; cleared by any real playback.
  int _fails = 0;

  /// Count a failed track. Returns true once too many have failed in a row, at
  /// which point playback stops and [onPlaybackTrouble] fires.
  bool _bumpFail() {
    if (++_fails >= 4) {
      _fails = 0;
      _player.pause();
      onPlaybackTrouble?.call();
      return true;
    }
    return false;
  }

  final List<Track> _queue = [];
  int _index = 0;
  /// Guards against a slow resolve for track A winning after the user has
  /// already skipped to track B.
  int _loadToken = 0;

  // Default off, so a finished list rolls on into the next saved playlist
  // (all → loop this one · one → repeat the song) — the home-tab flow.
  RepeatMode repeat = RepeatMode.off;
  bool shuffle = false;
  final _rng = Random();

  /// While Theater is open the video carries the sound, so the audio player is
  /// cued and seeked but never told to play, and it does not auto-advance. On
  /// leaving Theater the controller resumes it at the video's position.
  bool videoMode = false;

  void setRepeat(RepeatMode mode) => repeat = mode;
  void setShuffle(bool on) => shuffle = on;
  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);
  double get speed => _player.speed;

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

  /// Reorder the queue, keeping the currently-playing track current.
  void moveTrack(int from, int to) {
    if (from < 0 || from >= _queue.length || to < 0 || to >= _queue.length) return;
    final moved = _queue.removeAt(from);
    _queue.insert(to, moved);
    // Follow the current track to its new position so nothing restarts.
    if (from == _index) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index -= 1;
    } else if (from > _index && to <= _index) {
      _index += 1;
    }
    _publishQueue();
  }

  /// Restore a saved queue at [index]/[position] WITHOUT playing — a cold start
  /// has no user gesture yet, so the track is loaded and seeked, and the first
  /// tap on Play resumes it exactly where it stopped.
  Future<void> restore(List<Track> tracks, int index, Duration position) async {
    if (tracks.isEmpty) return;
    _queue
      ..clear()
      ..addAll(tracks);
    _index = index.clamp(0, tracks.length - 1);
    _publishQueue();

    final token = ++_loadToken;
    final track = _queue[_index];
    _setMediaItem(track, buffering: true);

    final online = isOnline();
    var videoId = track.videoId;
    if (videoId == null && online) videoId = await _resolver.ensureVideoId(track);
    if (token != _loadToken || videoId == null) return;
    final file = await audioCache.fileFor(videoId);
    _setMediaItem(track, buffering: false);
    try {
      if (!online) {
        if (await audioCache.isCached(videoId) && await file.exists()) {
          await _player.setFilePath(file.path);
        } else {
          return; // nothing cached to resume; the transport still works
        }
      } else {
        final url = await _resolver.audioUrl(videoId);
        if (token != _loadToken || url == null) return;
        final source = LockCachingAudioSource(Uri.parse(url), cacheFile: file);
        _markWhenDownloaded(source, videoId);
        await _player.setAudioSource(source);
      }
      if (position > Duration.zero) await _player.seek(position);
    } catch (_) {
      /* leave it cued; the transport still works */
    }
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _index = index;
    final token = ++_loadToken;
    final track = _queue[index];

    _setMediaItem(track, buffering: true);

    final online = isOnline();
    // A videoId is needed. Matching an imported song needs a search (network),
    // so offline we can only use one we already know.
    var videoId = track.videoId;
    if (videoId == null && online) videoId = await _resolver.ensureVideoId(track);
    if (token != _loadToken) return; // user moved on while we searched

    if (videoId == null) return _skipUnplayable(track);
    final file = await audioCache.fileFor(videoId);

    // ── Offline: only what's already cached can play ──
    if (!online) {
      if (await audioCache.isCached(videoId) && await file.exists()) {
        _setMediaItem(track, buffering: false);
        try {
          await _player.setFilePath(file.path);
          if (!videoMode) await _player.play();
        } catch (_) {
          return _skipUnplayable(track);
        }
      } else {
        onOfflineMiss?.call();
        return _skipUnplayable(track);
      }
      return;
    }

    // ── Online: stream, and cache to disk as it plays for next time offline ──
    final url = await _resolver.audioUrl(videoId);
    if (token != _loadToken) return;
    if (url == null) return _skipUnplayable(track);

    _setMediaItem(track, buffering: false);
    try {
      final source = LockCachingAudioSource(Uri.parse(url), cacheFile: file);
      _markWhenDownloaded(source, videoId);
      await _player.setAudioSource(source);
      // In Theater the video plays the sound; the audio is only cued so leaving
      // Theater can resume it instantly at the right spot.
      if (!videoMode) await _player.play();
    } catch (_) {
      _skipUnplayable(track);
    }
  }

  /// Mark a song fully cached once its download finishes, so it's offered
  /// offline. The subscription cancels itself on completion.
  void _markWhenDownloaded(LockCachingAudioSource source, String videoId) {
    StreamSubscription<double>? sub;
    sub = source.downloadProgressStream.listen((p) {
      if (p >= 1.0) {
        audioCache.markCached(videoId);
        sub?.cancel();
      }
    }, onError: (_) => sub?.cancel());
  }

  /// Skip a track that can't play, unless the whole list is unplayable or too
  /// many have failed in a row (then stop and let the UI say so).
  void _skipUnplayable(Track track) {
    track.missing = true;
    _publishQueue();
    if (_bumpFail()) return;
    if (_queue.any((t) => !t.missing)) skipToNext();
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

  /// Swiping the app out of the recents list stops playback and clears the
  /// notification — "remove from history = music stops", like most players.
  /// (Background playback still works while the app is merely backgrounded;
  /// this only fires on an explicit task removal.)
  @override
  Future<void> onTaskRemoved() async {
    await stop();
    await super.onTaskRemoved();
  }

  @override
  Future<void> skipToNext() => _advance();

  /// The natural end-of-track / Next step: honours shuffle and repeat, and
  /// stops at the end when repeat is off.
  Future<void> _advance() async {
    if (_queue.isEmpty) return;
    if (shuffle) {
      final pick = _randomPlayable();
      if (pick != null) await playAt(pick);
      return;
    }
    final next = _nextPlayable(forward: true, loop: repeat == RepeatMode.all);
    if (next != null) {
      await playAt(next);
    } else if (onQueueEnd != null) {
      // End of the list, repeat off — hand off to the library chain.
      await onQueueEnd!();
    } else {
      await _player.pause();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queue.isEmpty) return;
    // Restart the track if we're more than 3s in — the universal behaviour.
    if (_player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final prev = shuffle
        ? _randomPlayable()
        : _nextPlayable(forward: false, loop: repeat == RepeatMode.all);
    if (prev != null) await playAt(prev);
  }

  @override
  Future<void> skipToQueueItem(int index) => playAt(index);

  int? _nextPlayable({required bool forward, required bool loop}) {
    final step = forward ? 1 : -1;
    for (var i = _index + step; i >= 0 && i < _queue.length; i += step) {
      if (!_queue[i].missing) return i;
    }
    if (!loop) return null;
    // Wrap around.
    if (forward) {
      for (var i = 0; i < _index; i++) {
        if (!_queue[i].missing) return i;
      }
    } else {
      for (var i = _queue.length - 1; i > _index; i--) {
        if (!_queue[i].missing) return i;
      }
    }
    return null;
  }

  int? _randomPlayable() {
    final choices = [
      for (var i = 0; i < _queue.length; i++)
        if (i != _index && !_queue[i].missing) i,
    ];
    if (choices.isEmpty) return null;
    return choices[_rng.nextInt(choices.length)];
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
