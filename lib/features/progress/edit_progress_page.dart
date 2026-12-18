import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'dvsa_skills.dart';
import 'progress_autosave_queue.dart';

/// Only verified instructor admins may use this editor; enforce admin custom
/// claims in Firestore security rules, not only through app routing.
class EditProgressPage extends StatefulWidget {
  const EditProgressPage({super.key, required this.studentId});
  final String studentId;
  @override
  State<EditProgressPage> createState() => _EditProgressPageState();
}

class _EditProgressPageState extends State<EditProgressPage>
    with WidgetsBindingObserver {
  final fields = {
    for (final k in [
      'completedHours',
      'testReadinessPercent',
      'covered',
      'strengths',
      'improvements',
      'nextSteps',
      'privateNotes',
    ])
      k: TextEditingController(),
  };
  bool loaded = false;
  bool loading = false;
  bool _disposing = false;
  bool _leaveWhenSaved = false;
  bool _leaveScheduled = false;
  Map<String, dynamic> tracker = {};

  // Practice selection is only for this visit to the editor. The recorded
  // practice date is stored independently and never erased by unticking it.
  final Set<String> practised = {};
  final Map<String, int> _pendingSkillWrites = {};
  final Map<String, Timer> _fieldTimers = {};
  final Set<String> _dirtyFields = {};
  final Map<String, String> _fieldErrors = {};
  late final DocumentReference<Map<String, dynamic>> _summary;
  late final DocumentReference<Map<String, dynamic>> _privateDoc;
  late final ProgressAutosaveQueue<_ProgressChange> _queue;
  double? automaticHours;
  bool manualHours = false;

  bool get _hasUnsaved =>
      _queue.hasPending || _queue.isSaving || _dirtyFields.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final base = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.studentId);
    _summary = base.collection('progress').doc('summary');
    _privateDoc = base.collection('instructorPrivate').doc('progress');
    _queue = ProgressAutosaveQueue<_ProgressChange>(
      write: _writeChange,
      onChanged: _queueChanged,
    );
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    if (loading) return;
    setState(() => loading = true);
    try {
      final results = await Future.wait([
        _summary.get(),
        _privateDoc.get(),
        FirebaseFirestore.instance
            .collection('bookings')
            .where('studentId', isEqualTo: widget.studentId)
            .get(),
      ]);
      if (!mounted || _disposing) return;
      final progressSnapshot =
          results[0] as DocumentSnapshot<Map<String, dynamic>>;

      final privateSnapshot =
          results[1] as DocumentSnapshot<Map<String, dynamic>>;

      final bookingsSnapshot =
          results[2] as QuerySnapshot<Map<String, dynamic>>;

      final d = progressSnapshot.data() ?? <String, dynamic>{};

      final double hours = bookingsSnapshot.docs.fold<double>(0.0, (
        totalHours,
        doc,
      ) {
        final data = doc.data();

        if (data['status'] != 'completed') {
          return totalHours;
        }

        final start = data['startDateTime'];
        final end = data['endDateTime'];

        if (start is! Timestamp || end is! Timestamp) {
          return totalHours;
        }

        final duration =
            end.toDate().difference(start.toDate()).inMinutes / 60.0;

        return totalHours + (duration > 0 ? duration : 0);
      });

      automaticHours = hours;

      manualHours = d['completedHoursOverride'] is num;

      final privateData = privateSnapshot.data() ?? <String, dynamic>{};

      for (final k in fields.keys) {
        final dynamic value;

        if (k == 'privateNotes') {
          value = privateData['notes'];
        } else if (k == 'completedHours') {
          value = manualHours ? d['completedHoursOverride'] : hours;
        } else {
          value = d[k];
        }

        fields[k]!.text =
            value?.toString() ?? (k == 'testReadinessPercent' ? '0' : '');
      }

      setState(() {
        tracker = dvsaMap(d['dvsaSkills']);
        loaded = true;
      });
    } catch (e) {
      if (mounted && !_disposing) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Unable to load progress: $e')));
      }
    } finally {
      if (mounted && !_disposing) setState(() => loading = false);
    }
  }

  void _queueChanged() {
    if (!mounted || _disposing) return;
    if (_queue.error != null) _leaveWhenSaved = false;
    setState(() {});
    _maybeLeave();
  }

  Future<void> _writeChange(_ProgressChange change) async {
    final summaryChanges = change.summaryChanges;
    if (summaryChanges != null) {
      // A merge of only the changed fields cannot replace the full summary
      // or other pupils' progress. Transactions fail instead of silently
      // queuing offline; the autosave queue exposes the error for retry.
      await FirebaseFirestore.instance.runTransaction<void>(
        (transaction) async {
          transaction.set(_summary, {
            ...summaryChanges,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        },
      );
      return;
    }

    final notes = change.privateNotes;
    if (notes != null) {
      await FirebaseFirestore.instance.runTransaction<void>(
        (transaction) async {
          transaction.set(_privateDoc, {
            'notes': notes,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        },
      );
      return;
    }

    final id = change.skillId!;
    final estimatedDate = Timestamp.now();
    var saved = await FirebaseFirestore.instance.runTransaction<Map<String, dynamic>>(
      (transaction) async {
        final latest = await transaction.get(_summary);
        final previous = dvsaSkill(latest.data()?['dvsaSkills'], id);
        final updated = dvsaApplySkillUpdate(
          id,
          previous,
          practised: change.practised,
          requestedLevel: change.requestedLevel,
          explained: change.explained,
          timestamp: FieldValue.serverTimestamp(),
        );
        // Only this skill is written. Read the latest state in the
        // transaction so other instructors' writes and achieved dates survive.
        transaction.set(_summary, {
          'dvsaSkills': {id: updated},
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        // This is only a temporary local display until the server dates load.
        return dvsaApplySkillUpdate(
          id,
          previous,
          practised: change.practised,
          requestedLevel: change.requestedLevel,
          explained: change.explained,
          timestamp: estimatedDate,
        );
      },
    );

    // The write already succeeded. Failure to refresh must not replay it.
    if (mounted && !_disposing && _pendingSkillWrites[id] == 1) {
      try {
        final snapshot = await _summary
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 3));
        saved = dvsaSkill(snapshot.data()?['dvsaSkills'], id);
      } catch (_) {
        // The pupil stream sees the committed server timestamps; the local
        // estimate remains until this editor is opened again.
      }
    }
    if (!mounted || _disposing) return;
    setState(() {
      final remaining = (_pendingSkillWrites[id] ?? 1) - 1;
      if (remaining == 0) {
        _pendingSkillWrites.remove(id);
        tracker[id] = saved;
      } else {
        _pendingSkillWrites[id] = remaining;
      }
    });
  }

  void _saveSkill(
    String id, {
    bool practised = false,
    int? requestedLevel,
    bool? explained,
  }) {
    // Optimistic display, without refreshing the page or reverting newer edits
    // when an earlier request completes. Each edit remains queued until saved.
    setState(() {
      _leaveWhenSaved = false;
      _pendingSkillWrites[id] = (_pendingSkillWrites[id] ?? 0) + 1;
      tracker[id] = dvsaApplySkillUpdate(
        id,
        dvsaSkill(tracker, id),
        practised: practised,
        requestedLevel: requestedLevel,
        explained: explained,
        timestamp: Timestamp.now(),
      );
    });
    unawaited(
      _queue.enqueue(_ProgressChange.skill(
        id,
        practised: practised,
        requestedLevel: requestedLevel,
        explained: explained,
      )),
    );
  }

  String? _validationError(String key, String text) {
    if (key != 'completedHours' && key != 'testReadinessPercent') {
      return null;
    }
    final number = double.tryParse(text.trim());
    if (number == null || !number.isFinite || number < 0) {
      return key == 'completedHours'
          ? 'Enter valid driving hours (0 or greater)'
          : 'Enter a percentage from 0 to 100';
    }
    if (key == 'testReadinessPercent' && number > 100) {
      return 'Enter a percentage from 0 to 100';
    }
    return null;
  }

  void _fieldChanged(String key) {
    if (!loaded || _disposing) return;
    _fieldTimers.remove(key)?.cancel();
    final error = _validationError(key, fields[key]!.text);
    setState(() {
      _leaveWhenSaved = false;
      _dirtyFields.add(key);
      if (error == null) {
        _fieldErrors.remove(key);
      } else {
        _fieldErrors[key] = error;
      }
    });
    if (error == null) {
      _fieldTimers[key] = Timer(
        const Duration(milliseconds: 700),
        () => _flushField(key),
      );
    }
  }

  void _flushField(String key) {
    _fieldTimers.remove(key)?.cancel();
    if (!_dirtyFields.contains(key)) return;
    final text = fields[key]!.text.trim();
    if (_validationError(key, text) != null) return;
    if (key == 'completedHours' && !manualHours) {
      _dirtyFields.remove(key);
      return;
    }

    final _ProgressChange change;
    if (key == 'privateNotes') {
      change = _ProgressChange.notes(text);
    } else if (key == 'completedHours') {
      final hours = double.parse(text);
      change = _ProgressChange.summary({
        'completedHours': hours,
        'completedHoursOverride': hours,
      });
    } else if (key == 'testReadinessPercent') {
      change = _ProgressChange.summary({key: double.parse(text)});
    } else {
      change = _ProgressChange.summary({key: text});
    }
    _dirtyFields.remove(key);
    unawaited(_queue.enqueue(change));
  }

  void _flushPendingFields() {
    for (final key in List<String>.of(_dirtyFields)) {
      _flushField(key);
    }
  }

  void _changeHoursMode(bool value) {
    _fieldTimers.remove('completedHours')?.cancel();
    final automatic = automaticHours ?? 0.0;
    final double hours;
    if (value) {
      final current = fields['completedHours']!.text;
      hours = _validationError('completedHours', current) == null
          ? double.parse(current.trim())
          : automatic;
    } else {
      hours = automatic;
    }
    setState(() {
      _leaveWhenSaved = false;
      manualHours = value;
      fields['completedHours']!.text = hours.toString();
      _dirtyFields.remove('completedHours');
      _fieldErrors.remove('completedHours');
    });
    unawaited(
      _queue.enqueue(_ProgressChange.summary({
        'completedHours': hours,
        'completedHoursOverride': value ? hours : FieldValue.delete(),
      })),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (loaded && state != AppLifecycleState.resumed) {
      _flushPendingFields();
    }
  }

  void _requestLeave() {
    FocusScope.of(context).unfocus();
    _flushPendingFields();
    if (_fieldErrors.isNotEmpty || _queue.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _fieldErrors.isNotEmpty
                ? 'Correct the invalid values before leaving.'
                : 'Retry saving your changes before leaving.',
          ),
        ),
      );
      return;
    }
    _leaveWhenSaved = true;
    _maybeLeave();
  }

  void _maybeLeave() {
    if (!_leaveWhenSaved || _hasUnsaved || _leaveScheduled || _disposing) {
      return;
    }
    _leaveScheduled = true;
    // Pop only after PopScope has rebuilt with canPop enabled.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposing) return;
      _leaveScheduled = false;
      if (_leaveWhenSaved &&
          !_hasUnsaved &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        _leaveWhenSaved = false;
        unawaited(Navigator.of(context).maybePop());
      }
    });
  }

  Widget _saveStatus(BuildContext context) {
    final hasError = _queue.error != null;
    final invalid = _fieldErrors.isNotEmpty;
    final pending = _hasUnsaved;
    final color = hasError || invalid
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final message = hasError
        ? 'Could not save changes. Retry to continue.'
        : invalid
        ? 'Correct the highlighted fields to save.'
        : pending
        ? 'Saving changes…'
        : 'All changes saved';
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            if (pending && !hasError && !invalid)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                hasError || invalid
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
                size: 18,
                color: color,
              ),
            const SizedBox(width: 8),
            Expanded(child: Text(message, style: TextStyle(color: color))),
            if (hasError)
              TextButton(
                onPressed: () => unawaited(_queue.retry()),
                child: const Text('Retry'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _skillEditor(BuildContext context, String id) {
    final skill = dvsaSkill(tracker, id);
    final rated = dvsaIsRated(id);
    final explained = dvsaIsExplained(skill);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rated) ...[
          CheckboxListTile(
            title: Text(dvsaSkillTitle(id)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${practised.contains(id) ? 'Practised this lesson' : 'Tick if practised'} · '
                  '${dvsaLevels[dvsaLevel(skill)]}',
                ),
                Text(
                  'Last practised: ${dvsaDate(context, skill['lastPractisedAt'])}',
                ),
                Text(
                  'Rating last updated: ${dvsaDate(context, skill['lastUpdatedAt'])}',
                ),
              ],
            ),
            value: practised.contains(id),
            onChanged: (checked) {
              if (checked == true && !practised.contains(id)) {
                setState(() => practised.add(id));
                _saveSkill(id, practised: true);
              } else if (checked == false) {
                setState(() {
                  _leaveWhenSaved = false;
                  practised.remove(id);
                });
              }
            },
          ),
          if (practised.contains(id))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButtonFormField<int>(
                key: ValueKey('rating-$id-${dvsaLevel(skill)}'),
                initialValue: dvsaLevel(skill),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Current level'),
                items: [
                  for (var level = 0; level <= 5; level++)
                    DropdownMenuItem(
                      value: level,
                      child: Text(dvsaLevels[level]),
                    ),
                ],
                onChanged: (level) {
                  if (level != null && level != dvsaLevel(skill)) {
                    _saveSkill(id, practised: true, requestedLevel: level);
                  }
                },
              ),
            ),
          if (practised.contains(id) &&
              dvsaMap(skill['achievedAt']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Dates reached'),
                  for (var level = 1; level <= 5; level++)
                    Row(
                      children: [
                        Expanded(child: Text(dvsaLevels[level])),
                        Text(
                          dvsaDate(
                            context,
                            dvsaMap(skill['achievedAt'])['$level'],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              dvsaSkillTitle(id),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        if (!rated && dvsaHasExplanation(id))
          CheckboxListTile(
            title: const Text('Explained to the pupil'),
            subtitle: Text(dvsaExplanationStatus(context, skill)),
            value: explained,
            onChanged: (checked) {
              if (checked != null && checked != explained) {
                _saveSkill(id, explained: checked);
              }
            },
          ),
      ],
    );
  }

  @override
  void dispose() {
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _queue.detach();
    // Normal back navigation waits for the queue. On a forced route removal,
    // still submit valid drafts and finish any writes already in the queue.
    _flushPendingFields();
    for (final timer in _fieldTimers.values) {
      timer.cancel();
    }
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_hasUnsaved,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && _hasUnsaved) _requestLeave();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Update Driving Progress')),
      body: !loaded
          ? Center(
              child: TextButton(
                onPressed: loading ? null : _load,
                child: Text(
                  loading ? 'Loading progress…' : 'Load / retry progress',
                ),
              ),
            )
          : Column(
              children: [
                _saveStatus(context),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (automaticHours != null) ...[
                        Text(
                          'Automatically calculated from completed lessons: ${automaticHours!.toStringAsFixed(1)} hours',
                        ),
                        SwitchListTile(
                          title: const Text('Manually adjust completed hours'),
                          subtitle: const Text(
                            'When off, completed lessons determine the total.',
                          ),
                          value: manualHours,
                          onChanged: _changeHoursMode,
                        ),
                      ],
                      for (final entry in fields.entries) ...[
                        Focus(
                          onFocusChange: (hasFocus) {
                            if (!hasFocus && loaded && !_disposing) {
                              _flushField(entry.key);
                            }
                          },
                          child: TextField(
                            controller: entry.value,
                            onChanged: (_) => _fieldChanged(entry.key),
                            onSubmitted: (_) => _flushField(entry.key),
                            readOnly: entry.key == 'completedHours' && !manualHours,
                            keyboardType:
                                [
                                  'completedHours',
                                  'testReadinessPercent',
                                ].contains(entry.key)
                                ? const TextInputType.numberWithOptions(
                                    decimal: true,
                                  )
                                : TextInputType.multiline,
                            minLines: 1,
                            maxLines:
                                [
                                  'completedHours',
                                  'testReadinessPercent',
                                ].contains(entry.key)
                                ? 1
                                : 4,
                            decoration: InputDecoration(
                              errorText: _fieldErrors[entry.key],
                              labelText: const {
                                'completedHours': 'Completed driving hours',
                                'testReadinessPercent': 'Test readiness (%)',
                                'covered': 'Covered in previous lessons',
                                'strengths': 'What they are doing well',
                                'improvements': 'Areas to improve',
                                'nextSteps': 'Focus for next lesson',
                                'privateNotes':
                                    'Private instructor notes — never visible to student',
                              }[entry.key],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      Text(
                        'DVSA driving skills',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Text(
                        'Changes save automatically. Tick to record practice; unticking only resets the checkbox. A rating change is not required.',
                      ),
                      for (final group in dvsaGroups.entries)
                        Card(
                          child: ExpansionTile(
                            title: Text(group.key),
                            subtitle: group.key == 'Manoeuvres'
                                ? const Text('Customised DVSA skills 17–20')
                                : null,
                            children: [
                              for (final id in group.value) ...[
                                _skillEditor(context, id),
                                const Divider(),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    ),
  );
}

/// Immutable edit snapshots, queued in the order the instructor makes them.
class _ProgressChange {
  const _ProgressChange.summary(this.summaryChanges)
      : privateNotes = null,
        skillId = null,
        practised = false,
        requestedLevel = null,
        explained = null;

  const _ProgressChange.notes(this.privateNotes)
      : summaryChanges = null,
        skillId = null,
        practised = false,
        requestedLevel = null,
        explained = null;

  const _ProgressChange.skill(
    this.skillId, {
    this.practised = false,
    this.requestedLevel,
    this.explained,
  }) : summaryChanges = null,
       privateNotes = null;

  final Map<String, dynamic>? summaryChanges;
  final String? privateNotes;
  final String? skillId;
  final bool practised;
  final int? requestedLevel;
  final bool? explained;
}
