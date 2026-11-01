import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/availability_slot.dart';
import '../../../core/widgets/dialogs.dart';
import '../../../core/widgets/primary_button.dart';
import '../../availability/domain/slot.dart';
import '../../availability/presentation/availability_providers.dart';
import '../../bookings/domain/booking.dart';
import '../../settings/data/settings_repository.dart';
import '../domain/booking_request.dart';
import 'request_providers.dart';

/// Student change/cancellation request. A change request never moves a lesson:
/// only the instructor's subsequent approval can do that.
Future<void> showRequestSheet(
  BuildContext context,
  Booking booking,
  RequestType type,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
    ),
    builder: (_) => _RequestSheet(booking: booking, type: type),
  );
}

class _RequestSheet extends ConsumerStatefulWidget {
  const _RequestSheet({required this.booking, required this.type});
  final Booking booking;
  final RequestType type;

  @override
  ConsumerState<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends ConsumerState<_RequestSheet> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  DateTime? _date;
  Slot? _selectedSlot;
  bool _busy = false;
  String? _error;

  bool get _isCancel => widget.type == RequestType.cancel;

  /// Restrict selection to the five standard two-hour starts in London time.
  /// The server is authoritative about availability; this is an extra UI guard.
  static bool _isStandardSlot(Slot slot, String dateKey) {
    final local = DateTimeUtils.toBusiness(slot.start);
    const startMinutes = {420, 555, 690, 825, 960};
    return DateTimeUtils.dateKey(slot.start) == dateKey &&
        startMinutes.contains(local.hour * 60 + local.minute) &&
        slot.end.difference(slot.start) == const Duration(hours: 2);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateTimeUtils.todayBusiness();
    final settings = ref.read(settingsProvider).valueOrNull;
    final maxDays = settings?.maxAdvanceBookingDays ?? 90;
    final last = today.add(Duration(days: maxDays));
    final suggested = today.add(const Duration(days: 3));
    final initial = _date ?? (suggested.isAfter(last) ? last : suggested);
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: last,
    );
    if (date != null && mounted) {
      setState(() {
        if (_date != date) _selectedSlot = null;
        _date = date;
        _error = null;
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final date = _date;
    final chosen = _selectedSlot;
    if (!_isCancel && (date == null || chosen == null)) {
      setState(() => _error = 'Select a date and an available standard slot.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_isCancel) {
        final dateKey = DateTimeUtils.keyOfDate(date!);
        // Recheck availability when Submit is tapped; slots may have changed
        // since this sheet was first opened.
        final latest = await ref.read(availabilityRepositoryProvider).rescheduleSlots(
          bookingId: widget.booking.id,
          dateKey: dateKey,
        );
        if (!latest.any((s) => s == chosen)) {
          ref.invalidate(rescheduleAvailableSlotsProvider(
            RescheduleSlotQuery(widget.booking.id, dateKey),
          ));
          if (mounted) {
            setState(() {
              _selectedSlot = null;
              _error = 'That slot is no longer available. Please choose another.';
            });
          }
          return;
        }
      }
      await ref.read(requestRepositoryProvider).create(
        bookingId: widget.booking.id,
        type: widget.type,
        reason: _reason.text,
        preferredStart: _isCancel ? null : chosen!.start,
      );
      if (!mounted) return;
      Navigator.pop(context);
      showSnack(
        context,
        'Request sent. Your lesson stays as booked until it’s reviewed.',
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = AppFailure.from(e).message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final dateKey = _date == null ? null : DateTimeUtils.keyOfDate(_date!);
    final query = dateKey == null ? null : RescheduleSlotQuery(widget.booking.id, dateKey);
    final available = !_isCancel && query != null
        ? ref.watch(rescheduleAvailableSlotsProvider(query))
        : null;
    final slots = available?.valueOrNull
            ?.where((s) => _isStandardSlot(s, dateKey!))
            .toList()
          ?..sort((a, b) => a.start.compareTo(b.start));
    final canSubmit = _isCancel ||
        (_selectedSlot != null &&
            slots != null &&
            slots.contains(_selectedSlot));

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isCancel ? 'Request cancellation' : 'Request a change',
                style: t.headlineMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Lesson: ${DateTimeUtils.formatDateTime(widget.booking.start)}. '
                '${_isCancel ? 'Your instructor will review this and confirm.' : 'Choose an available two-hour slot. Your instructor must approve any change.'}',
                style: t.bodyMedium,
              ),
              if (!_isCancel) ...[
                const SizedBox(height: AppSpacing.md),
                Text('Preferred new date', style: t.titleSmall),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickDate,
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(_date == null
                      ? 'Choose date'
                      : DateTimeUtils.formatPlainShort(_date!)),
                ),
                const SizedBox(height: AppSpacing.md),
                Text('Available standard time slots', style: t.titleSmall),
                const SizedBox(height: 8),
                if (available == null)
                  const Text('Select a date to see available slots.')
                else
                  available.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (error, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Could not load available slots.'),
                        TextButton.icon(
                          onPressed: _busy ? null : () => ref.invalidate(
                            rescheduleAvailableSlotsProvider(query!),
                          ),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                    data: (_) => slots == null || slots.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text('No slots available for this date. Please select another date.'),
                          )
                        : Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: [
                              for (final slot in slots)
                                AvailabilitySlot(
                                  start: slot.start,
                                  end: slot.end,
                                  selected: slot == _selectedSlot,
                                  onTap: _busy ? () {} : () => setState(() {
                                    _selectedSlot = slot;
                                    _error = null;
                                  }),
                                ),
                            ],
                          ),
                  ),
              ],
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _reason,
                maxLines: 3,
                maxLength: 500,
                decoration: InputDecoration(
                  labelText: _isCancel ? 'Reason (required)' : 'Message (optional)',
                ),
                validator: _isCancel
                    ? (value) => (value ?? '').trim().length < 5
                        ? 'Please add a short reason'
                        : null
                    : null,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    style: t.bodyMedium?.copyWith(color: AppColors.error),
                  ),
                ),
              PrimaryButton(
                label: _isCancel
                    ? 'Send cancellation request'
                    : 'Send change request',
                isLoading: _busy,
                onPressed: canSubmit ? _submit : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
