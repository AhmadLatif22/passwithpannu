import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/firebase_providers.dart';
import '../../auth/presentation/auth_providers.dart';
import '../domain/announcement.dart';

/// Announcements that have not yet expired (students filter again by time and
/// status when rendering). Keyed to the signed-in user so it restarts on login.
final liveAnnouncementsProvider = StreamProvider<List<Announcement>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const <Announcement>[]);
  return ref
      .watch(firestoreProvider)
      .collection('announcements')
      .where('expiresAt', isGreaterThan: Timestamp.now())
      .snapshots()
      .map(
        (s) => s.docs.map(Announcement.fromDoc).toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt)),
  );
});

/// Admin history: the 30 most recent announcements (live, ended and removed).
final announcementHistoryProvider = StreamProvider<List<Announcement>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const <Announcement>[]);
  return ref
      .watch(firestoreProvider)
      .collection('announcements')
      .orderBy('createdAt', descending: true)
      .limit(30)
      .snapshots()
      .map((s) => s.docs.map(Announcement.fromDoc).toList());
});