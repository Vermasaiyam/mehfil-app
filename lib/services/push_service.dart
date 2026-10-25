import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/broadcast.dart';
import 'firebase_service.dart';

/// MESSAGES FROM WHOEVER RUNS MEHFIL, to everyone who has it.
///
/// One topic, `all`, which the app subscribes itself to on launch — guests
/// included, because word of a new release is not an account feature. The
/// website's /admin/notify (and the app's own Notifications screen) send to
/// that topic; nothing here ever sends.
///
/// THREE WAYS A MESSAGE ARRIVES, and they really are different:
///  * **App in front** — Android draws nothing by itself, so the message is
///    handed to [current] and the UI shows a card. A system notification over
///    the app someone is looking at is noise.
///  * **App in the background or killed** — Android drew the notification from
///    the message's own `notification` block, without waking Dart. A tap
///    arrives at `onMessageOpenedApp`, or (cold launch) at `getInitialMessage`.
///
/// Both taps end in [onOpened], which main wires to the link or the message
/// screen.
///
/// FAILS SILENT: no Firebase, no permission, no network — each leaves the app
/// exactly as it is. Nothing here is on the path to playing a song.
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  /// The topic every copy of the app listens on. One name, matching the
  /// server's (`app/api/push/register/route.ts` on the website).
  static const String topic = 'all';

  /// The Android channel broadcasts are drawn on. Named in the manifest as
  /// FCM's default, and created here so it reads as "Announcements" in the
  /// phone's own notification settings instead of "Miscellaneous".
  static const String channelId = 'mehfil_broadcast';

  /// A message that arrived while the app was in front. The UI watches this
  /// and draws a card; setting it to null dismisses.
  final ValueNotifier<Broadcast?> current = ValueNotifier<Broadcast?>(null);

  /// A message whose notification was TAPPED — main opens the link or the
  /// message screen.
  void Function(Broadcast message)? onOpened;

  /// Ids already acted on this session, so one message arriving twice (a
  /// foreground delivery and then a tap) only shows once.
  final Set<String> _seen = <String>{};

  bool _started = false;

  /// Ask, subscribe, and listen. Safe to call more than once.
  Future<void> start() async {
    // Android only. On the web build this would pop the browser's permission
    // dialog the moment the page loads — the website asks properly, 45 seconds
    // in and only once — and topic subscription is not supported there anyway.
    if (_started || !FirebaseService.enabled) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _started = true;
    try {
      // Android 13+ runtime permission. The reminders ask for the same one at
      // startup, so for most people this is already answered and shows nothing.
      await FirebaseMessaging.instance.requestPermission();
      await _ensureChannel();
      await FirebaseMessaging.instance.subscribeToTopic(topic);

      FirebaseMessaging.onMessage.listen(
        (m) => _handle(m, opened: false),
        onError: (Object e) => _log('stream failed: $e'),
      );
      FirebaseMessaging.onMessageOpenedApp.listen(
        (m) => _handle(m, opened: true),
        onError: (Object e) => _log('open stream failed: $e'),
      );
      // A tap that started the app from cold.
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _handle(initial, opened: true);
    } catch (e) {
      _log('not available: $e');
    }
  }

  Future<void> _ensureChannel() async {
    try {
      // FlutterLocalNotificationsPlugin() is a singleton, so this is the same
      // plugin ReminderService already initialised; creating a channel needs
      // nothing from that setup.
      await FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(const AndroidNotificationChannel(
            channelId,
            'Announcements',
            description: 'News from Mehfil — new features, and the odd hello',
            importance: Importance.high,
          ));
    } catch (e) {
      _log('channel failed: $e'); // FCM falls back to its own channel
    }
  }

  void _handle(RemoteMessage message, {required bool opened}) {
    final b = Broadcast.parse(message.data);
    if (b == null) return;
    // The id is the sender's; a message without one (hand-made, or an older
    // sender) is told apart by its words instead, which is enough to stop the
    // same card appearing twice in a session.
    final key = b.id.isNotEmpty ? b.id : '${b.title}|${b.body}';
    if (opened) {
      // A tap is an answer, not a duplicate: act on it even if the card showed.
      _seen.add(key);
      current.value = null;
      onOpened?.call(b);
      return;
    }
    if (!_seen.add(key)) return;
    current.value = b;
  }

  /// Stop showing the card (the listener dismissed it).
  void dismiss() => current.value = null;

  void _log(String m) {
    if (kDebugMode) debugPrint('Mehfil: push $m');
  }
}
