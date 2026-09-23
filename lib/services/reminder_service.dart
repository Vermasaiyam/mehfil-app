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
    if (p != null && p.startsWith('jam\n')) {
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
        if (p != null && p.startsWith('jam\n')) {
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
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: daily nudge schedule failed: $e');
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
      await _plugin.zonedSchedule(
        _guestNotifId,
        'Keep your mehfil forever 🎵',
        'You can keep listening free — create a free account to save your likes, '
            'playlists and history across every device.',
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
