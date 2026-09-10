import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// A paused/dropped song keeps its notification: only an EMPTY queue or an
/// explicit stop is reported as idle (which is what tears the notification down).
void main() {
  AudioProcessingState idle({bool loading = false, bool hasSong = true, bool stopped = false}) =>
      reportedState(ProcessingState.idle, loading: loading, hasSong: hasSong, stopped: stopped);

  test('an idle engine with a song on deck reads as paused, not idle', () {
    expect(idle(), AudioProcessingState.ready);
  });

  test('loading the next song still reads as loading', () {
    expect(idle(loading: true), AudioProcessingState.loading);
  });

  test('empty queue or explicit stop is genuinely idle', () {
    expect(idle(hasSong: false), AudioProcessingState.idle);
    expect(idle(stopped: true), AudioProcessingState.idle);
  });

  test('non-idle engine states pass straight through', () {
    expect(reportedState(ProcessingState.ready, loading: false, hasSong: true, stopped: false),
        AudioProcessingState.ready);
    expect(reportedState(ProcessingState.buffering, loading: false, hasSong: true, stopped: true),
        AudioProcessingState.buffering);
  });
}
