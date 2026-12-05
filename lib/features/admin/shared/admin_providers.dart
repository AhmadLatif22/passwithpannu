import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../auth/domain/app_user.dart';
import '../../bookings/domain/booking.dart';
import '../../bookings/presentation/booking_providers.dart';
import '../availability/availability_block.dart';
import '../availability/block_repository.dart';
import '../students/student_repository.dart';

final blockRepositoryProvider = Provider<BlockRepository>(
      (ref) => BlockRepository(ref.watch(firestoreProvider)),
);
final studentRepositoryProvider = Provider<StudentRepository>(
      (ref) => StudentRepository(ref.watch(firestoreProvider)),
);

/// Admin window: the last 180 days onwards. Older history is not streamed (keeps reads small).
final adminBookingsProvider = StreamProvider<List<Booking>>((ref) {
  final since = DateTime.now().subtract(const Duration(days: 180));
  return ref.watch(bookingRepositoryProvider).watchSince(since);
});

final adminStudentsProvider = StreamProvider<List<AppUser>>(
      (ref) => ref.watch(studentRepositoryProvider).watchStudents(),
);

final adminStudentProvider = StreamProvider.autoDispose
    .family<AppUser?, String>(
      (ref, uid) => ref.watch(studentRepositoryProvider).watchStudent(uid),
);

final blocksProvider = StreamProvider<List<AvailabilityBlock>>(
      (ref) => ref.watch(blockRepositoryProvider).watchUpcoming(),
);

/// Scheduled driving tests as diary blocks. Each test blocks the diary from
/// 1 hour before the test (pickup) until 1 h 30 min after it: 2 h 30 min.
/// Keep in sync with functions/src/services/driving_test.ts.
final drivingTestBlocksProvider = StreamProvider<List<AvailabilityBlock>>((
    ref,
    ) {
  final since = DateTime.now().subtract(const Duration(days: 2));
  return FirebaseFirestore.instance
      .collection('drivingTests')
      .where('testAt', isGreaterThan: Timestamp.fromDate(since))
      .snapshots()
      .map((snap) {
    final out = <AvailabilityBlock>[];
    for (final d in snap.docs) {
      final m = d.data();
      if (m['status'] != 'scheduled') continue;
      final testAt = (m['testAt'] as Timestamp?)?.toDate().toUtc();
      if (testAt == null) continue;
      final name = ((m['studentName'] as String?) ?? '').trim();
      final centre = ((m['testCentre'] as String?) ?? '').trim();
      out.add(
        AvailabilityBlock(
          id: 'test-${d.id}',
          start: testAt.subtract(const Duration(hours: 1)),
          end: testAt.add(const Duration(hours: 1, minutes: 30)),
          reason:
          'Driving test${name.isEmpty ? '' : ' · $name'}${centre.isEmpty ? '' : ' · $centre'}',
          isDrivingTest: true,
        ),
      );
    }
    return out;
  });
});

/// Availability blocks + driving tests, for the diary only (the availability
/// page keeps using [blocksProvider], so tests can never be deleted there).
final diaryBlocksProvider = Provider<List<AvailabilityBlock>>((ref) {
  final blocks =
      ref.watch(blocksProvider).valueOrNull ?? const <AvailabilityBlock>[];
  final tests =
      ref.watch(drivingTestBlocksProvider).valueOrNull ??
          const <AvailabilityBlock>[];
  return [...blocks, ...tests]..sort((a, b) => a.start.compareTo(b.start));
});

/// Today's lessons (business day), soonest first, excluding cancelled ones.
final todaysLessonsProvider = Provider<AsyncValue<List<Booking>>>((ref) {
  return ref.watch(adminBookingsProvider).whenData((all) {
    final now = DateTime.now();
    return all
        .where((b) => b.status.occupiesSlot && _sameBusinessDay(b.start, now))
        .toList();
  });
});

bool _sameBusinessDay(DateTime a, DateTime b) =>
    DateTimeUtils.dateKey(a) == DateTimeUtils.dateKey(b);