import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'dvsa_skills.dart';

/// Only verified instructor admins may use this editor; enforce admin custom
/// claims in Firestore security rules, not only through app routing.
class EditProgressPage extends StatefulWidget {
  const EditProgressPage({super.key, required this.studentId});
  final String studentId;
  @override
  State<EditProgressPage> createState() => _EditProgressPageState();
}

class _EditProgressPageState extends State<EditProgressPage> {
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
  bool saving = false;
  bool loaded = false;
  bool loading = false;
  Map<String, dynamic> tracker = {};
  final Set<String> practised = {};
  final Map<String, int> selectedLevels = {};
  final Map<String, bool> explanationChanges = {};
  final Map<String, String> initialFields = {};
  bool initialManualHours = false;
  double? automaticHours;
  bool manualHours = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (loading) return;
    setState(() => loading = true);
    try {
      final base = FirebaseFirestore.instance
          .collection('users')
          .doc(widget.studentId);
      final results = await Future.wait([
        base.collection('progress').doc('summary').get(),
        base.collection('instructorPrivate').doc('progress').get(),
        FirebaseFirestore.instance
            .collection('bookings')
            .where('studentId', isEqualTo: widget.studentId)
            .get(),
      ]);
      if (!mounted) return;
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
        initialFields[k] = fields[k]!.text;
      }

      setState(() {
        tracker = dvsaMap(d['dvsaSkills']);
        initialManualHours = manualHours;
        loaded = true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Unable to load progress: $e')));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _save() async {
    if (saving || !loaded) return;
    final hours = double.tryParse(fields['completedHours']!.text);
    final readiness = double.tryParse(fields['testReadinessPercent']!.text);
    if (hours == null ||
        !hours.isFinite ||
        hours < 0 ||
        readiness == null ||
        !readiness.isFinite ||
        readiness < 0 ||
        readiness > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter valid hours and a readiness percentage from 0 to 100',
          ),
        ),
      );
      return;
    }
    // Capture a stable draft for transaction retries. Preserve summary fields
    // and private notes when the instructor only changes DVSA entries.
    final practiceDraft = Set<String>.of(practised);
    final ratingDraft = Map<String, int>.of(selectedLevels);
    final explanationDraft = Map<String, bool>.of(explanationChanges);
    final summaryChanges = <String, dynamic>{
      if (manualHours != initialManualHours ||
          (manualHours &&
              fields['completedHours']!.text != initialFields['completedHours']))
        ...{
          'completedHours': manualHours ? hours : (automaticHours ?? hours),
          'completedHoursOverride': manualHours ? hours : FieldValue.delete(),
        },
      if (fields['testReadinessPercent']!.text !=
          initialFields['testReadinessPercent'])
        'testReadinessPercent': readiness,
      for (final k in ['covered', 'strengths', 'improvements', 'nextSteps'])
        if (fields[k]!.text != initialFields[k]) k: fields[k]!.text.trim(),
    };
    final notesChanged =
        fields['privateNotes']!.text != initialFields['privateNotes'];
    final notes = fields['privateNotes']!.text.trim();
    setState(() => saving = true);
    FocusScope.of(context).unfocus();
    try {
      final base = FirebaseFirestore.instance
          .collection('users')
          .doc(widget.studentId);
      final summary = base.collection('progress').doc('summary');
      final privateDoc = base.collection('instructorPrivate').doc('progress');
      await FirebaseFirestore.instance.runTransaction<void>((
        transaction,
      ) async {
        final latest = await transaction.get(summary);
        final updatedTracker = dvsaMap(latest.data()?['dvsaSkills']);
        final changedIds = {...practiceDraft, ...explanationDraft.keys};
        for (final id in changedIds) {
          updatedTracker[id] = dvsaApplySkillUpdate(
            id,
            dvsaSkill(updatedTracker, id),
            practised: practiceDraft.contains(id),
            requestedLevel: ratingDraft[id],
            explained: explanationDraft[id],
            timestamp: FieldValue.serverTimestamp(),
          );
        }
        if (summaryChanges.isNotEmpty || changedIds.isNotEmpty) {
          transaction.set(summary, {
            ...summaryChanges,
            'updatedAt': FieldValue.serverTimestamp(),
            if (changedIds.isNotEmpty) 'dvsaSkills': updatedTracker,
          }, SetOptions(merge: true));
        }
        if (notesChanged) {
          transaction.set(privateDoc, {
            'notes': notes,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      });
      // Reload resolved server timestamps before another edit.
      if (mounted) {
        setState(() {
          practised.clear();
          selectedLevels.clear();
          explanationChanges.clear();
          loaded = false;
        });
        await _load();
      }
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Progress updated')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not save: $e')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _skillEditor(BuildContext context, String id) {
    final skill = dvsaSkill(tracker, id);
    final rated = dvsaIsRated(id);
    final savedExplanation = dvsaIsExplained(skill);
    final explained = explanationChanges[id] ?? savedExplanation;

    void toggleExplanation(bool? checked) {
      if (checked == null) return;
      setState(() {
        if (checked == savedExplanation) {
          explanationChanges.remove(id);
        } else {
          explanationChanges[id] = checked;
        }
      });
    }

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
                  '${dvsaLevels[selectedLevels[id] ?? dvsaLevel(skill)]}',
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
            onChanged: (checked) => setState(() {
              if (checked == true) {
                practised.add(id);
              } else {
                practised.remove(id);
                selectedLevels.remove(id);
              }
            }),
          ),
          if (id == '16')
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: CheckboxListTile(
                dense: true,
                title: Text(
                  'Different types of crossings',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                value: explained,
                onChanged: toggleExplanation,
              ),
            ),
          if (practised.contains(id))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButtonFormField<int>(
                key: ValueKey('rating-$id'),
                initialValue: selectedLevels[id] ?? dvsaLevel(skill),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Current level'),
                items: [
                  for (var level = 0; level <= 5; level++)
                    DropdownMenuItem(
                      value: level,
                      child: Text(dvsaLevels[level]),
                    ),
                ],
                onChanged: (level) => setState(() {
                  if (level != null) selectedLevels[id] = level;
                }),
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
            subtitle: Text(
              explanationChanges.containsKey(id)
                  ? (explained
                        ? 'Will be recorded when you save'
                        : 'Will be cleared when you save')
                  : dvsaExplanationStatus(context, skill),
            ),
            value: explained,
            onChanged: toggleExplanation,
          ),
      ],
    );
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Update Driving Progress')),
    body: !loaded
        ? Center(
            child: TextButton(
              onPressed: saving || loading ? null : _load,
              child: Text(loading ? 'Loading progress…' : 'Load / retry progress'),
            ),
          )
        : AbsorbPointer(
            absorbing: saving,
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
                    onChanged: (v) => setState(() {
                      manualHours = v;
                      if (!v) {
                        fields['completedHours']!.text = automaticHours!
                            .toStringAsFixed(1);
                      }
                    }),
                  ),
                ],
                for (final entry in fields.entries) ...[
                  TextField(
                    controller: entry.value,
                    readOnly: entry.key == 'completedHours' && !manualHours,
                    keyboardType:
                        [
                          'completedHours',
                          'testReadinessPercent',
                        ].contains(entry.key)
                        ? TextInputType.number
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
                  const SizedBox(height: 14),
                ],
                Text(
                  'DVSA driving skills',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Tick explained items or skills practised, then save. Practice does not require a rating change.',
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
                FilledButton(
                  onPressed: saving ? null : _save,
                  child: Text(saving ? 'Saving…' : 'Save progress'),
                ),
              ],
            ),
          ),
  );
}
