import 'dart:async';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'greeting.dart';
import 'device_zone.dart';
import 'inbox_service.dart';
import '../models/broadcast.dart';

/// Local notifications: the "come back" reminder AND the "download saved" nudge.
///
/// If the app is opened once and then goes unused for a day, a single
/// notification nudges the listener back. It is scheduled ON THE DEVICE — no
/// server, no Firebase, no per-message cost — and every app open pushes it a
/// day further out, so it only ever fires after a genuine day of silence.
///
/// The notification is interactive: an "Open Mehfil" action and a "Play On
/// Repeat" action that starts the most-played mix straight away. Fails open —
/// a device that blocks notifications simply gets no nudge.
///
/// A singleton, because flutter_local_notifications has ONE tap callback per
/// process: the download flow reaches the same instance ([notifyDownloadSaved])
/// so a download-saved notification and a reminder share one initialize().
/// The last time [hour] o'clock passed, at or before [now].
///
/// Today's if that hour has already come round, otherwise yesterday's. Pure,
/// and separate from the service, because this file has been wrong about time
/// before (every scheduled notification was built in UTC) and date arithmetic
/// is where that kind of bug lives.
DateTime lastDailyFire(DateTime now, int hour) {
  final today = DateTime(now.year, now.month, now.day, hour);
  return today.isAfter(now) ? today.subtract(const Duration(days: 1)) : today;
}

/// Which line of a rotating nudge list was used on [day].
///
/// The day of the year, so a daily listener is not shown the same hello every
/// morning, and so recording one after the fact picks the line that actually
/// fired rather than today's.
int nudgeIndex(DateTime day, int length) =>
    length <= 0 ? 0 : day.difference(DateTime(day.year)).inDays % length;

/// The year whose Recap is being nudged. A new year is a one-line change here.
const int kRecapYear = 2026;

/// When the FIRST Recap nudge should land, or null if it should not be sent.
///
/// Only in December of [kRecapYear], up to the 29th (so the follow-up still has
/// room), at 7:30 in the evening — after the day's work, not in the middle of
/// it — and never less than an hour from [now], so it does not fire on the
/// heels of the listener opening the app. Pure, like [lastDailyFire]: date
/// arithmetic is where this file has been wrong before.
DateTime? recapNudgeAt(DateTime now) {
  if (now.year != kRecapYear || now.month != 12 || now.day > 29) return null;
  var t = DateTime(now.year, 12, now.day, 19, 30);
  if (!t.isAfter(now.add(const Duration(hours: 1)))) {
    t = t.add(const Duration(days: 1));
  }
  return t;
}

/// The one gentle follow-up: five days after the first, and only if that is
/// still December. Null otherwise. There is never a third.
DateTime? recapFollowUpAt(DateTime first) {
  final t = first.add(const Duration(days: 5));
  return t.year == first.year && t.month == 12 ? t : null;
}

class ReminderService {
  factory ReminderService() => _instance;
  ReminderService._();
  static final ReminderService _instance = ReminderService._();

  static const _channelId = 'ai.mehfil.reminders';
  // A saved-download notification: tapping it opens the file in the phone's
  // music player (audio) or Gallery (video). Its own channel so a listener can
  // silence reminders without losing "your song is ready".
  static const _downloadChannelId = 'ai.mehfil.downloads';
  static const _downloadNotifBase = 4300;
  // A "new version available" notification — tapping it opens the app, where the
  // update banner / gate is shown. Fired once per version (a pref keyed to the
  // versionCode), so a relaunch or re-check doesn't re-notify the same build.
  static const _updateChannelId = 'ai.mehfil.updates';
  static const _updateNotifId = 4210;
  static const _updateNotifiedKey = 'mehfil.updateNotified.v1';
  static const _notifId = 4201;
  static const _afterHours = 24;
  // A second, softer "we miss you" nudge for a longer absence — fires only if
  // three days pass with no open (every open pushes it out too). Different copy
  // so a longer silence gets a fresh message, not the same 24h one again.
  static const _awayNotifId = 4203;
  static const _awayHours = 72;
  // Rotating copy for the 24h nudge so repeat lapses don't read identically —
  // covers "waiting", "new picks", "not listened today". {a} is filled with the
  // listener's most-recent artist when known, else a generic line is used.
  static const _rotationKey = 'mehfil.reminderRotation.v1';
  static const List<(String, String)> _nudges = [
    ('Your mehfil is waiting 🎶',
        'Pick up where you left off — play your On Repeat mix or paste a new link.'),
    ('New picks are ready 🎧',
        'Fresh songs for your taste are waiting. Tap to hear what\'s new.'),
    ('Haven\'t listened today? 🎵',
        'Your On Repeat mix is one tap away. Let\'s get the mehfil going.'),
    ('Miss the music? 💫',
        'Your favourites are right here — jump back in and press play.'),
  ];
  // Personalised variant used when a most-recent artist is known ({a}).
  static const (String, String) _artistNudge = (
    'More from {a} 🎤',
    'New songs and picks around {a} are waiting in your mehfil.'
  );
  // The DAILY nudges — a good-morning and a good-evening hello that fire EVERY
  // day, on their own reserved ids, whether or not the app is opened (unlike the
  // come-back nudges, which push out on each open). Copy rotates by the day so a
  // daily listener isn't shown the same line every morning.
  static const _morningNotifId = 4600;
  static const _eveningNotifId = 4601;
  static const List<(String, String)> _morningNudges = [
    ('Good morning 🎶',
        'Start the day with something you already love — your On Repeat mix is one tap away.'),
    ('Good morning ☀️🎧', 'Coffee first, then the playlist. Or both at once — press play.'),
    ('Rise and play 🎵', 'A gentle one to begin the day? Your mehfil is ready when you are.'),
  ];
  static const List<(String, String)> _eveningNudges = [
    ('Good evening 🎧', 'The day is done — pick something you actually want to hear.'),
    ('Wind down with music 🌙', 'Evenings were made for long playlists. Tap to start one.'),
    ('Your mehfil awaits 💫', "One song at a time — let's ease into the night."),
  ];
  // A one-time nudge for listeners still playing as a guest — you can listen
  // free, an account just keeps your likes/playlists/history across devices.
  static const _guestNotifId = 4202;
  static const _guestAfterHours = 20;
  static const _guestNudgeKey = 'mehfil.guestNudge.v1';
  // Festival hellos scheduled AHEAD of the day, so they land even with the app
  // closed (AlarmManager fires them; the boot receiver re-registers them after a
  // reboot). Their own channel + a reserved id range, rescheduled on each open.
  static const _festivalChannelId = 'ai.mehfil.festivals';
  static const _festivalNotifBase = 4400;
  static const _festivalCount = 12;
  // The same-day catch-up's own id, just past the scheduled range (4400..4411),
  // so it never collides with a scheduled festival notification.
  static const _festivalTodayNotifId = 4412;
  // The last festival day already greeted (a "y-m-d"), so the same day is never
  // shown twice — whether by the scheduled alarm or the open-the-app catch-up.
  static const _festivalShownKey = 'mehfil.festival.shown.v1';
  // Someone asking to join the host's jam — a heads-up with a "Let them in"
  // button so the host can approve from the notification itself.
  static const _jamChannelId = 'ai.mehfil.jam';
  static const _jamRequestNotifId = 4500;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// The action the listener tapped to launch the app ('open' / 'play'), read
  /// once by main after the controller is up. Null when the app was opened
  /// normally.
  String? pendingAction;

  /// A saved-download tap payload (`<mime>\n<uri>`) to open — set only when a tap
  /// COLD-LAUNCHED the app (a tap while running opens it immediately in [_onTap]).
  /// Read once by main via [openPendingDownload] after startup.
  String? pendingOpenPayload;

  /// A jam approval waiting to be applied ("code\nuid"), set when the host taps
  /// the "Let them in" button on a join-request notification. Read once by main
  /// (at startup and on resume) → JamService.approveJoin.
  String? pendingJamApprove;

  /// Read and clear the pending jam approval (fires once).
  ({String code, String uid})? consumePendingJamApprove() {
    final p = pendingJamApprove;
    pendingJamApprove = null;
    if (p == null) return null;
    final nl = p.indexOf('\n');
    if (nl < 0) return null;
    return (code: p.substring(0, nl), uid: p.substring(nl + 1));
  }

  /// A saved-download notification carries `<mime>\n<target>`, where target is
  /// the MediaStore content:// URI of the saved file (or, as a fallback, a file
  /// path). Reminders and the update nudge carry no payload, so the newline
  /// marker distinguishes a download tap from those.
  bool _isOpenPayload(String? p) => p != null && p.contains('\n');

  /// Handle a notification tap. A saved-download tap opens the file straight away
  /// (the app is running to receive this); a reminder tap sets [pendingAction].
  void _onTap(NotificationResponse r) {
    final p = r.payload;
    if (p == 'recap') {
      // The December Recap nudge: open the Recap itself, not just the app.
      pendingAction = 'recap';
    } else if (p != null && p.startsWith('jam\n')) {
      // A join-request notification. The "Let them in" button approves; a plain
      // tap just opens the app (the host sees the request in the sheet).
      if (r.actionId == 'jam_letin') pendingJamApprove = p.substring(4);
      pendingAction ??= 'open';
    } else if (_isOpenPayload(p)) {
      unawaited(_openFromPayload(p!));
    } else {
      pendingAction = r.actionId ?? 'open';
    }
  }

  /// Open the saved media a `<mime>\n<target>` payload names.
  Future<void> _openFromPayload(String payload) async {
    final nl = payload.indexOf('\n');
    if (nl < 0) return;
    final mime = payload.substring(0, nl);
    final target = payload.substring(nl + 1);
    try {
      if (target.startsWith('content://')) {
        // The staged file media_store_plus saved from is deleted by saveFile, so
        // we open the MediaStore entry itself (the permanent, real stored file).
        // open_filex only takes real file paths, so ACTION_VIEW the content URI
        // directly — the phone's music player (audio) / Gallery (video) opens it.
        await AndroidIntent(
          action: 'action_view',
          data: target,
          type: mime,
          flags: <int>[
            Flag.FLAG_ACTIVITY_NEW_TASK,
            Flag.FLAG_GRANT_READ_URI_PERMISSION,
          ],
        ).launch();
      } else {
        await OpenFilex.open(target, type: mime);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: open saved media failed: $e');
    }
  }

  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      // The database alone leaves tz.local as UTC — see device_zone.dart. Every
      // clock-time schedule below is built in it, so this has to come first.
      await applyDeviceTimeZone();
      const android = AndroidInitializationSettings('ic_stat_mehfil');
      const ios = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: ios),
        onDidReceiveNotificationResponse: _onTap,
      );
      // Was the app cold-launched by tapping a notification? Capture it so main
      // can act on it once the app is up.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final resp = launch!.notificationResponse;
        final p = resp?.payload;
        if (p == 'recap') {
          pendingAction = 'recap';
        } else if (p != null && p.startsWith('jam\n')) {
          if (resp?.actionId == 'jam_letin') pendingJamApprove = p.substring(4);
          pendingAction ??= 'open';
        } else if (_isOpenPayload(p)) {
          pendingOpenPayload = p; // a saved-download tap — main opens it
        } else {
          pendingAction = resp?.actionId ?? 'open';
        }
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

  /// Push the come-back nudges a day (and three days) out from now. Call on
  /// every app open — the last call before a real silence is the one that
  /// fires. The 24h nudge rotates its copy per lapse (and personalises to
  /// [favArtist] when given), so repeat reminders never read the same twice.
  Future<void> bumpActivity({String? favArtist}) async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      // Before re-arming: anything already fired is written down, anything
      // still in the future is replaced below rather than recorded.
      await _drainFired();
      final (title, body) = await _nextNudge(favArtist);
      await _scheduleNudge(_notifId, _afterHours, title, body);
      // The longer "we miss you" tier — same rotation isn't needed; one warm
      // line for a multi-day absence.
      await _scheduleNudge(_awayNotifId, _awayHours, 'We miss you at the mehfil 💛',
          'It\'s been a while — your playlists, likes and On Repeat mix are all still here.');
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: reminder schedule failed: $e');
    }
  }

  /// Key for the one-shot notifications that have been handed to Android and
  /// have not been written into the Notifications screen yet.
  static const _pendingKey = 'mehfil.reminders.pending.v1';

  /// Remember a one-shot notification so it can be recorded AFTER it fires.
  ///
  /// Every scheduled notification is drawn by Android with the app killed, so
  /// nothing runs at the moment somebody sees one — the come-back nudges, the
  /// festival hellos and the guest nudge all appeared in the shade and existed
  /// nowhere afterwards. The entry is keyed by notification id, so RE-arming
  /// the same nudge (bumpActivity pushes it a day out on every open) replaces
  /// it rather than stacking a second copy.
  ///
  /// Fails open: a nudge that cannot be remembered is still a nudge that fires.
  Future<void> _remember(int id, String title, String body, DateTime when) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rows = prefs.getStringList(_pendingKey) ?? const <String>[];
      // id|whenMs|title|body — the title and body are ours, never user text,
      // so a separator is safe and a JSON dependency is not needed.
      final kept = rows.where((r) => r.split('|').first != '$id').toList();
      kept.add('$id|${when.millisecondsSinceEpoch}|$title|$body');
      await prefs.setStringList(_pendingKey, kept);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: remember nudge failed: $e');
    }
  }

  /// Move every remembered notification whose time has passed into the
  /// Notifications screen, stamped with when it fired.
  ///
  /// Called before anything is re-armed, so a nudge that has NOT fired yet is
  /// still in the future and is simply replaced by the new one.
  Future<void> _drainFired() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rows = prefs.getStringList(_pendingKey) ?? const <String>[];
      if (rows.isEmpty) return;
      final now = DateTime.now();
      final left = <String>[];
      for (final row in rows) {
        final parts = row.split('|');
        if (parts.length < 4) continue; // a row from an older shape: drop it
        final ms = int.tryParse(parts[1]);
        if (ms == null) continue;
        final when = DateTime.fromMillisecondsSinceEpoch(ms);
        if (when.isAfter(now)) {
          left.add(row);
          continue;
        }
        await InboxService.instance.add(
          Broadcast(
            id: 'local-${parts[0]}-$ms',
            title: parts[2],
            // A body can itself contain the separator; everything after the
            // third field is body.
            body: parts.sublist(3).join('|'),
          ),
          at: when,
        );
      }
      await prefs.setStringList(_pendingKey, left);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: nudge drain failed: $e');
    }
  }

  /// The next 24h-nudge copy: personalised to [favArtist] when known, else the
  /// next entry in the persisted rotation (advanced each call so lapses vary).
  Future<(String, String)> _nextNudge(String? favArtist) async {
    if (favArtist != null && favArtist.trim().isNotEmpty) {
      return (
        _artistNudge.$1.replaceAll('{a}', favArtist),
        _artistNudge.$2.replaceAll('{a}', favArtist),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final i = (prefs.getInt(_rotationKey) ?? 0) % _nudges.length;
    await prefs.setInt(_rotationKey, (i + 1) % _nudges.length);
    return _nudges[i];
  }

  /// The look of a come-back / daily nudge — shared so the one-shot and the
  /// daily-repeating schedules are identical (reminders channel, Open + Play).
  NotificationDetails get _reminderDetails => const NotificationDetails(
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
      );

  Future<void> _scheduleNudge(int id, int afterHours, String title, String body) async {
    final when = tz.TZDateTime.now(tz.local).add(Duration(hours: afterHours));
    await _remember(id, title, body, when);
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      when,
      _reminderDetails,
      // Inexact so no exact-alarm permission is needed; a nudge does not need
      // to land on the minute. allowWhileIdle so Doze does not swallow it.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  /// The next occurrence of [hour]:[minute] in local time — today if it is still
  /// ahead, otherwise tomorrow. The anchor for a daily-repeating notification.
  tz.TZDateTime _nextAt(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var t = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
    return t;
  }

  /// Arm the DAILY good-morning (9am) and good-evening (8pm) nudges. Unlike the
  /// come-back nudges, these REPEAT every day and fire with the app killed:
  /// `matchDateTimeComponents: DateTimeComponents.time` makes AlarmManager
  /// re-fire them at the same time daily, and the existing boot receiver
  /// re-registers them after a reboot — so a user who never opens the app still
  /// gets a daily hello. Re-armed on each open (same ids overwrite), which also
  /// refreshes the rotating copy. Idempotent; fails open on any error.
  Future<void> scheduleDailyNudges() async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      // Again, not just at startup: somebody who has flown somewhere else wants
      // their morning hello in the morning they are actually in.
      await applyDeviceTimeZone();
      // Rotate the copy by the day of the year so a daily listener isn't shown
      // the same line each morning (the same-content daily repeat is refreshed
      // whenever the app is next opened).
      final now = DateTime.now();
      final day = now.difference(DateTime(now.year)).inDays;
      final morning = _morningNudges[day % _morningNudges.length];
      final evening = _eveningNudges[day % _eveningNudges.length];
      await _scheduleDaily(_morningNotifId, 9, 0, morning.$1, morning.$2);
      await _scheduleDaily(_eveningNotifId, 20, 0, evening.$1, evening.$2);
      // The shade is not storage for these either — see _recordFired.
      await _recordFired(now);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: daily nudge schedule failed: $e');
    }
  }

  /// Write the daily hellos into the Notifications screen, after they fired.
  ///
  /// THE APP IS NOT RUNNING WHEN THEY ARRIVE. These are handed to Android with
  /// zonedSchedule and fire with the app killed, so no Dart code runs at the
  /// moment the person sees them — which is why they appeared in the shade,
  /// were swiped away, and existed nowhere afterwards. A broadcast from the
  /// website is kept (InboxService); the two the app sends itself were not,
  /// which read as the screen quietly missing messages.
  ///
  /// So the app writes them down on its next open, for the LAST time each one
  /// can have fired — today's if that hour has passed, otherwise yesterday's —
  /// with the rotating copy that was used on that day, and stamped with when
  /// it actually fired rather than when this ran. De-duped on a per-day id, so
  /// opening the app five times in a morning still leaves one row.
  ///
  /// Only the most recent of each: a week away from the phone does not deserve
  /// fourteen rows of hello, and the inbox is a place to catch up, not a log.
  Future<void> _recordFired(DateTime now) async {
    try {
      for (final (id, hour, nudges) in [
        ('morning', 9, _morningNudges),
        ('evening', 20, _eveningNudges),
      ]) {
        final fired = lastDailyFire(now, hour);
        final (title, body) = nudges[nudgeIndex(fired, nudges.length)];
        final stamp = '${fired.year}-${fired.month}-${fired.day}';
        await InboxService.instance.add(
          Broadcast(id: 'nudge-$id-$stamp', title: title, body: body),
          at: fired,
        );
      }
    } catch (e) {
      // A hello that does not make it into the list is not worth a crash.
      if (kDebugMode) debugPrint('Mehfil: nudge record failed: $e');
    }
  }

  Future<void> _scheduleDaily(
      int id, int hour, int minute, String title, String body) async {
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      _nextAt(hour, minute),
      _reminderDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      // The one parameter that makes it repeat: fire every day at this time.
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  /// Schedule the upcoming festival hellos as local notifications, ahead of each
  /// day, so a "Happy Diwali 🎶" lands on the day even if the app is never
  /// opened in between (AlarmManager fires a scheduled notification with the app
  /// closed; the boot receiver survives a reboot). Idempotent — the reserved id
  /// range is cleared and rescheduled on each call, so a shifted window (as days
  /// pass) never leaves a stale one or duplicates. Call on every app open.
  /// The festival notification's look — reused by both the scheduled alarm and
  /// the same-day catch-up so they're identical.
  NotificationDetails get _festivalDetails => const NotificationDetails(
        android: AndroidNotificationDetails(
          _festivalChannelId,
          'Festivals',
          channelDescription: 'A festive hello on special days',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: 'ic_stat_mehfil',
          actions: <AndroidNotificationAction>[
            AndroidNotificationAction('open', 'Open Mehfil',
                showsUserInterface: true, cancelNotification: true),
          ],
        ),
        iOS: DarwinNotificationDetails(),
      );

  String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

  Future<void> scheduleFestivals() async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final now = DateTime.now();
      final todayKey = _dayKey(now);
      final prefs = await SharedPreferences.getInstance();
      // Clear the whole range first so ids freed by past festivals don't linger.
      for (var i = 0; i < _festivalCount; i++) {
        await _plugin.cancel(_festivalNotifBase + i);
      }
      final events = upcomingFestivals(now, limit: _festivalCount);
      for (var i = 0; i < events.length; i++) {
        final e = events[i];
        final when = tz.TZDateTime.from(e.when, tz.local);
        if (!when.isAfter(tz.TZDateTime.now(tz.local))) continue; // already past today
        await _remember(_festivalNotifBase + i, e.hello, e.line, when);
        await _plugin.zonedSchedule(
          _festivalNotifBase + i,
          e.hello,
          e.line,
          when,
          _festivalDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
        // Today's greeting is scheduled and will fire on its own → mark the day
        // so the catch-up below never double-shows it.
        if (_dayKey(e.when) == todayKey) await prefs.setString(_festivalShownKey, todayKey);
      }
      // Opened the app ON a festival day but AFTER the morning slot (or first
      // installed today) → the future-only loop skipped it. Greet now, once per
      // day, so a festival is never silently missed. THIS is why installing a
      // build at 2pm on Teacher's Day now still greets you the moment it opens.
      final today = todaysFestival(now);
      if (today != null &&
          !now.isBefore(today.when) &&
          prefs.getString(_festivalShownKey) != todayKey) {
        await prefs.setString(_festivalShownKey, todayKey);
        await _plugin.show(
            _festivalTodayNotifId, today.hello, today.line, _festivalDetails);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: festival schedule failed: $e');
    }
  }

  /// A one-time nudge for a guest to create a free account. Scheduled ONCE ever
  /// (guarded by a pref), a few hours out so it lands after they have listened a
  /// bit — reassuring that listening stays free, an account just syncs their
  /// likes/playlists/history across devices. Cancelled the moment they sign in
  /// (see [cancelGuestNudge]). No-op if already scheduled or fired before.
  Future<void> scheduleGuestNudge() async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_guestNudgeKey) ?? false) return; // once only
      final when =
          tz.TZDateTime.now(tz.local).add(const Duration(hours: _guestAfterHours));
      const guestTitle = 'Keep your mehfil forever 🎵';
      const guestBody =
          'You can keep listening free — create a free account to save your likes, '
          'playlists and history across every device.';
      await _remember(_guestNotifId, guestTitle, guestBody, when);
      await _plugin.zonedSchedule(
        _guestNotifId,
        guestTitle,
        guestBody,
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
              AndroidNotificationAction('open', 'Create account',
                  showsUserInterface: true, cancelNotification: true),
            ],
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      await prefs.setBool(_guestNudgeKey, true);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: guest nudge schedule failed: $e');
    }
  }

  /// Drop the pending guest nudge — called on sign-in, so someone who creates an
  /// account never gets told to create one. The pref stays set, so a later guest
  /// session is not nagged again.
  Future<void> cancelGuestNudge() async {
    try {
      await _plugin.cancel(_guestNotifId);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: guest nudge cancel failed: $e');
    }
  }

  // ── The December Recap nudge ───────────────────────────────────────────────
  // Everyone gets their year in music in December, so the app says so — but
  // gently. At most TWO notifications ever (an evening, then one follow-up five
  // days on), only to someone with enough listening for a real Recap, and none
  // at all once they have opened it. Scheduled on the device, like every other
  // nudge here: no server, and it lands with the app closed.
  static const _recapChannelId = 'ai.mehfil.recap';
  static const _recapFirstId = 4700;
  static const _recapFollowId = 4701;
  static const _recapPlanKey = 'mehfil.recap.planned.$kRecapYear';
  static const _recapOpenedKey = 'mehfil.recap.opened.$kRecapYear';

  /// Plan the Recap nudge. Call on every open: it is idempotent (planned once a
  /// year, then left alone — re-arming on each open would push it away from
  /// someone who opens the app daily and make it irritating or never arrive).
  /// [eligible] is whether the Recap is ready to show (same test as the Home
  /// card), so a listener with a one-song history is never told to look.
  Future<void> planRecapNudge({required bool eligible}) async {
    if (!eligible) return;
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_recapOpenedKey) ?? false) return; // seen it: never again
      if (prefs.containsKey(_recapPlanKey)) return; // already handed to Android
      final first = recapNudgeAt(DateTime.now());
      if (first == null) return; // not December (or too late to be kind)
      await applyDeviceTimeZone();
      await _scheduleRecap(_recapFirstId, first,
          'Your $kRecapYear Recap is ready 🎁',
          'Your top songs and artists of the year are waiting. Tap to take a look.');
      final follow = recapFollowUpAt(first);
      if (follow != null) {
        await _scheduleRecap(_recapFollowId, follow, 'Your year in music 🎶',
            'Your Recap is still waiting — a few cards, a couple of minutes.');
      }
      await prefs.setInt(_recapPlanKey, first.millisecondsSinceEpoch);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: recap nudge failed: $e');
    }
  }

  Future<void> _scheduleRecap(int id, DateTime at, String title, String body) async {
    final when = tz.TZDateTime(tz.local, at.year, at.month, at.day, at.hour, at.minute);
    await _remember(id, title, body, when);
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      when,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _recapChannelId,
          'Your Recap',
          channelDescription: 'A heads-up when your year in music is ready',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: 'ic_stat_mehfil',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      payload: 'recap',
    );
  }

  /// The listener has opened the Recap (from anywhere): the nudges did their
  /// job, so drop any still waiting and never send another this year.
  Future<void> markRecapOpened() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_recapOpenedKey, true);
      if (!_ready) await init();
      await _plugin.cancel(_recapFirstId);
      await _plugin.cancel(_recapFollowId);
      // A cancelled one must not be written into the Notifications screen as if
      // it had fired (see _drainFired).
      final rows = prefs.getStringList(_pendingKey) ?? const <String>[];
      await prefs.setStringList(
          _pendingKey,
          rows.where((r) {
            final id = r.split('|').first;
            return id != '$_recapFirstId' && id != '$_recapFollowId';
          }).toList());
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: recap cancel failed: $e');
    }
  }

  /// Read and clear the launch action (so it fires once).
  String? consumePendingAction() {
    final a = pendingAction;
    pendingAction = null;
    return a;
  }

  /// Post a "saved" notification for a downloaded file. Tapping it opens the
  /// file in the phone's music player (audio) or Gallery (video) — [path] is the
  /// on-disk file just written, [video] chooses the wording and MIME. [index]
  /// gives each file in a multi-song export its own notification id so they don't
  /// overwrite one another. Best-effort: a blocked-notifications device silently
  /// gets none (the file is still saved).
  Future<void> notifyDownloadSaved(
      {required String uri, required bool video, String? title, int index = 0}) async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final what = title == null || title.isEmpty
          ? (video ? 'Your video' : 'Your song')
          : title;
      await _plugin.show(
        _downloadNotifBase + index,
        video ? 'Video saved' : 'Song saved',
        '$what — tap to open',
        NotificationDetails(
          android: AndroidNotificationDetails(
            _downloadChannelId,
            'Downloads',
            channelDescription: 'Songs and videos saved to your device',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            icon: 'ic_stat_mehfil',
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        payload: '${video ? 'video/mp4' : 'audio/mp4'}\n$uri',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: download notification failed: $e');
    }
  }

  /// Notify that a new app version is available; tapping opens the app, where
  /// the update banner (or forced gate) is shown. Fired at most once per version
  /// — the pref remembers the highest versionCode already announced, so a
  /// relaunch or re-check of the same build stays quiet. Best-effort.
  Future<void> notifyUpdateAvailable(
      {required int versionCode, required String versionName}) async {
    if (versionCode <= 0) return;
    if (!_ready) await init();
    if (!_ready) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getInt(_updateNotifiedKey) ?? 0) >= versionCode) return; // told already
      await _plugin.show(
        _updateNotifId,
        'Update available 🚀',
        versionName.isNotEmpty
            ? 'Mehfil $versionName is ready — tap to update.'
            : 'A new version of Mehfil is ready — tap to update.',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _updateChannelId,
            'Updates',
            channelDescription: 'A new version of Mehfil is available',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            icon: 'ic_stat_mehfil',
          ),
          iOS: DarwinNotificationDetails(),
        ),
        // No payload: a tap just opens the app (pendingAction 'open'), where the
        // update banner / gate is already waiting.
      );
      await prefs.setInt(_updateNotifiedKey, versionCode);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: update notification failed: $e');
    }
  }

  /// Post a "someone wants to join your jam" notification with a "Let them in"
  /// action. Tapping the action approves the asker (main → JamService.approveJoin
  /// via [pendingJamApprove]); a plain tap just opens the app. The payload
  /// `jam\n<code>\n<uid>` names who to let in — distinct from a download payload
  /// by its `jam\n` prefix. Best-effort; a blocked-notifications device gets none
  /// (the request still shows in the sheet).
  Future<void> notifyJamRequest(
      {required String code, required String uid, required String name}) async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        _jamRequestNotifId,
        '$name wants to join your jam',
        'Tap "Let them in" to approve.',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _jamChannelId,
            'Jam',
            channelDescription: 'When someone asks to join your jam',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'ic_stat_mehfil',
            actions: <AndroidNotificationAction>[
              AndroidNotificationAction('jam_letin', 'Let them in',
                  showsUserInterface: true, cancelNotification: true),
            ],
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: 'jam\n$code\n$uid',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: jam request notification failed: $e');
    }
  }

  /// If a download-notification tap COLD-LAUNCHED the app, open that file now
  /// (once the app is up). No-op otherwise. See [pendingOpenPayload].
  Future<void> openPendingDownload() async {
    final p = pendingOpenPayload;
    pendingOpenPayload = null;
    if (p != null) await _openFromPayload(p);
  }
}
