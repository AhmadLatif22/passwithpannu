import 'package:cloud_firestore/cloud_firestore.dart';

/// One announcement banner (Firestore `announcements/{id}`), written only by the
/// `publishAnnouncement` Cloud Function.
class Announcement {
  const Announcement({
    required this.id,
    required this.title,
    required this.message,
    required this.durationHours,
    required this.startsAt,
    required this.expiresAt,
    required this.status,
    required this.pushRequested,
    required this.pushRecipients,
  });

  final String id;
  final String? title;
  final String message;
  final int durationHours;
  final DateTime startsAt; // UTC
  final DateTime expiresAt; // UTC
  final String status; // 'active' | 'withdrawn'
  final bool pushRequested;
  final int pushRecipients;

  factory Announcement.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const <String, dynamic>{};
    DateTime ts(Object? v) => v is Timestamp
        ? v.toDate().toUtc()
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final title = (d['title'] as String?)?.trim();
    return Announcement(
      id: doc.id,
      title: (title == null || title.isEmpty) ? null : title,
      message: ((d['message'] as String?) ?? '').trim(),
      durationHours: (d['durationHours'] as num?)?.toInt() ?? 24,
      startsAt: ts(d['startsAt']),
      expiresAt: ts(d['expiresAt']),
      status: (d['status'] as String?) ?? 'active',
      pushRequested: d['pushRequested'] == true,
      pushRecipients: (d['pushRecipients'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isWithdrawn => status == 'withdrawn';

  /// Shown to students right now.
  bool isLive(DateTime now) =>
      status == 'active' && message.isNotEmpty && now.isBefore(expiresAt);
}