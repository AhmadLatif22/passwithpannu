import 'package:cloud_firestore/cloud_firestore.dart';

import '../../bookings/domain/booking.dart';

class AppUser {
  const AppUser({
    required this.uid,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.role,
    required this.isActive,
    this.createdAt,
    this.termsVersion,
    this.invitationStatus,
    this.termsAccepted = false,
    this.homeAddress,
    this.homeLat,
    this.homeLng,
  });

  final String uid;
  final String fullName;
  final String email;
  final String? phone;
  final String role;
  final bool isActive;
  final DateTime? createdAt;
  final String? termsVersion;
  final String? invitationStatus;
  final bool termsAccepted;

  /// Saved home address (set by the instructor); the default pickup for lessons.
  final String? homeAddress;
  final double? homeLat;
  final double? homeLng;

  bool get hasHomeAddress =>
      (homeAddress ?? '').isNotEmpty && homeLat != null && homeLng != null;

  String get firstName => fullName.trim().split(RegExp(r'\s+')).first;

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const <String, dynamic>{};

    return AppUser(
      uid: doc.id,
      fullName: (d['fullName'] as String?) ?? '',
      email: (d['email'] as String?) ?? '',
      phone: d['phone'] as String?,
      role: (d['role'] as String?) ?? 'student',
      isActive: (d['isActive'] as bool?) ?? true,
      createdAt: tsToUtc(d['createdAt']),
      termsVersion: d['termsVersion'] as String?,
      invitationStatus: d['invitationStatus'] as String?,
      termsAccepted: (d['termsAccepted'] as bool?) ?? false,
      homeAddress: (d['homeAddress'] as String?)?.trim(),
      homeLat: (d['homeLatitude'] as num?)?.toDouble(),
      homeLng: (d['homeLongitude'] as num?)?.toDouble(),
    );
  }
}

/// Administrative authority comes from the Firebase ID token claim.
class AuthSession {
  const AuthSession({
    required this.uid,
    required this.email,
    required this.isAdmin,
  });

  final String uid;
  final String? email;
  final bool isAdmin;
}