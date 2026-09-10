import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import 'firebase_service.dart';
import 'no_links.dart';
import 'profanity.dart';

/// What people say about Mehfil, and the one place it goes — the `feedback`
/// collection, same as the website. A message, an optional rating, and (only if
/// signed in) a name; nothing collected on the side.
///
/// Validated here so the reader gets a sentence, and AGAIN in `firestore.rules`,
/// because anything checked only on the device is not checked.
class FeedbackService {
  static const maxMessage = 1000;
  static const minMessage = 3;
  static const _cooldownMs = 60000;
  static const _lastKey = 'mehfil.feedback.last';

  /// Sends one message. Returns null on success, or a human error to show.
  Future<String?> send({
    required String message,
    int? rating,
    Account? account,
  }) async {
    final text = message.trim();
    if (text.length < minMessage) {
      return 'Write a little more and it will make sense at the other end.';
    }
    if (containsLink(text)) {
      return 'Links are not allowed — please write without a web address.';
    }
    if (containsProfanity(text)) return profanityMessage;
    if (!FirebaseService.enabled) {
      return 'Messages are switched off in this copy of Mehfil.';
    }

    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_lastKey) ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < _cooldownMs) {
      return 'That has been sent. Give it a minute before the next one.';
    }

    final r = (rating != null && rating >= 1 && rating <= 5) ? rating : null;
    try {
      await FirebaseFirestore.instance.collection('feedback').add({
        'message': text.substring(0, text.length > maxMessage ? maxMessage : text.length),
        'rating': r,
        // From the account, never a form field — a name typed next to a message
        // is a name anyone can type anything into.
        'uid': account?.uid,
        'name': account?.name,
        'email': account?.email,
        'at': FieldValue.serverTimestamp(),
      });
      await prefs.setInt(_lastKey, DateTime.now().millisecondsSinceEpoch);
      return null;
    } catch (_) {
      return 'Could not send that. Check your connection and try again.';
    }
  }
}
