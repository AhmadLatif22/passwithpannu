import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/dialogs.dart';

/// Instructor-only review UI. Cloud Functions enforce the admin claim.
class AccountDeletionAdminPage extends StatefulWidget {
  const AccountDeletionAdminPage({super.key});

  @override
  State<AccountDeletionAdminPage> createState() =>
      _AccountDeletionAdminPageState();
}

class _AccountDeletionAdminPageState extends State<AccountDeletionAdminPage> {
  final FirebaseFunctions _functions =
  FirebaseFunctions.instanceFor(region: 'europe-west2');

  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _requests = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response =
      await _functions.httpsCallable('listAccountDeletions').call();
      final data = Map<String, dynamic>.from(response.data as Map);
      final items = data['items'] as List<dynamic>? ?? [];
      if (!mounted) return;
      setState(() {
        _requests = items
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
      });
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    final uid = item['uid']?.toString() ?? '';
    if (uid.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await _functions
          .httpsCallable('inspectAccountDeletion')
          .call({'uid': uid});
      final details = Map<String, dynamic>.from(response.data as Map);
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => _AccountDeletionReviewPage(
            uid: uid,
            email: (item['email'] ?? '').toString(),
            details: details,
            functions: _functions,
          ),
        ),
      );
      if (mounted) await _refresh();
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Account deletion requests'),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        Expanded(
          child: _requests.isEmpty
              ? Center(
            child: Text(_loading
                ? 'Loading requests…'
                : 'No pending account deletion requests'),
          )
              : RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              itemCount: _requests.length,
              itemBuilder: (context, index) {
                final item = _requests[index];
                return ListTile(
                  leading: const Icon(Icons.person_remove_outlined),
                  title: Text((item['email'] ?? 'Student').toString()),
                  subtitle: Text(
                    '${item['status'] ?? 'unknown'} · ${item['requestedAt'] ?? 'Unknown date'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _loading ? null : () => _open(item),
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}

/// Opens the review screen for [uid]'s deletion request (used by the student page).
/// Returns true only if the account was permanently deleted.
Future<bool> reviewAccountDeletion(
    BuildContext context, {
      required String uid,
      required String email,
      required FirebaseFunctions functions,
    }) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    final response = await functions
        .httpsCallable('inspectAccountDeletion')
        .call({'uid': uid});
    final details = Map<String, dynamic>.from(response.data as Map);
    final deleted = await navigator.push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _AccountDeletionReviewPage(
          uid: uid,
          email: email,
          details: details,
          functions: functions,
        ),
      ),
    );
    return deleted == true;
  } on FirebaseFunctionsException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message ?? error.code)));
    return false;
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('$error')));
    return false;
  }
}

/// Full-screen review avoids AlertDialog overflow on smaller iPhones.
///
/// Shows ONLY what blocks deletion (bookings that are still open, scheduled driving
/// tests, pending change requests). Cancelled / completed / rejected bookings are not
/// listed. Once nothing is outstanding the admin can delete the account.
class _AccountDeletionReviewPage extends StatefulWidget {
  const _AccountDeletionReviewPage({
    required this.uid,
    required this.email,
    required this.details,
    required this.functions,
  });

  final String uid;
  final String email;
  final Map<String, dynamic> details;
  final FirebaseFunctions functions;

  @override
  State<_AccountDeletionReviewPage> createState() =>
      _AccountDeletionReviewPageState();
}

class _AccountDeletionReviewPageState
    extends State<_AccountDeletionReviewPage> {
  static const _closedStatuses = ['cancelled', 'completed', 'rejected'];

  late Map<String, dynamic> _details = widget.details;
  bool _busy = false;
  bool _confirmed = false;
  String? _error;

  List<Map<String, dynamic>> _list(String key) =>
      (_details[key] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

  /// Bookings that are still open (pending, confirmed, ...). Newer servers send the
  /// list of exactly what blocks deletion; older ones send every booking.
  List<Map<String, dynamic>> get _openBookings => _details.containsKey('openBookings')
      ? _list('openBookings')
      : _list('bookings')
      .where((b) => !_closedStatuses.contains(b['status']))
      .toList();

  List<Map<String, dynamic>> get _tests => _list('scheduledTests');
  List<Map<String, dynamic>> get _requests => _list('pendingRequests');

  int get _testCount =>
      _tests.isNotEmpty ? _tests.length : (_details['outstandingTests'] as num? ?? 0).toInt();
  int get _requestCount => _requests.isNotEmpty
      ? _requests.length
      : (_details['outstandingRequests'] as num? ?? 0).toInt();

  bool get _blocked =>
      _openBookings.isNotEmpty || _testCount > 0 || _requestCount > 0;

  bool get _resume => _details['status'] == 'processing';

  static String _when(Object? iso) {
    final d = DateTime.tryParse(iso?.toString() ?? '');
    if (d == null) return 'Date unavailable';
    final utc = d.toUtc();
    return '${DateTimeUtils.formatLongDate(utc)} · ${DateTimeUtils.formatTime(utc)}';
  }

  static String _label(Object? status) {
    final s = (status ?? '').toString();
    return s.isEmpty ? 'Open' : '${s[0].toUpperCase()}${s.substring(1)}';
  }

  /// Re-reads the student's bookings after the admin cancelled / completed something.
  Future<void> _recheck() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.functions
          .httpsCallable('inspectAccountDeletion')
          .call({'uid': widget.uid});
      if (!mounted) return;
      setState(() {
        _details = Map<String, dynamic>.from(response.data as Map);
        _confirmed = false;
      });
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Runs one resolving action (cancel a lesson, cancel a test...) then refreshes.
  Future<void> _resolve(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var ok = false;
    try {
      await action();
      ok = true;
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || !ok) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    await _recheck();
  }

  Future<void> _cancelBooking(Map<String, dynamic> b) async {
    final pending = b['status'] == 'pending';
    final ok = await confirmDialog(
      context,
      title: pending ? 'Decline this booking?' : 'Cancel this lesson?',
      message: 'The student will be told it has been ${pending ? 'declined' : 'cancelled'}.',
      confirmLabel: pending ? 'Decline' : 'Cancel lesson',
      cancelLabel: 'Keep',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _resolve(
          () => widget.functions
          .httpsCallable(pending ? 'adminDecideBooking' : 'adminCancelBooking')
          .call(
        pending
            ? {'bookingId': b['id'], 'decision': 'decline'}
            : {
          'bookingId': b['id'],
          'reason': 'Student account is being removed',
        },
      ),
      pending ? 'Booking declined' : 'Lesson cancelled',
    );
  }

  Future<void> _completeBooking(Map<String, dynamic> b) => _resolve(
        () => widget.functions
        .httpsCallable('adminCompleteBooking')
        .call({'bookingId': b['id']}),
    'Lesson marked as completed',
  );

  Future<void> _cancelTest(Map<String, dynamic> t) async {
    final ok = await confirmDialog(
      context,
      title: 'Cancel this driving test?',
      message: 'It will be removed from the diary and no reminder will be sent.',
      confirmLabel: 'Cancel test',
      cancelLabel: 'Keep',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _resolve(
          () async {
        final id = t['id'].toString();
        // Free any manual diary block made for this test (id: test_<testId>).
        await FirebaseFirestore.instance
            .collection('availability_blocks')
            .doc('test_$id')
            .delete();
        await FirebaseFirestore.instance.collection('drivingTests').doc(id).update({
          'status': 'cancelled',
          'cancelledAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'blockHours': FieldValue.delete(),
        });
      },
      'Driving test cancelled',
    );
  }

  Future<void> _declineRequest(Map<String, dynamic> r) => _resolve(
        () => widget.functions.httpsCallable('resolveBookingRequest').call({
      'requestId': r['id'],
      'decision': 'reject',
      'adminResponse': 'Student account is being removed',
    }),
    'Request declined',
  );

  /// Small row of action buttons under an outstanding item.
  Widget _actions(List<Widget> buttons) => Align(
    alignment: Alignment.centerRight,
    child: Wrap(spacing: 4, children: buttons),
  );

  Future<void> _execute() async {
    if (_busy || !_confirmed || _blocked) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Nothing is retained: lesson history is deleted with the account. When resuming
      // an interrupted deletion, the server needs the plan it saved originally.
      final saved = _resume
          ? _list('retentionPlan')
          .map((e) => e.map((k, v) => MapEntry(k, v.toString())))
          .toList()
          : <Map<String, String>>[];
      final response = await widget.functions
          .httpsCallable(
        'processAccountDeletion',
        options: HttpsCallableOptions(timeout: const Duration(minutes: 10)),
      )
          .call({'uid': widget.uid, 'retainBookings': saved});
      if (!mounted) return;
      final result = Map<String, dynamic>.from(response.data as Map);
      if (result['success'] == true) {
        Navigator.of(context).pop(true);
      } else {
        setState(
              () => _error = 'Deletion did not complete. Please try again.',
        );
      }
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _section(
      BuildContext context, {
        required String title,
        required String hint,
        required List<Widget> rows,
      }) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(hint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            ...rows,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    final bookings = _openBookings;

    return Scaffold(
      appBar: AppBar(title: const Text('Delete student account')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (widget.email.isNotEmpty)
              Text(widget.email, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'This permanently deletes the student’s account, sign-in and '
                  'lesson history. It cannot be undone.',
            ),
            const SizedBox(height: 16),

            if (_blocked) ...[
              Card(
                color: errorColor.withValues(alpha: 0.12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded, color: errorColor),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Resolve or cancel the items below first. Then tap '
                              '“Check again” and you can delete the account.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (bookings.isNotEmpty)
                _section(
                  context,
                  title: 'Bookings (${bookings.length})',
                  hint: 'Cancel or complete each one here, then the account can be deleted.',
                  rows: [
                    for (final b in bookings) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: const Icon(Icons.event_busy_outlined),
                        title: Text(
                          '${b['reference'] ?? b['id']} · ${_label(b['status'])}',
                        ),
                        subtitle: Text(
                          '${b['lessonType'] ?? 'Lesson'} · ${_when(b['start'])}',
                        ),
                      ),
                      _actions([
                        if (b['status'] != 'pending' &&
                            (DateTime.tryParse('${b['start']}')?.isBefore(
                              DateTime.now(),
                            ) ??
                                false))
                          TextButton.icon(
                            onPressed: _busy ? null : () => _completeBooking(b),
                            icon: const Icon(Icons.check, size: 18),
                            label: const Text('Mark completed'),
                          ),
                        TextButton.icon(
                          onPressed: _busy ? null : () => _cancelBooking(b),
                          icon: const Icon(Icons.close, size: 18),
                          label: Text(
                            b['status'] == 'pending' ? 'Decline' : 'Cancel lesson',
                          ),
                        ),
                      ]),
                    ],
                  ],
                ),
              if (_testCount > 0)
                _section(
                  context,
                  title: 'Driving tests ($_testCount)',
                  hint: 'Only tests that have not happened yet are listed. Cancel each one here.',
                  rows: [
                    if (_tests.isNotEmpty)
                      for (final t in _tests) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: const Icon(Icons.flag_outlined),
                          title: Text(_when(t['testAt'])),
                          subtitle: (t['testCentre'] ?? '').toString().isEmpty
                              ? null
                              : Text(t['testCentre'].toString()),
                        ),
                        _actions([
                          TextButton.icon(
                            onPressed: _busy ? null : () => _cancelTest(t),
                            icon: const Icon(Icons.close, size: 18),
                            label: const Text('Cancel test'),
                          ),
                        ]),
                      ]
                    else
                      Text('$_testCount scheduled driving test(s).'),
                  ],
                ),
              if (_requestCount > 0)
                _section(
                  context,
                  title: 'Change requests ($_requestCount)',
                  hint: 'Cancelling the related lesson above also closes its request.',
                  rows: [
                    if (_requests.isNotEmpty)
                      for (final r in _requests) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: const Icon(Icons.mail_outline),
                          title: Text(
                            (r['type'] ?? '').toString().isEmpty
                                ? 'Change request'
                                : '${_label(r['type'])} request',
                          ),
                        ),
                        _actions([
                          TextButton.icon(
                            onPressed: _busy ? null : () => _declineRequest(r),
                            icon: const Icon(Icons.close, size: 18),
                            label: const Text('Decline request'),
                          ),
                        ]),
                      ]
                    else
                      Text('$_requestCount request(s) waiting for a decision.'),
                  ],
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _recheck,
                icon: _busy
                    ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                    : const Icon(Icons.refresh),
                label: const Text('Check again'),
              ),
            ] else ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _resume
                              ? 'An earlier deletion was interrupted. Continue to finish it.'
                              : 'Nothing outstanding. This account is ready to delete.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _confirmed,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _confirmed = value ?? false),
                title: const Text(
                  'I understand this permanently deletes the account and '
                      'cannot be undone.',
                ),
              ),
            ],

            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: errorColor)),
            ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: errorColor,
            foregroundColor: Colors.white,
          ),
          onPressed: _busy || _blocked || !_confirmed ? null : _execute,
          icon: _busy && !_blocked
              ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
              : const Icon(Icons.delete_forever_outlined),
          label: Text(
            _busy && !_blocked
                ? 'Deleting account…'
                : _resume
                ? 'Finish deleting account'
                : 'Permanently delete account',
          ),
        ),
      ),
    );
  }
}