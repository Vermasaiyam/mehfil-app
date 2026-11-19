import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/broadcast.dart';

/// ONE MESSAGE AS IT WAS KEPT, so the Notifications screen can show it again.
class InboxItem {
  const InboxItem({required this.message, required this.at, required this.read});

  final Broadcast message;
  final DateTime at;
  final bool read;

  Map<String, Object?> toMap() => {
        ...message.toMap(),
        'at': at.millisecondsSinceEpoch,
        'read': read,
      };

  /// Null when the stored row is not a message any more — a half-written entry,
  /// or one from a build that wrote a different shape. A bad row is dropped,
  /// never thrown over: one of them must not cost the whole list.
  static InboxItem? parse(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.map((k, v) => MapEntry(k.toString(), v));
    final message = Broadcast.parse(map);
    if (message == null) return null;
    final at = map['at'];
    return InboxItem(
      message: message,
      at: DateTime.fromMillisecondsSinceEpoch(at is int ? at : 0),
      read: map['read'] == true,
    );
  }
}

/// EVERY BROADCAST THIS PHONE RECEIVED, newest first.
///
/// A notification is gone the moment it is swiped away, and these carry the
/// offers — so the app keeps its own copy and the Notifications screen reads
/// from here, not from the shade.
///
/// WRITTEN FROM TWO ISOLATES. A message that arrives while the app is away is
/// recorded by the FCM background handler, which Android runs in an isolate of
/// its own with its own `SharedPreferences` cache. Neither isolate can see the
/// other's writes without asking the store again, so every read here calls
/// `reload()` first. The list is tiny and read on a screen open, so the cost is
/// nothing and the alternative is a Notifications screen that is missing
/// exactly the messages the listener did not see live.
///
/// Never throws: a store that cannot be read is an empty inbox, which is
/// harmless, and nothing here is on the path to playing a song.
class InboxService {
  InboxService._();
  static final InboxService instance = InboxService._();

  static const _key = 'mehfil.inbox.v1';

  /// Enough to scroll through; past that the oldest go. Each row is a few
  /// hundred bytes, so this is well under any preferences limit.
  static const _max = 50;

  /// How many are unread, for the badge on the bell. Repainted by [refresh],
  /// which the shell calls when the app comes back to the front.
  final ValueNotifier<int> unread = ValueNotifier<int>(0);

  Future<SharedPreferences> _store() async {
    final prefs = await SharedPreferences.getInstance();
    // Pick up what the background isolate wrote while we were away.
    try {
      await prefs.reload();
    } catch (_) {
      /* an older platform without reload — the cached copy still works */
    }
    return prefs;
  }

  Future<List<InboxItem>> _read(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list.map(InboxItem.parse).whereType<InboxItem>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(SharedPreferences prefs, List<InboxItem> items) async {
    try {
      await prefs.setString(
          _key, jsonEncode(items.map((e) => e.toMap()).toList()));
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox write failed: $e');
    }
  }

  /// Newest first. Reads the store fresh — see the note on the class.
  ///
  /// The `try` reaches around `_store()` as well as the read: opening
  /// preferences is itself a call that can fail, and with it outside the guard
  /// the "never throws" above was not true.
  Future<List<InboxItem>> all() async {
    try {
      final prefs = await _store();
      final items = await _read(prefs);
      unread.value = items.where((e) => !e.read).length;
      return items;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox read failed: $e');
      return const [];
    }
  }

  /// Keep a message that just arrived. Unread, at the top.
  ///
  /// De-duped on the sender's id, because the same message reaches the app more
  /// than once by design: the background handler records it, and then a tap
  /// delivers it again through `onMessageOpenedApp`. A message with no id — an
  /// older sender, or one made by hand — is told apart by its words, the same
  /// rule `PushService` uses for its own de-dupe.
  /// [at] is when it actually reached the person, for a message that is being
  /// recorded AFTER the fact. The daily hellos are scheduled with the OS and
  /// fire with the app killed, so nothing records them as they happen; the app
  /// writes them down on its next open and must not claim they arrived then.
  Future<void> add(Broadcast message, {DateTime? at}) async {
    try {
      await _add(message, at: at);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox add failed: $e');
    }
  }

  Future<void> _add(Broadcast message, {DateTime? at}) async {
    final prefs = await _store();
    final items = await _read(prefs);
    String key(Broadcast b) =>
        b.id.isNotEmpty ? b.id : '${b.title}|${b.body}';
    final k = key(message);
    if (items.any((e) => key(e.message) == k)) return;
    items.insert(
      0,
      InboxItem(message: message, at: at ?? DateTime.now(), read: false),
    );
    if (items.length > _max) items.removeRange(_max, items.length);
    await _write(prefs, items);
    unread.value = items.where((e) => !e.read).length;
  }

  /// Opening the screen is reading them — the badge clears.
  Future<void> markAllRead() async {
    try {
      await _markAllRead();
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox mark failed: $e');
    }
  }

  Future<void> _markAllRead() async {
    final prefs = await _store();
    final items = await _read(prefs);
    if (items.every((e) => e.read)) {
      unread.value = 0;
      return;
    }
    await _write(
      prefs,
      [
        for (final e in items)
          InboxItem(message: e.message, at: e.at, read: true),
      ],
    );
    unread.value = 0;
  }

  Future<void> clear() async {
    try {
      final prefs = await _store();
      await _write(prefs, const []);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox clear failed: $e');
    }
    unread.value = 0;
  }

  /// Re-count without building the list — for the badge on launch and on
  /// resume, when the background isolate may have added some.
  Future<void> refresh() async {
    try {
      final prefs = await _store();
      final items = await _read(prefs);
      unread.value = items.where((e) => !e.read).length;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: inbox refresh failed: $e');
    }
  }
}
