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
  Map<String, dynamic> tracker = {};
  final Set<int> practised = {};
  final Map<int, int> selectedLevels = {};
  double? automaticHours;
  bool manualHours = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
      }

      setState(() {
        tracker = dvsaMap(d['dvsaSkills']);
        loaded = true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Unable to load progress: $e')));
      }
    }
  }

  Future<void> _save() async {
    final hours = double.tryParse(fields['completedHours']!.text);
    final readiness = double.tryParse(fields['testReadinessPercent']!.text);
    if (hours == null ||
        hours < 0 ||
        readiness == null ||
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
    setState(() => saving = true);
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
        for (final id in practised) {
          final skill = dvsaSkill(updatedTracker, id);
          final level = selectedLevels[id] ?? dvsaLevel(skill);
          final dates = dvsaMap(skill['achievedAt']);
          if (level > 0 && !dates.containsKey('$level')) {
            dates['$level'] = FieldValue.serverTimestamp();
          }
          updatedTracker['$id'] = {
            ...skill,
            'level': level,
            'achievedAt': dates,
            'lastPractisedAt': FieldValue.serverTimestamp(),
            if (level != dvsaLevel(skill))
              'lastUpdatedAt': FieldValue.serverTimestamp(),
          };
        }
        transaction.set(summary, {
          'completedHours': manualHours ? hours : (automaticHours ?? hours),
          'completedHoursOverride': manualHours ? hours : FieldValue.delete(),
          'testReadinessPercent': readiness,
          for (final k in ['covered', 'strengths', 'improvements', 'nextSteps'])
            k: fields[k]!.text.trim(),
          'updatedAt': FieldValue.serverTimestamp(),
          if (practised.isNotEmpty) 'dvsaSkills': updatedTracker,
        }, SetOptions(merge: true));
        transaction.set(privateDoc, {
          'notes': fields['privateNotes']!.text.trim(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      });
      // Reload resolved server timestamps before another edit.
      if (mounted) {
        setState(() {
          practised.clear();
          selectedLevels.clear();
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
              onPressed: saving ? null : _load,
              child: const Text('Load / retry progress'),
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
                  'Tick only the skills practised. Leave the level unchanged if appropriate.',
                ),
                for (final group in dvsaGroups.entries)
                  Card(
                    child: ExpansionTile(
                      title: Text(group.key),
                      children: [
                        for (final id in group.value) ...[
                          CheckboxListTile(
                            title: Text('$id. ${dvsaSkills[id - 1]}'),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dvsaLevels[dvsaLevel(dvsaSkill(tracker, id))],
                                ),
                                Text(
                                  'Last practised: ${dvsaDate(context, dvsaSkill(tracker, id)['lastPractisedAt'])}',
                                ),
                                Text(
                                  'Rating last updated: ${dvsaDate(context, dvsaSkill(tracker, id)['lastUpdatedAt'])}',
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
                          if (practised.contains(id))
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: DropdownButtonFormField<int>(
                                initialValue:
                                    selectedLevels[id] ??
                                    dvsaLevel(dvsaSkill(tracker, id)),
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Current level',
                                ),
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
