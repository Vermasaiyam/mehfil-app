import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mehfil_app/services/crash_triage.dart';

/// The rule that decides whether a zone error is filed as a crash.
///
/// Wrong in either direction is expensive and silent: too eager and real
/// crashes are dropped on the floor; too shy and crash-free-users means
/// nothing because the dashboard is full of a phone being on a train.
void main() {
  group('playback weather is not a crash', () {
    test('just_audio\'s supersede signal is not reported at all', () {
      // Thrown by just_audio itself in checkInterruption when a load is
      // replaced — i.e. every time someone taps Next quickly. Matching on the
      // CODE, because the message is prose and may be reworded.
      expect(
        triageZoneError(
            PlatformException(code: 'abort', message: 'Loading interrupted')),
        CrashReport.ignore,
      );
      expect(
        triageZoneError(PlatformException(code: 'abort')),
        CrashReport.ignore,
        reason: 'the message is not part of the contract',
      );
    });

    test('a native player left behind is a failed song, not a crash', () {
      expect(
        triageZoneError(PlatformException(
            code: 'Platform player befd63ad-76b2-40d6-bceb-a701e8859115 already exists')),
        CrashReport.nonFatal,
      );
      // An unrecognised platform error is still filed as a crash.
      expect(
        triageZoneError(PlatformException(code: 'something new')),
        CrashReport.fatal,
      );
    });

    test('a truncated range is real but not fatal', () {
      // Verbatim from a report: a googlevideo range that ended short of the
      // length it promised. The player already skips or falls back.
      expect(
        triageZoneError(const HttpException(
            'No content even though contentLength was specified to be greater '
            'than 0: 1576316.')),
        CrashReport.nonFatal,
      );
    });

    test('the usual network failures are non-fatal', () {
      expect(triageZoneError(const SocketException('Connection reset')),
          CrashReport.nonFatal);
      expect(triageZoneError(TimeoutException('progressive read stalled')),
          CrashReport.nonFatal);
      expect(triageZoneError(http.ClientException('Connection closed')),
          CrashReport.nonFatal);
      expect(triageZoneError(const HandshakeException('bad certificate')),
          CrashReport.nonFatal);
    });
  });

  group('everything else is still a crash', () {
    test('a platform exception that is NOT an abort stays fatal', () {
      // A real failure from the platform side must not ride out on the
      // just_audio exemption.
      expect(
        triageZoneError(
            PlatformException(code: 'error', message: 'Source error')),
        CrashReport.fatal,
      );
    });

    test('ordinary programming errors stay fatal', () {
      expect(triageZoneError(StateError('bad state')), CrashReport.fatal);
      expect(triageZoneError(ArgumentError('null')), CrashReport.fatal);
      expect(triageZoneError(Exception('something else')), CrashReport.fatal);
    });

    test('a null-check failure — the shape of a real bug — stays fatal', () {
      Object? caught;
      try {
        // ignore: null_check_on_nullable_type_parameter
        final String? nothing = null;
        nothing!.length;
      } catch (e) {
        caught = e;
      }
      expect(triageZoneError(caught!), CrashReport.fatal);
    });
  });

  group("just_audio's loopback proxy", () {
    // The real frame, from Crashlytics: a fatal null-check in build 1.4.7+32
    // while a YouTube-backed track was playing in the background.
    final proxyStack = StackTrace.fromString(
        '#0      _ProxyHttpServer.start.<anonymous closure> '
        '(package:just_audio/just_audio.dart:2158:44)\n'
        '#1      _RootZone.runUnaryGuarded (dart:async/zone.dart:1594:10)');

    test('an unregistered proxy path is weather, not a crash', () {
      expect(triageZoneError(TypeError(), proxyStack), CrashReport.nonFatal);
    });

    test('a connection dropped mid-fetch is weather too', () {
      // The other throw out of the same server: the player abandoned the
      // stream while the handler was still reading from googlevideo.
      expect(
        triageZoneError(
          StateError('Bad state: Cannot add event after closing'),
          StackTrace.fromString('#0      _HttpClientRequest.close (dart:_http)\n'
              '#1      _proxyHandlerForUri.handler '
              '(package:just_audio/just_audio.dart:3371:48)'),
        ),
        CrashReport.nonFatal,
      );
    });

    test('a null-check anywhere else still stays fatal', () {
      expect(
        triageZoneError(
            TypeError(),
            StackTrace.fromString('#0      SomeScreen.build '
                '(package:mehfil_app/screens/home.dart:42:7)')),
        CrashReport.fatal,
      );
      // No stack at all must not be read as a match.
      expect(triageZoneError(TypeError()), CrashReport.fatal);
    });
  });

  group("a transaction the plugin completed twice", () {
    final txStack = StackTrace.fromString(
        '#0      _Completer.completeError (dart:async/future_impl.dart:49:31)\n'
        '#1      MethodChannelFirebaseFirestore.runTransaction.<anonymous closure> '
        '(package:cloud_firestore_platform_interface/src/method_channel/'
        'method_channel_firestore.dart:290:19)');

    test('is the network going away, not a crash', () {
      expect(
        triageZoneError(StateError('Bad state: Future already completed'), txStack),
        CrashReport.nonFatal,
      );
    });

    test('the same message from our own code stays fatal', () {
      expect(
        triageZoneError(
          StateError('Bad state: Future already completed'),
          StackTrace.fromString('#0      SyncService.push '
              '(package:mehfil_app/services/sync_service.dart:42:7)'),
        ),
        CrashReport.fatal,
      );
      expect(
        triageZoneError(StateError('Bad state: Future already completed')),
        CrashReport.fatal,
      );
    });
  });

  test('a file deleted under a write is weather, not a crash', () {
    expect(
      triageZoneError(const PathNotFoundException(
          '/data/user/0/ai.mehfil.mehfil_app/files/mehfil_audio/pre.8d23ae75.part',
          OSError('No such file or directory', 2))),
      CrashReport.nonFatal,
    );
    // The general case too: anything the listener or the system can clear.
    expect(
      triageZoneError(const FileSystemException('Cannot open', '/tmp/x')),
      CrashReport.nonFatal,
    );
  });

  test('an audio effect the device refuses is not a crash', () {
    expect(
      triageZoneError(PlatformException(
          code: 'error',
          message: 'AudioEffect: set/get parameter error',
          details: null)),
      CrashReport.nonFatal,
    );
    // An unrecognised platform error still is one.
    expect(
      triageZoneError(PlatformException(code: 'error', message: 'something new')),
      CrashReport.fatal,
    );
  });

  test('an image stream disposed mid-read is weather, not a crash', () {
    expect(
      triageZoneError(StateError(
          'Bad state: Stream has been disposed. An ImageStream is considered '
          'disposed once at least one listener has been added…')),
      CrashReport.nonFatal,
    );
    // Any other StateError is still a programming error and stays fatal.
    expect(triageZoneError(StateError('No element')), CrashReport.fatal);
  });
}
