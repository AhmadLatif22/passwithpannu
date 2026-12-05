import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/domain/app_user.dart';
import '../../availability/domain/slot.dart';
import '../../availability/presentation/pickup_field.dart';

/// Add, change or remove a student's saved home address. It becomes the default
/// pickup when the instructor adds a lesson, and can still be changed per lesson.
Future<void> showHomeAddressDialog(
    BuildContext context, {
      required AppUser student,
    }) => showDialog<void>(
  context: context,
  builder: (_) => _HomeAddressDialog(student: student),
);

class _HomeAddressDialog extends ConsumerStatefulWidget {
  const _HomeAddressDialog({required this.student});
  final AppUser student;

  @override
  ConsumerState<_HomeAddressDialog> createState() => _HomeAddressDialogState();
}

class _HomeAddressDialogState extends ConsumerState<_HomeAddressDialog> {
  late final PickupLocation? _initial = widget.student.hasHomeAddress
      ? PickupLocation(
    address: widget.student.homeAddress!,
    lat: widget.student.homeLat!,
    lng: widget.student.homeLng!,
  )
      : null;
  late PickupLocation? _picked = _initial;
  bool _busy = false;

  final _functions = FirebaseFunctions.instanceFor(region: 'europe-west2');

  Future<void> _run(Map<String, dynamic> payload, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _functions.httpsCallable('setStudentHomeAddress').call({
        'uid': widget.student.uid,
        ...payload,
      });
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not save the address.')),
      );
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    return AlertDialog(
      title: const Text('Home address'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Used as the default pickup address when you add a lesson for '
                    '${widget.student.firstName}. You can still change the address '
                    'for any individual lesson.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              PickupAutocompleteField(
                label: 'Home address',
                hint: 'Start typing the street or postcode',
                initial: _initial,
                onSelected: (l) => setState(() => _picked = l),
                onCleared: () => setState(() => _picked = null),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (_initial != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _run({'clear': true}, 'Home address removed'),
            child: const Text('Remove'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || picked == null || picked == _initial
              ? null
              : () => _run({
            'address': picked.address,
            'latitude': picked.lat,
            'longitude': picked.lng,
          }, 'Home address saved'),
          child: Text(_busy ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}