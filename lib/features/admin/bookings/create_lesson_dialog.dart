import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/primary_button.dart';
import '../../auth/domain/app_user.dart';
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

  /// The selected student's saved home address: the default pickup.
  PickupLocation? _home;

  /// Distinct pickups from this student's earlier lessons (quick picks).
  List<PickupLocation> _previous = const [];
  String? _defaultsFor; // student the defaults above were applied for
  bool _saveAsHome = false;

  @override
  void initState() {
    super.initState();
    _studentId = widget.studentId;
  }

  /// Remembers the pickup as the student's home address (best effort: the lesson
  /// itself is already created, so a failure here must never block it).
  Future<void> _saveHomeAddress(String uid, PickupLocation p) async {
    try {
      await ref.read(functionsClientProvider).call('setStudentHomeAddress', {
        'uid': uid,
        'address': p.address,
        'latitude': p.lat,
        'longitude': p.lng,
      });
    } catch (_) {}
  }

  /// Applied once per selected student: the saved home address becomes the default
  /// pickup (even before their first lesson); earlier pickups are offered as chips.
  Future<void> _applyStudentDefaults(AppUser s) async {
    if (!mounted || _studentId != s.uid) return;
    final home = s.hasHomeAddress
        ? PickupLocation(
      address: s.homeAddress!,
      lat: s.homeLat!,
      lng: s.homeLng!,
    )
        : null;
    setState(() {
      _home = home;
      _pickup = home;
      _period = null;
      _previous = const [];
      _saveAsHome = false;
    });
    final previous = await _loadPrevious(s.uid, exclude: home);
    if (!mounted || _studentId != s.uid) return;
    setState(() => _previous = previous);
  }

  Future<List<PickupLocation>> _loadPrevious(
      String uid, {
        PickupLocation? exclude,
      }) async {
    try {
      final bookings = await ref
          .read(bookingRepositoryProvider)
          .watchForStudent(uid)
          .first;
      final sorted = [...bookings]..sort((a, b) => b.start.compareTo(a.start));
      final seen = <String>{
        if (exclude != null) exclude.address.trim().toLowerCase(),
      };
      final out = <PickupLocation>[];
      for (final b in sorted) {
        final a = b.pickupAddress.trim();
        if (a.isEmpty || b.pickupLat == 0 || b.pickupLng == 0) continue;
        if (seen.add(a.toLowerCase())) {
          out.add(PickupLocation(address: a, lat: b.pickupLat, lng: b.pickupLng));
        }
        if (out.length >= 4) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  void _usePickup(PickupLocation l) => setState(() {
    _pickup = l;
    _period = null; // Recheck availability when pickup changes.
  });

  Widget _pickupChip(PickupLocation l, {bool home = false}) => ChoiceChip(
    avatar: Icon(home ? Icons.home_outlined : Icons.history, size: 16),
    label: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Text(
        home ? 'Home · ${l.address}' : l.address,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    selected: _pickup == l,
    onSelected: _busy ? null : (_) => _usePickup(l),
  );

  Future<void> _create() async {
    final studentId = _studentId!;
    final pickup = _pickup!;
    final saveHome = _saveAsHome && _home == null;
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
    if (ok && saveHome) await _saveHomeAddress(studentId, pickup);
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
    final student = students.where((s) => s.uid == _studentId).firstOrNull;
    if (student != null && _defaultsFor != student.uid) {
      _defaultsFor = student.uid;
      WidgetsBinding.instance.addPostFrameCallback(
            (_) => _applyStudentDefaults(student),
      );
    }
    final tt = Theme.of(context).textTheme;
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
            onChanged: _busy
                ? null
                : (v) => setState(() {
              _studentId = v;
              _pickup = null;
              _period = null;
              _home = null;
              _previous = const [];
              _saveAsHome = false;
            }),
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
          if (_home != null || _previous.isNotEmpty) ...[
            Text('Pickup location', style: tt.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_home != null) _pickupChip(_home!, home: true),
                for (final l in _previous) _pickupChip(l),
              ],
            ),
            const SizedBox(height: 12),
          ],
          PickupAutocompleteField(
            initial: _pickup,
            onSelected: _usePickup,
            onCleared: () => setState(() {
              _pickup = null;
              _period = null;
            }),
          ),
          if (_studentId != null) ...[
            const SizedBox(height: 4),
            Text(
              _home == null
                  ? 'No home address is saved for this student yet.'
                  : _pickup == null
                  ? 'Choose the pickup address for this lesson.'
                  : _pickup == _home
                  ? 'Using the student’s saved home address. Search for a different address to change it for this lesson only.'
                  : 'Different from the saved home address: this lesson only.',
              style: tt.bodySmall,
            ),
          ],
          if (_studentId != null && _home == null && _pickup != null)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _saveAsHome,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _saveAsHome = v ?? false),
              title: const Text('Save as this student’s home address'),
              subtitle: const Text('It will pre-fill the pickup next time.'),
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