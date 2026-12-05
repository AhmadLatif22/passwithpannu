import 'package:flutter/material.dart';

import '../../../core/services/firebase_providers.dart';
import '../../availability/domain/slot.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/dialogs.dart';

/// Runs an admin scheduling action. If the server reports a conflict the instructor is allowed to
/// override (travel, blocked time, working hours, or overlap) asks for confirmation.
Future<bool> runAdminAction(
    BuildContext context,
    Future<void> Function(bool override) action, {
      String? success,
    }) async {
  try {
    await action(false);
  } on AppFailure catch (e) {
    if (!e.isOverridable) {
      if (context.mounted) showSnack(context, e.message, error: true);
      return false;
    }
    if (!context.mounted) return false;
    final go = await confirmDialog(
      context,
      title: 'Scheduling warning',
      message:
      '${e.message}\n\nAs the instructor you can override this. Continue anyway?',
      confirmLabel: 'Override',
      cancelLabel: 'Go back',
      destructive: true,
    );
    if (!go || !context.mounted) return false;
    try {
      await action(true);
    } on AppFailure catch (e2) {
      if (context.mounted) showSnack(context, e2.message, error: true);
      return false;
    }
  }
  if (context.mounted && success != null) showSnack(context, success);
  return true;
}

/// Picks a business-time date + time and returns it as a UTC instant.
Future<DateTime?> pickBusinessDateTime(
    BuildContext context, {
      DateTime? initial,
    }) async {
  final base = initial != null
      ? DateTimeUtils.toBusiness(initial)
      : DateTimeUtils.toBusiness(DateTime.now().add(const Duration(days: 1)));
  final date = await showDatePicker(
    context: context,
    initialDate: DateTime(base.year, base.month, base.day),
    firstDate: DateTime.now().subtract(const Duration(days: 1)),
    lastDate: DateTime.now().add(const Duration(days: 400)),
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialEntryMode: TimePickerEntryMode.input,
    initialTime: TimeOfDay(
      hour: initial != null ? base.hour : 10,
      minute: initial != null ? base.minute : 0,
    ),
  );
  if (time == null) return null;
  return DateTimeUtils.fromBusinessParts(
    date.year,
    date.month,
    date.day,
    time.hour,
    time.minute,
  );
}

Future<void> openUrl(BuildContext context, Uri uri) async {
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    showSnack(context, 'Couldn’t open that on this device.', error: true);
  }
}

Uri mapsUri(double lat, double lng) =>
    Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');


/// A custom lesson period. Times are UTC instants interpreted in Europe/London.
class LessonTimeRange {
  const LessonTimeRange(this.start, this.end);
  final DateTime start;
  final DateTime end;
}

class _InstructorSlotLookup {
  const _InstructorSlotLookup(this.slots, this.excludedReasons);
  final Map<String, LessonTimeRange> slots;
  final Map<String, int> excludedReasons;
}

const _unavailableReasonLabels = <String, String>{
  'outside_hours': 'outside working hours',
  'blocked': 'blocked periods',
  'overlap': 'approved or active lessons',
  'travel_before': 'insufficient travel time',
  'travel_after': 'insufficient travel time',
  'in_past': 'times already passed',
  'too_soon': 'booking notice period',
  'too_far_ahead': 'booking horizon',
  'misaligned': 'time configuration',
};

/// Admin-only lesson time chooser.
///
/// First selects the business date, then requests the genuinely available
/// standard lesson slots from the server (working hours, blocks, occupying
/// bookings and travel time). The current booking is excluded when moving.
/// Custom time is always offered as an admin-only flexible scheduling path:
/// its conflicts are checked (and may be explicitly overridden) on save.
Future<LessonTimeRange?> pickLessonTimeRange(
    BuildContext context, {
      DateTime? initialStart,
      DateTime? initialEnd,
      required FunctionsClient functions,
      required PickupLocation pickup,
      String? excludeBookingId,
    }) async {
  final today = DateTimeUtils.todayBusiness();
  final earliest = today.subtract(const Duration(days: 1));
  final latest = today.add(const Duration(days: 400));
  final originalBusiness = initialStart == null
      ? today.add(const Duration(days: 1))
      : DateTimeUtils.toBusiness(initialStart);
  final preferred = DateTime(
    originalBusiness.year,
    originalBusiness.month,
    originalBusiness.day,
  );
  final safeInitial = preferred.isBefore(earliest)
      ? earliest
      : (preferred.isAfter(latest) ? latest : preferred);

  // The date is chosen BEFORE any time choices are displayed.
  final date = await showDatePicker(
    context: context,
    initialDate: safeInitial,
    firstDate: earliest,
    lastDate: latest,
    helpText: 'Choose lesson date',
  );
  if (date == null || !context.mounted) return null;

  // Always fetch from Cloud Functions; NEVER display all five slots when the
  // lookup fails. The server is the authority on availability.
  Future<_InstructorSlotLookup> fetchSlots() async {
    final response = await functions.call('getInstructorAvailableSlots', {
      'date': DateTimeUtils.keyOfDate(date),
      'pickupLatitude': pickup.lat,
      'pickupLongitude': pickup.lng,
      if (excludeBookingId != null) 'excludeBookingId': excludeBookingId,
    });

    // Fail visibly (with a Retry option) if an outdated function or a malformed
    // response is returned. Never mistake a failed lookup for "0 free slots".
    final raw = response['slots'];
    final diagnostics = response['diagnostics'];
    if (raw is! List || diagnostics is! List || diagnostics.length != 5) {
      throw const FormatException('Instructor availability response is outdated.');
    }

    final available = <String, LessonTimeRange>{};
    for (final item in raw) {
      if (item is! Map) throw const FormatException('Invalid slot response.');
      final slot = Map<String, dynamic>.from(item);
      final id = slot['slotId'];
      if (id is! String ||
          !standardAdminSlots.any((standard) => standard.id == id) ||
          available.containsKey(id)) {
        throw const FormatException('Invalid standard slot identifier.');
      }
      final start = DateTime.parse(slot['start'] as String).toUtc();
      final end = DateTime.parse(slot['end'] as String).toUtc();
      final local = DateTimeUtils.toBusiness(start);
      if (DateTimeUtils.dateKey(start) != DateTimeUtils.keyOfDate(date) ||
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}' != id ||
          end.difference(start).inMinutes != 120) {
        throw const FormatException('Inconsistent standard slot from server.');
      }
      available[id] = LessonTimeRange(start, end);
    }

    final reasons = <String, int>{};
    var availableDiagnosticsCount = 0;
    for (final item in diagnostics) {
      if (item is! Map) throw const FormatException('Invalid slot diagnostics.');
      final diagnostic = Map<String, dynamic>.from(item);
      final id = diagnostic['slotId'];
      if (id is! String ||
          !standardAdminSlots.any((standard) => standard.id == id)) {
        throw const FormatException('Invalid slot diagnostics.');
      }
      if (diagnostic['available'] == true) {
        availableDiagnosticsCount++;
      } else {
        final reason = diagnostic['reason']?.toString() ?? 'unavailable';
        reasons[reason] = (reasons[reason] ?? 0) + 1;
      }
      debugPrint('[Instructor slots] $id: '
          '${diagnostic['available'] == true ? 'available' : diagnostic['reason']}');
    }
    if (availableDiagnosticsCount != available.length ||
        reasons.values.fold<int>(0, (total, count) => total + count) +
            availableDiagnosticsCount != 5) {
      throw const FormatException('Inconsistent slot availability response.');
    }
    debugPrint('[Instructor slots] working hours: ${response['workingHours']}');
    return _InstructorSlotLookup(available, reasons);
  }

  // Cancelling a custom time picker returns to the choices for the same date.
  while (context.mounted) {
    var availability = fetchSlots();
    final choice = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Select available lesson time'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateTimeUtils.formatPlainShort(date),
                    style: Theme.of(dialogContext).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text('Available standard two-hour slots'),
                  const SizedBox(height: 10),
                  FutureBuilder<_InstructorSlotLookup>(
                    future: availability,
                    builder: (dialogContext, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.all(14),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      if (snap.hasError) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Could not load available slots.'),
                            TextButton.icon(
                              onPressed: () => refresh(() {
                                availability = fetchSlots();
                              }),
                              icon: const Icon(Icons.refresh),
                              label: const Text('Try again'),
                            ),
                          ],
                        );
                      }
                      final lookup = snap.data!;
                      final available = lookup.slots;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (available.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text('No standard slots available on this date.'),
                            ),
                          for (final preset in standardAdminSlots)
                            if (available.containsKey(preset.id))
                              ListTile(
                                contentPadding:
                                const EdgeInsets.symmetric(horizontal: 8),
                                dense: true,
                                leading: const Icon(Icons.schedule_outlined),
                                title: Text(preset.label),
                                trailing: _isSelectedSlot(
                                  initialStart,
                                  initialEnd,
                                  date,
                                  preset.hour,
                                  preset.minute,
                                )
                                    ? const Icon(Icons.check_circle_outline)
                                    : const Icon(Icons.chevron_right),
                                onTap: () => Navigator.of(dialogContext).pop(
                                  standardAdminSlots.indexOf(preset),
                                ),
                              ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () => refresh(() {
                                availability = fetchSlots();
                              }),
                              icon: const Icon(Icons.refresh),
                              label: const Text('Refresh availability'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.edit_calendar_outlined),
                    title: const Text('Custom time'),
                    subtitle: const Text('Enter any start and finish time'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(dialogContext).pop(
                      standardAdminSlots.length,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );

    if (choice == null || !context.mounted) return null;
    if (choice < standardAdminSlots.length) {
      final preset = standardAdminSlots[choice];
      final start = DateTimeUtils.fromBusinessParts(
        date.year, date.month, date.day, preset.hour, preset.minute,
      );
      return LessonTimeRange(start, start.add(const Duration(hours: 2)));
    }

    final custom = await _pickCustomLessonTime(
      context,
      date: date,
      initialStart: initialStart,
      initialEnd: initialEnd,
    );
    if (custom != null) return custom;
  }
  return null;
}

/// Slots are in Europe/London local time, NOT device-local time.
const standardAdminSlots = <({String id, int hour, int minute, String label})>[
  (id: '07:00', hour: 7, minute: 0, label: '7:00 AM – 9:00 AM'),
  (id: '09:15', hour: 9, minute: 15, label: '9:15 AM – 11:15 AM'),
  (id: '11:30', hour: 11, minute: 30, label: '11:30 AM – 1:30 PM'),
  (id: '13:45', hour: 13, minute: 45, label: '1:45 PM – 3:45 PM'),
  (id: '16:00', hour: 16, minute: 0, label: '4:00 PM – 6:00 PM'),
];

bool _isSelectedSlot(
    DateTime? initialStart,
    DateTime? initialEnd,
    DateTime date,
    int hour,
    int minute,
    ) {
  if (initialStart == null || initialEnd == null) return false;
  final local = DateTimeUtils.toBusiness(initialStart);
  return local.year == date.year &&
      local.month == date.month &&
      local.day == date.day &&
      local.hour == hour &&
      local.minute == minute &&
      initialEnd.difference(initialStart).inMinutes == 120;
}

Future<LessonTimeRange?> _pickCustomLessonTime(
    BuildContext context, {
      required DateTime date,
      DateTime? initialStart,
      DateTime? initialEnd,
    }) async {
  final previousStart = initialStart == null
      ? null
      : DateTimeUtils.toBusiness(initialStart);
  final previousEnd = initialEnd == null
      ? null
      : DateTimeUtils.toBusiness(initialEnd);
  final proposedStart = await showTimePicker(
    context: context,
    helpText: 'Custom lesson START time',
    initialEntryMode: TimePickerEntryMode.input,
    initialTime: TimeOfDay(
      hour: previousStart?.hour ?? 9,
      minute: previousStart?.minute ?? 0,
    ),
  );
  if (proposedStart == null || !context.mounted) return null;

  final start = DateTimeUtils.fromBusinessParts(
    date.year, date.month, date.day,
    proposedStart.hour, proposedStart.minute,
  );
  final sameStartTime = previousStart?.hour == proposedStart.hour &&
      previousStart?.minute == proposedStart.minute;
  final suggestedEnd = DateTimeUtils.toBusiness(
    start.add(const Duration(hours: 2)),
  );
  final proposedEnd = await showTimePicker(
    context: context,
    helpText: 'Custom lesson FINISH time',
    initialEntryMode: TimePickerEntryMode.input,
    initialTime: TimeOfDay(
      hour: sameStartTime && previousEnd != null
          ? previousEnd.hour
          : suggestedEnd.hour,
      minute: sameStartTime && previousEnd != null
          ? previousEnd.minute
          : suggestedEnd.minute,
    ),
  );
  if (proposedEnd == null || !context.mounted) return null;

  final end = DateTimeUtils.fromBusinessParts(
    date.year, date.month, date.day,
    proposedEnd.hour, proposedEnd.minute,
  );
  final minutes = end.difference(start).inMinutes;
  if (minutes < 15 || minutes > 720) {
    showSnack(
      context,
      'Finish time must be 15 minutes to 12 hours after start, on the same day.',
      error: true,
    );
    return null;
  }
  return LessonTimeRange(start, end);
}