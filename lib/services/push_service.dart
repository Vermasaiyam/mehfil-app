import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/broadcast.dart';
import 'firebase_service.dart';
import 'inbox_service.dart';
import 'region.dart';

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
/// A MESSAGE THAT ARRIVED WHILE THE APP WAS AWAY.
///
/// Android drew the notification itself, from the message's own `notification`
/// block, without this running — but the shade is not storage. Swipe it away
/// and the message is gone, and these carry the offers, so it is kept here
/// too. Nothing is DRAWN from this handler: the system already drew it, and
/// drawing a second one is how an app ends up double-notifying.
///
/// Runs in an isolate of its own, started by Android. Nothing of the app is
/// alive in it — no controllers, no navigator — so it does the one thing it
/// can do from cold: initialise Firebase and write to the store.
///
/// `vm:entry-point` keeps it through tree-shaking in a release build; without
/// it the handler is compiled away and nothing is recorded.
@pragma('vm:entry-point')
Future<void> mehfilPushBackgroundHandler(RemoteMessage message) async {
  try {
    // Required of any isolate the plugin starts, even though the parse below
    // only reads the map Android already decoded.
    await Firebase.initializeApp();
  } catch (_) {
    /* no config here — the message can still be read and kept */
  }
  try {
    final b = Broadcast.parse(message.data);
    if (b != null) await InboxService.instance.add(b);
  } catch (e) {
    if (kDebugMode) debugPrint('Mehfil: push background failed: $e');
  }
}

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

  /// One notification id for every broadcast we draw ourselves: a second
  /// message replaces the first rather than stacking up a column of them.
  static const int _alertId = 7311;

  /// Ids already acted on this session, so one message arriving twice (a
  /// foreground delivery and then a tap) only shows once.
  final Set<String> _seen = <String>{};

  bool _started = false;

  /// Set by main on every `AdsService.isAdmin` change — not read from here
  /// directly, to avoid a circular import (main.dart holds the global
  /// `adsService` and already imports this file for [instance]).
  bool _admin = false;

  /// An admin's device joins `admin_alerts` (new error/review reports); anyone
  /// else's never does. Re-syncs the topic at once if this flips mid-session.
  void setAdmin(bool admin) {
    if (admin == _admin) return;
    _admin = admin;
    unawaited(syncTopics());
  }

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
      // Records anything that lands while the app is in the background or gone,
      // so the Notifications screen is not missing exactly the messages nobody
      // was there to see. Android draws those itself; this only keeps them.
      FirebaseMessaging.onBackgroundMessage(mehfilPushBackgroundHandler);
      await syncTopics();
      // Keep the audience right as things change: signing in or out, and
      // moving to another place (the region refreshes when the app returns).
      regionNotifier.addListener(() => unawaited(syncTopics()));
      try {
        FirebaseAuth.instance
            .authStateChanges()
            .listen((_) => unawaited(syncTopics()));
      } catch (_) {}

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

  static const String _topicsKey = 'mehfil.push.topics.v1';

  /// Subscribe to what describes this install — everyone, the app, signed in or
  /// not, and the place — and leave what is no longer true, so a message aimed at
  /// members, or at a city, reaches exactly them (and a traveller stops getting
  /// the old city's news). The place topics come from the backend, which names
  /// them, so the app and the website can never disagree.
  Future<void> syncTopics() async {
    if (!FirebaseService.enabled) return;
    try {
      final member = FirebaseAuth.instance.currentUser != null;
      final want = <String>{
        topic,
        'p_app',
        member ? 'u_member' : 'u_guest',
        ...?regionNotifier.value?.topics,
        if (_admin) 'admin_alerts',
      };
      final prefs = await SharedPreferences.getInstance();
      final had = (prefs.getStringList(_topicsKey) ?? const <String>[]).toSet();
      final m = FirebaseMessaging.instance;
      for (final t in want.difference(had)) {
        await m.subscribeToTopic(t);
      }
      for (final t in had.difference(want)) {
        await m.unsubscribeFromTopic(t);
      }
      await prefs.setStringList(_topicsKey, want.toList());
    } catch (e) {
      _log('topics failed: $e');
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
    // Kept whichever way it arrived. The inbox de-dupes on the same key, so a
    // message recorded by the background handler and then tapped is one row.
    unawaited(InboxService.instance.add(b));
    if (opened) {
      // A tap is an answer, not a duplicate: act on it even if the card showed.
      _seen.add(key);
      current.value = null;
      onOpened?.call(b);
      return;
    }
    if (!_seen.add(key)) return;
    current.value = b;
    unawaited(_alert(b));
  }

  /// DRAW IT IN THE SHADE OURSELVES, BECAUSE ANDROID WILL NOT.
  ///
  /// Android never draws an FCM `notification` for an app that is IN FRONT —
  /// it hands the message to the app instead, which is why this one is here at
  /// all. So a message that arrived while somebody was listening made no
  /// sound and left nothing in the notification bar: it appeared as a card
  /// inside the app and nowhere else, which reads as "Mehfil does not notify
  /// like other apps do".
  ///
  /// THIS CANNOT DOUBLE-NOTIFY. `onMessage` fires only in the foreground; in
  /// the background Android draws the `notification` block itself and this
  /// code never runs. One id for all of them, so a burst replaces itself
  /// rather than stacking.
  ///
  /// Sound and heads-up come from the channel (`Importance.high`), which the
  /// phone owns from the moment it is created — see [_ensureChannel].
  Future<void> _alert(Broadcast b) async {
    if (b.title.isEmpty && b.body.isEmpty) return;
    try {
      await FlutterLocalNotificationsPlugin().show(
        _alertId,
        b.title.isEmpty ? 'Mehfil' : b.title,
        b.body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            'Announcements',
            channelDescription:
                'News from Mehfil — new features, and the odd hello',
            importance: Importance.high,
            priority: Priority.high,
            // The whole message, not one clipped line: these are sentences,
            // not alerts.
            styleInformation: BigTextStyleInformation(b.body),
          ),
        ),
      );
    } catch (e) {
      // A notification that will not draw is not worth losing the card over.
      _log('alert failed: $e');
    }
  }

  /// Stop showing the card (the listener dismissed it).
  void dismiss() => current.value = null;

  void _log(String m) {
    if (kDebugMode) debugPrint('Mehfil: push $m');
  }
}
