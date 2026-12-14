import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/dialogs.dart';
import '../../auth/domain/app_user.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../bookings/domain/booking.dart';
import '../../bookings/domain/booking_status.dart';
import '../shared/admin_providers.dart';

/// Pickup is always 1 hour before the test (keep in sync with
/// functions/src/services/driving_test.ts).
const _pickupLead = Duration(hours: 1);

/// Optional manual diary block: starts at pickup (1 hour before the test) and lasts
/// 3 or 3.5 hours. It is stored as a normal availability block with the id
/// `test_<testId>`, so it behaves exactly like any other blocked time.
const _blockChoices = <double>[3.0, 3.5];
String _blockId(String testId) => 'test_$testId';
String _hoursLabel(double h) => h == h.roundToDouble() ? '${h.toInt()} hours' : '${h.floor()}½ hours';

/// Driving tests: the instructor records a student's official test (student,
/// test centre, date and time). Automatic: pickup time = 1 hour before the test,
/// and a short reminder (test time, pickup time, bring the provisional licence) at
/// 6 pm the evening before, or straight away if saved after that moment
/// (Cloud Function `notifyDrivingTestSaved`). Blocking the diary is a manual,
/// optional choice made here.
///
/// The Firestore document stores the Firebase `uid` in `studentId` because the
/// reminder + account-deletion functions query on it.
class DrivingTestsPage extends ConsumerStatefulWidget {
  const DrivingTestsPage({super.key});
  @override
  ConsumerState<DrivingTestsPage> createState() => _DrivingTestsPageState();
}

class _DrivingTestsPageState extends ConsumerState<DrivingTestsPage> {
  final _scroll = ScrollController();
  final _centre = TextEditingController();

  // Create mode: the student chosen from the list.
  AppUser? _student;

  // Edit mode: the test being edited (student is fixed).
  String? _editingId;
  String? _editingUid;
  String? _editingName;
  String? _editingEmail;

  DateTime? _testAt; // UTC instant
  bool _saving = false;

  // Optional manual diary block for this test.
  bool _blockOn = false;
  double _blockHours = 3.0;

  /// Bumped to rebuild the student field (after save, or entering edit).
  int _formKey = 0;

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _upcoming = () {
    final today = DateTimeUtils.todayBusiness();
    return FirebaseFirestore.instance
        .collection('drivingTests')
        .where(
      'testAt',
      isGreaterThanOrEqualTo: Timestamp.fromDate(
        DateTimeUtils.startOfBusinessDay(today.year, today.month, today.day),
      ),
    )
        .orderBy('testAt')
        .snapshots();
  }();

  /// Recently used test centres, offered as one-tap chips.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _recent =
  FirebaseFirestore.instance
      .collection('drivingTests')
      .orderBy('testAt', descending: true)
      .limit(40)
      .snapshots();

  bool get _isEditing => _editingId != null;
  String? get _uid => _isEditing ? _editingUid : _student?.uid;
  String? get _name => _isEditing ? _editingName : _student?.fullName;

  @override
  void dispose() {
    _scroll.dispose();
    _centre.dispose();
    super.dispose();
  }

  void _snack(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  // ── Test date + time ────────────────────────────────────────────────────

  /// The official test time is fixed by the test centre, so the instructor
  /// enters the exact date and time (Europe/London).
  Future<void> _chooseTestDateTime() async {
    final today = DateTimeUtils.todayBusiness();
    final currentLocal =
    _testAt == null ? null : DateTimeUtils.toBusiness(_testAt!);

    final day = await showDatePicker(
      context: context,
      firstDate: today.subtract(const Duration(days: 1)),
      lastDate: today.add(const Duration(days: 730)),
      initialDate: currentLocal == null
          ? today
          : DateTime(currentLocal.year, currentLocal.month, currentLocal.day),
      helpText: 'Choose test date',
    );
    if (day == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      helpText: 'Test time (UK time)',
      initialEntryMode: TimePickerEntryMode.input,
      initialTime: currentLocal == null
          ? const TimeOfDay(hour: 10, minute: 0)
          : TimeOfDay(hour: currentLocal.hour, minute: currentLocal.minute),
    );
    if (time == null || !mounted) return;

    setState(
          () => _testAt = DateTimeUtils.fromBusinessParts(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  // ── Manual diary block ──────────────────────────────────────────────────

  DateTime _blockStart(DateTime testAt) => testAt.subtract(_pickupLead);
  DateTime _blockEnd(DateTime testAt, double hours) =>
      _blockStart(testAt).add(Duration(minutes: (hours * 60).round()));

  String _blockRange(DateTime testAt, double hours) =>
      '${DateTimeUtils.formatTime(_blockStart(testAt))} – ${DateTimeUtils.formatTime(_blockEnd(testAt, hours))}';

  /// Creates or moves the block for a test (idempotent: one block per test).
  Future<void> _writeBlock({
    required String testId,
    required DateTime testAt,
    required double hours,
    required String name,
  }) async {
    final uid = ref.read(currentUidProvider);
    if (uid == null) throw StateError('Not signed in');
    await FirebaseFirestore.instance
        .collection('availability_blocks')
        .doc(_blockId(testId))
        .set({
      'id': _blockId(testId),
      'startDateTime': Timestamp.fromDate(_blockStart(testAt).toUtc()),
      'endDateTime': Timestamp.fromDate(_blockEnd(testAt, hours).toUtc()),
      'reason': 'Driving test · $name',
      'createdBy': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _deleteBlock(String testId) => FirebaseFirestore.instance
      .collection('availability_blocks')
      .doc(_blockId(testId))
      .delete();

  /// Asks 3 hours or 3½ hours.
  Future<double?> _askBlockHours() => showDialog<double>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Block the diary'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text('Starts 1 hour before the test. How long should it block?'),
        ),
        for (final h in _blockChoices)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, h),
            child: Text(_hoursLabel(h)),
          ),
      ],
    ),
  );

  /// "Block diary" on a saved test.
  Future<void> _blockSaved(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final testAt = (doc.data()['testAt'] as Timestamp?)?.toDate().toUtc();
    if (testAt == null) return;
    final hours = await _askBlockHours();
    if (hours == null || !mounted) return;
    final name = ((doc.data()['studentName'] as String?) ?? 'Student').trim();
    try {
      await _writeBlock(testId: doc.id, testAt: testAt, hours: hours, name: name);
      await doc.reference.update({'blockHours': hours});
      if (mounted) _snack('Diary blocked ${_blockRange(testAt, hours)}');
    } catch (e) {
      if (mounted) _snack('Could not block the diary: $e');
    }
  }

  /// "Unblock" on a saved test.
  Future<void> _unblockSaved(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    try {
      await _deleteBlock(doc.id);
      await doc.reference.update({'blockHours': FieldValue.delete()});
      if (mounted) _snack('Diary unblocked');
    } catch (e) {
      if (mounted) _snack('Could not unblock the diary: $e');
    }
  }

  // ── Save (create or update) ─────────────────────────────────────────────

  Future<void> _save() async {
    final uid = _uid;
    final testAt = _testAt;
    final centre = _centre.text.trim();

    if (uid == null) {
      _snack('Select a student from the list');
      return;
    }
    if (centre.isEmpty) {
      _snack('Enter the test centre');
      return;
    }
    if (testAt == null) {
      _snack('Choose the test date and time');
      return;
    }
    if (testAt.isBefore(DateTime.now().toUtc())) {
      _snack('The test time is in the past');
      return;
    }

    // When blocking, warn (never silently overlap) if lessons already fall in that time.
    final blockStart = _blockStart(testAt);
    final blockEnd = _blockEnd(testAt, _blockHours);
    final clashes = !_blockOn
        ? const <Booking>[]
        : (ref.read(adminBookingsProvider).valueOrNull ?? const <Booking>[])
        .where(
          (b) =>
      b.status.occupiesSlot &&
          b.start.isBefore(blockEnd) &&
          blockStart.isBefore(b.end),
    )
        .toList();
    if (clashes.isNotEmpty) {
      final times = clashes
          .map(
            (b) =>
        '${DateTimeUtils.formatTime(b.start)}–${DateTimeUtils.formatTime(b.end)}',
      )
          .join(', ');
      final ok = await confirmDialog(
        context,
        title: 'Clashes with a lesson',
        message:
        '${clashes.length == 1 ? 'A lesson' : '${clashes.length} lessons'} '
            '($times) already ${clashes.length == 1 ? 'falls' : 'fall'} in the '
            'time this test blocks '
            '(${DateTimeUtils.formatTime(blockStart)}–${DateTimeUtils.formatTime(blockEnd)}). '
            'Save the test anyway?',
        confirmLabel: 'Save anyway',
        cancelLabel: 'Go back',
      );
      if (!ok || !mounted) return;
    }

    final fields = <String, dynamic>{
      'testCentre': centre,
      'testAt': Timestamp.fromDate(testAt),
      // Always one hour before the test (shown in the reminder + diary).
      'pickupAt': Timestamp.fromDate(blockStart),
    };

    setState(() => _saving = true);
    try {
      final col = FirebaseFirestore.instance.collection('drivingTests');
      if (_isEditing) {
        final id = _editingId!;
        if (_blockOn) {
          await _writeBlock(
            testId: id,
            testAt: testAt,
            hours: _blockHours,
            name: _name ?? 'Student',
          );
        } else {
          await _deleteBlock(id);
        }
        await col.doc(id).update({
          ...fields,
          'blockHours': _blockOn ? _blockHours : FieldValue.delete(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        final s = _student!;
        final created = await col.add({
          'studentId': s.uid,
          'studentEmail': s.email,
          'studentName': s.fullName,
          ...fields,
          'status': 'scheduled',
          'createdAt': FieldValue.serverTimestamp(),
        });
        if (_blockOn) {
          await _writeBlock(
            testId: created.id,
            testAt: testAt,
            hours: _blockHours,
            name: s.fullName,
          );
          await created.update({'blockHours': _blockHours});
        }
      }
      if (!mounted) return;
      _snack(
        _isEditing
            ? 'Driving test updated'
            : 'Driving test saved for ${_name ?? 'student'}',
      );
      _resetForm();
    } catch (e) {
      if (mounted) _snack('Could not save test: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _resetForm() => setState(() {
    _student = null;
    _editingId = null;
    _editingUid = null;
    _editingName = null;
    _editingEmail = null;
    _centre.clear();
    _testAt = null;
    _blockOn = false;
    _blockHours = 3.0;
    _formKey++;
  });

  // ── Edit / cancel from the list ─────────────────────────────────────────

  void _startEdit(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    final uid = (d['studentId'] as String?) ?? '';
    final students = ref.read(adminStudentsProvider).valueOrNull ?? const [];
    final match = students.where((s) => s.uid == uid);

    setState(() {
      _student = null;
      _editingId = doc.id;
      _editingUid = uid;
      _editingName =
          (d['studentName'] as String?) ??
              (match.isEmpty ? 'Student' : match.first.fullName);
      _editingEmail =
          (d['studentEmail'] as String?) ??
              (match.isEmpty ? null : match.first.email);
      _testAt = (d['testAt'] as Timestamp?)?.toDate().toUtc();
      _centre.text = ((d['testCentre'] as String?) ?? '').trim();
      final saved = (d['blockHours'] as num?)?.toDouble();
      _blockOn = saved != null;
      _blockHours = saved ?? 3.0;
      _formKey++;
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _cancelTest(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
      String name,
      ) async {
    final ok = await confirmDialog(
      context,
      title: 'Cancel driving test?',
      message:
      'The test for $name will be removed from upcoming tests, any diary '
          'block for it will be removed and no reminder will be sent.',
      confirmLabel: 'Cancel test',
      cancelLabel: 'Keep test',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _deleteBlock(doc.id);
      await doc.reference.update({
        'status': 'cancelled',
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'blockHours': FieldValue.delete(),
      });
      if (!mounted) return;
      if (_editingId == doc.id) _resetForm();
      _snack('Driving test cancelled');
    } catch (e) {
      if (mounted) _snack('Could not cancel test: $e');
    }
  }

  // ── UI ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final students = ref.watch(adminStudentsProvider).valueOrNull ?? const [];
    final t = Theme.of(context).textTheme;
    final testAt = _testAt;

    return Scaffold(
      appBar: AppBar(title: const Text('Driving tests')),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: AppSpacing.md),

                  if (_isEditing) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text('Editing test', style: t.titleMedium),
                        ),
                        TextButton(
                          onPressed: _saving ? null : _resetForm,
                          child: const Text('Cancel edit'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Student',
                        prefixIcon: const Icon(Icons.person_outline),
                        helperText: _editingEmail,
                      ),
                      child: Text(_editingName ?? ''),
                    ),
                  ] else
                  // ── 1. Student (by name) ────────────────────────────
                    KeyedSubtree(
                      key: ValueKey('student-$_formKey'),
                      child: _StudentNameField(
                        students: students,
                        selected: _student,
                        enabled: !_saving,
                        onChanged: (s) => setState(() => _student = s),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),

                  // ── 2. Test centre ────────────────────────────────────
                  TextField(
                    controller: _centre,
                    enabled: !_saving,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Test centre',
                      hintText: 'e.g. Derby Driving Test Centre',
                      prefixIcon: Icon(Icons.flag_outlined),
                    ),
                  ),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _recent,
                    builder: (context, snap) {
                      final seen = <String>{};
                      final centres = <String>[];
                      for (final d in snap.data?.docs ?? const []) {
                        final c = ((d.data()['testCentre'] as String?) ?? '')
                            .trim();
                        if (c.isNotEmpty && seen.add(c.toLowerCase())) {
                          centres.add(c);
                        }
                      }
                      if (centres.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final c in centres.take(5))
                              ActionChip(
                                avatar: const Icon(Icons.history, size: 16),
                                label: Text(c),
                                onPressed: _saving
                                    ? null
                                    : () => setState(() => _centre.text = c),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── 3. Test date + time ───────────────────────────────
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _chooseTestDateTime,
                    icon: const Icon(Icons.event),
                    label: Text(
                      testAt == null
                          ? 'Choose test date and time'
                          : 'Test: ${DateTimeUtils.formatLongDate(testAt)} · ${DateTimeUtils.formatTime(testAt)}',
                    ),
                  ),

                  // ── Pickup time (automatic) ───────────────────────────
                  if (testAt != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Icon(Icons.directions_car_outlined, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Pickup: ${DateTimeUtils.formatTime(testAt.subtract(_pickupLead))} (1 hour before the test)',
                            style: t.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ],

                  // ── Manual diary block (optional) ─────────────────────
                  const SizedBox(height: AppSpacing.sm),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _blockOn,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _blockOn = v),
                    title: const Text('Block my diary for this test'),
                    subtitle: Text(
                      testAt == null
                          ? 'Optional. Starts 1 hour before the test.'
                          : _blockOn
                          ? 'Blocks ${_blockRange(testAt, _blockHours)}. Nothing can be booked then.'
                          : 'Optional. Would block ${_blockRange(testAt, _blockHours)}.',
                    ),
                  ),
                  if (_blockOn)
                    SegmentedButton<double>(
                      segments: [
                        for (final h in _blockChoices)
                          ButtonSegment<double>(
                            value: h,
                            label: Text(_hoursLabel(h)),
                          ),
                      ],
                      selected: {_blockHours},
                      onSelectionChanged: _saving
                          ? null
                          : (v) => setState(() => _blockHours = v.first),
                    ),
                  const SizedBox(height: AppSpacing.lg),

                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                        : Text(
                      _isEditing
                          ? 'Update driving test'
                          : 'Save driving test',
                    ),
                  ),

                  // ── Upcoming tests (edit / cancel) ────────────────────
                  const SizedBox(height: AppSpacing.xl),
                  const Divider(),
                  const SizedBox(height: AppSpacing.sm),
                  Text('Upcoming driving tests', style: t.titleMedium),
                  const SizedBox(height: AppSpacing.sm),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _upcoming,
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return Text(
                          'Could not load tests: ${snap.error}',
                          style: t.bodySmall,
                        );
                      }
                      if (!snap.hasData) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final docs = snap.data!.docs
                          .where((d) => d.data()['status'] == 'scheduled')
                          .toList();
                      if (docs.isEmpty) {
                        return Text(
                          'No upcoming driving tests.',
                          style: t.bodyMedium,
                        );
                      }
                      return Column(
                        children: [
                          for (final d in docs)
                            _TestCard(
                              doc: d,
                              students: students,
                              isBeingEdited: d.id == _editingId,
                              busy: _saving,
                              onEdit: () => _startEdit(d),
                              onCancel: (name) => _cancelTest(d, name),
                              onBlock: () => _blockSaved(d),
                              onUnblock: () => _unblockSaved(d),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One upcoming test with Edit / Cancel actions.
class _TestCard extends StatelessWidget {
  const _TestCard({
    required this.doc,
    required this.students,
    required this.isBeingEdited,
    required this.busy,
    required this.onEdit,
    required this.onCancel,
    required this.onBlock,
    required this.onUnblock,
  });

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final List<AppUser> students;
  final bool isBeingEdited;
  final bool busy;
  final VoidCallback onEdit;
  final ValueChanged<String> onCancel;
  final VoidCallback onBlock;
  final VoidCallback onUnblock;

  @override
  Widget build(BuildContext context) {
    final d = doc.data();
    final t = Theme.of(context).textTheme;
    final testAt = (d['testAt'] as Timestamp).toDate().toUtc();
    final uid = (d['studentId'] as String?) ?? '';
    final match = students.where((s) => s.uid == uid);
    final name =
        (d['studentName'] as String?) ??
            (match.isEmpty ? 'Student' : match.first.fullName);
    final centre = ((d['testCentre'] as String?) ?? '').trim();
    final blockHours = (d['blockHours'] as num?)?.toDouble();

    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: t.bodyMedium)),
        ],
      ),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: isBeingEdited
          ? RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).colorScheme.primary),
      )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: t.titleMedium),
            const SizedBox(height: 2),
            line(
              Icons.event,
              '${DateTimeUtils.formatLongDate(testAt)} · ${DateTimeUtils.formatTime(testAt)}',
            ),
            line(
              Icons.flag_outlined,
              centre.isEmpty ? 'No test centre (tap Edit to add one)' : centre,
            ),
            line(
              Icons.directions_car_outlined,
              'Pickup ${DateTimeUtils.formatTime(testAt.subtract(_pickupLead))}',
            ),
            if (blockHours != null)
              line(
                Icons.block,
                'Diary blocked ${DateTimeUtils.formatTime(testAt.subtract(_pickupLead))} – ${DateTimeUtils.formatTime(testAt.subtract(_pickupLead).add(Duration(minutes: (blockHours * 60).round())))} (${_hoursLabel(blockHours)})',
              ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : (blockHours == null ? onBlock : onUnblock),
                  icon: Icon(
                    blockHours == null ? Icons.block : Icons.lock_open_outlined,
                    size: 18,
                  ),
                  label: Text(blockHours == null ? 'Block diary' : 'Unblock'),
                ),
                TextButton.icon(
                  onPressed: busy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit'),
                ),
                TextButton.icon(
                  onPressed: busy ? null : () => onCancel(name),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: const Text('Cancel test'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Type-ahead field showing every active enrolled student by NAME (email shown
/// underneath to tell apart students with the same name). Tapping the field
/// lists everyone; typing filters by name or email.
class _StudentNameField extends StatelessWidget {
  const _StudentNameField({
    required this.students,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final List<AppUser> students;
  final AppUser? selected;
  final bool enabled;
  final ValueChanged<AppUser?> onChanged;

  @override
  Widget build(BuildContext context) {
    final active = students.where((s) => s.isActive).toList();
    return Autocomplete<AppUser>(
      displayStringForOption: (s) => s.fullName,
      optionsBuilder: (value) {
        final q = value.text.trim().toLowerCase();
        if (q.isEmpty) return active;
        return active.where(
              (s) =>
          s.fullName.toLowerCase().contains(q) ||
              s.email.toLowerCase().contains(q),
        );
      },
      onSelected: onChanged,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          textCapitalization: TextCapitalization.words,
          onChanged: (text) {
            // Editing the text after choosing someone drops the selection.
            if (selected != null && text != selected!.fullName) {
              onChanged(null);
            }
          },
          decoration: InputDecoration(
            labelText: 'Student',
            hintText: 'Select or search by name',
            prefixIcon: const Icon(Icons.person_outline),
            helperText: selected?.email,
            suffixIcon: selected == null
                ? const Icon(Icons.arrow_drop_down)
                : const Icon(Icons.check_circle, color: Colors.green),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280, maxWidth: 620),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final s in options)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.person_outline),
                    title: Text(s.fullName),
                    subtitle: Text(s.email),
                    onTap: () => onSelected(s),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}