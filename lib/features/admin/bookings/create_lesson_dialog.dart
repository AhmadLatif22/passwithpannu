import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/primary_button.dart';
import '../../availability/domain/slot.dart';
import '../../availability/presentation/pickup_field.dart';
import '../../bookings/domain/lesson_type.dart';
import '../../bookings/presentation/booking_providers.dart';
import '../shared/admin_actions.dart';
import '../shared/admin_providers.dart';

Future<void> showCreateLessonDialog(
  BuildContext context, {
  String? studentId,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: _CreateLesson(studentId: studentId),
    ),
  ),
);

class _CreateLesson extends ConsumerStatefulWidget {
  const _CreateLesson({this.studentId});
  final String? studentId;
  @override
  ConsumerState<_CreateLesson> createState() => _CreateLessonState();
}

class _CreateLessonState extends ConsumerState<_CreateLesson> {
  String? _studentId;
  LessonType _type = LessonType.manual;
  LessonTimeRange? _period;
  PickupLocation? _pickup;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _studentId = widget.studentId;
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    final ok = await runAdminAction(
      context,
      (override) => ref
          .read(bookingRepositoryProvider)
          .adminCreate(
            studentId: _studentId!,
            lessonType: _type,
            start: _period!.start,
            end: _period!.end,
            pickup: _pickup!,
            override: override,
          ),
      success: 'Lesson created. The student has been notified.',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final students = ref.watch(adminStudentsProvider).valueOrNull ?? const [];
    final ready = _studentId != null && _period != null && _pickup != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Add a lesson',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<String>(
            initialValue: _studentId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Student',
              prefixIcon: Icon(Icons.person_outline),
            ),
            items: [
              for (final s in students)
                DropdownMenuItem(
                  value: s.uid,
                  child: Text(
                    '${s.fullName} · ${s.email}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _busy ? null : (v) => setState(() => _studentId = v),
          ),
          const SizedBox(height: 14),
          SegmentedButton<LessonType>(
            segments: [
              for (final t in LessonType.values)
                ButtonSegment(value: t, label: Text(t.label)),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 14),
          PickupAutocompleteField(
            onSelected: (location) => setState(() {
              _pickup = location;
              _period = null; // Recheck availability when pickup changes.
            }),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _busy || _pickup == null
                ? null
                : () async {
                    final period = await pickLessonTimeRange(
                      context,
                      initialStart: _period?.start,
                      initialEnd: _period?.end,
                      functions: ref.read(functionsClientProvider),
                      pickup: _pickup!,
                    );
                    if (period != null) setState(() => _period = period);
                  },
            icon: const Icon(Icons.event_outlined),
            label: Text(
              _period == null
                  ? (_pickup == null
                      ? 'Select pickup first to check available slots'
                      : 'Choose date and available lesson time')
                  : '${DateTimeUtils.formatLongDate(_period!.start)} · ${DateTimeUtils.formatRange(_period!.start, _period!.end)}',
            ),
          ),
          if (_period != null) ...[
            const SizedBox(height: 8),
            Text(
              'Tap to choose an available standard slot or enter a custom time. Custom times can trigger a conflict warning.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: 'Create lesson',
            isLoading: _busy,
            onPressed: ready ? _create : null,
          ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
