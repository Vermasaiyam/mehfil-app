import 'package:cloud_firestore/cloud_firestore.dart';

import 'firebase_service.dart';

/// A curated playlist you can start with one tap. Read from the `stations`
/// collection in Firestore — add or edit rows in the Firebase console and every
/// copy of the app picks them up on next open, no release needed. Read-only for
/// the client (the rules enforce it). Empty when Firebase is off.
class Station {
  const Station({required this.list, required this.title, this.subtitle});
  final String list; // the source URL/id to open
  final String title;
  final String? subtitle;
}

class StationsService {
  Future<List<Station>> fetch() async {
    if (!FirebaseService.enabled) return const [];
    try {
      final snap = await FirebaseFirestore.instance
          .collection('stations')
          .orderBy('order')
          .limit(50)
          .get();
      return snap.docs
          .map((d) {
            final data = d.data();
            return Station(
              list: data['list'] as String? ?? '',
              title: data['title'] as String? ?? 'Playlist',
              subtitle: data['subtitle'] as String?,
            );
          })
          .where((s) => s.list.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
