import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// A local "come back" reminder.
///
/// If the app is opened once and then goes unused for a day, a single
/// notification nudges the listener back. It is scheduled ON THE DEVICE — no
/// server, no Firebase, no per-message cost — and every app open pushes it a
/// day further out, so it only ever fires after a genuine day of silence.
///
/// The notification is interactive: an "Open Mehfil" action and a "Play On
/// Repeat" action that starts the most-played mix straight away. Fails open —
/// a device that blocks notifications simply gets no nudge.
class ReminderService {
  static const _channelId = 'ai.mehfil.reminders';
  static const _notifId = 4201;
  static const _afterHours = 24;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// The action the listener tapped to launch the app ('open' / 'play'), read
  /// once by main after the controller is up. Null when the app was opened
  /// normally.
  String? pendingAction;

  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      const android = AndroidInitializationSettings('ic_stat_mehfil');
      const ios = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: ios),
        onDidReceiveNotificationResponse: (r) => pendingAction = r.actionId ?? 'open',
      );
      // Was the app cold-launched by tapping the reminder (or one of its
      // actions)? Capture that so main can act on it.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        pendingAction = launch!.notificationResponse?.actionId ?? 'open';
      }
      // Android 13+ needs runtime permission; a no-op below that.
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      _ready = true;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: reminder init failed: $e');
    }
  }

  /// Push the reminder a day out from now. Call on every app open — the last
  /// call before a day of silence is the one that fires.
  Future<void> bumpActivity() async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final when = tz.TZDateTime.now(tz.local).add(const Duration(hours: _afterHours));
      await _plugin.zonedSchedule(
        _notifId,
        'Your mehfil is waiting 🎶',
        'Pick up where you left off — play your On Repeat mix or paste a new link.',
        when,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            'Reminders',
            channelDescription: 'A gentle nudge to come back to your music',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            icon: 'ic_stat_mehfil',
            actions: <AndroidNotificationAction>[
              AndroidNotificationAction('open', 'Open Mehfil',
                  showsUserInterface: true, cancelNotification: true),
              AndroidNotificationAction('play', 'Play On Repeat',
                  showsUserInterface: true, cancelNotification: true),
            ],
          ),
          iOS: DarwinNotificationDetails(),
        ),
        // Inexact so no exact-alarm permission is needed; a nudge does not need
        // to land on the minute. allowWhileIdle so Doze does not swallow it.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: reminder schedule failed: $e');
    }
  }

  /// Read and clear the launch action (so it fires once).
  String? consumePendingAction() {
    final a = pendingAction;
    pendingAction = null;
    return a;
  }
}
