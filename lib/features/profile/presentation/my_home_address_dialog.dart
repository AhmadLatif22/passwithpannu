import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/domain/app_user.dart';
import '../../availability/domain/slot.dart';
import '../../availability/presentation/pickup_field.dart';

/// Lets a student add, change or remove their own saved home address (the default
/// pickup address). Saved through the `updateMyHomeAddress` Cloud Function.
Future<void> showMyHomeAddressDialog(
    BuildContext context, {
      required AppUser user,
    }) => showDialog<void>(
  context: context,
  builder: (_) => _MyHomeAddressDialog(user: user),
);

class _MyHomeAddressDialog extends ConsumerStatefulWidget {
  const _MyHomeAddressDialog({required this.user});
  final AppUser user;

  @override
  ConsumerState<_MyHomeAddressDialog> createState() =>
      _MyHomeAddressDialogState();
}

class _MyHomeAddressDialogState extends ConsumerState<_MyHomeAddressDialog> {
  late final PickupLocation? _initial = widget.user.hasHomeAddress
      ? PickupLocation(
    address: widget.user.homeAddress!,
    lat: widget.user.homeLat!,
    lng: widget.user.homeLng!,
  )
      : null;
  late PickupLocation? _picked = _initial;
  bool _busy = false;

  final _functions = FirebaseFunctions.instanceFor(region: 'europe-west2');

  Future<void> _run(Map<String, dynamic> payload, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _functions.httpsCallable('updateMyHomeAddress').call(payload);
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not save your address.')),
      );
    } catch (_) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save your address. Please try again.')),
      );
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
                'This is your default pickup address for lessons. You can still '
                    'choose a different address for any individual lesson.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              PickupAutocompleteField(
                label: 'Home address',
                hint: 'Start typing your street or postcode',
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