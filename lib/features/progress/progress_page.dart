import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import 'dvsa_skills.dart';

/// The student's public progress summary. Private instructor notes are never
/// stored in this document and must be protected by server-side Firestore rules.
class ProgressPage extends StatelessWidget {
  const ProgressPage({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const Scaffold(body: Center(child: Text('Please sign in')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('My Driving Progress')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('progress')
            .doc('summary')
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text('Progress is currently unavailable'),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = snapshot.data!.data() ?? {};
          final override = (d['completedHoursOverride'] as num?)?.toDouble();
          final double readiness =
              ((d['testReadinessPercent'] as num?)?.toDouble() ?? 0).clamp(
                0.0,
                100.0,
              );
          Widget section(String title, String key) {
            final value = d[key];
            final text = value is List
                ? value.join('\n• ')
                : (value?.toString() ?? 'Not added yet');
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(text),
                  ],
                ),
              ),
            );
          }

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('bookings')
                .where('studentId', isEqualTo: uid)
                .snapshots(),
            builder: (context, lessons) {
              final calculated = lessons.hasData
                  ? lessons.data!.docs.fold<double>(0, (totalHours, doc) {
                      final item = doc.data();
                      if (item['status'] != 'completed') return totalHours;
                      final start = item['startDateTime'];
                      final end = item['endDateTime'];
                      if (start is! Timestamp || end is! Timestamp) {
                        return totalHours;
                      }

                      return totalHours +
                          end.toDate().difference(start.toDate()).inMinutes /
                              60;
                    })
                  : ((d['completedHours'] as num?)?.toDouble() ?? 0);

              final hours = override ?? calculated;

              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${hours.toStringAsFixed(1)} hours completed',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Instructor-assessed test readiness: ${readiness.toStringAsFixed(0)}%',
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: readiness / 100,
                            color: AppColors.brandGreen,
                            backgroundColor: AppColors.surfaceHigh,
                            minHeight: 8,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ],
                      ),
                    ),
                  ),
                  section('Covered in previous lessons', 'covered'),
                  section('Doing well', 'strengths'),
                  section('Areas to improve', 'improvements'),
                  section('Focus for next lesson', 'nextSteps'),
                  Text(
                    'DVSA driving skills',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  for (final group in dvsaGroups.entries)
                    Card(
                      child: ExpansionTile(
                        title: Text(group.key),
                        subtitle: group.key == 'Manoeuvres'
                            ? const Text('Customised DVSA skills 17–20')
                            : null,
                        children: [
                          for (final id in group.value)
                            _SkillTile(
                              id: id,
                              skill: dvsaSkill(d['dvsaSkills'], id),
                            ),
                        ],
                      ),
                    ),
                  Card(
                    child: ExpansionTile(
                      title: const Text('What do the levels mean?'),
                      children: [
                        for (var i = 1; i <= 5; i++)
                          ListTile(
                            title: Text('Level $i: ${dvsaLevels[i]}'),
                            subtitle: Text(dvsaLevelDescriptions[i - 1]),
                          ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SelectableText(dvsaCredit),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _SkillTile extends StatelessWidget {
  const _SkillTile({required this.id, required this.skill});
  final String id;
  final Map<String, dynamic> skill;
  @override
  Widget build(BuildContext context) {
    final dates = dvsaMap(skill['achievedAt']);
    return ExpansionTile(
      title: Text(dvsaSkillTitle(id)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dvsaIsRated(id)) ...[
            Text(dvsaLevels[dvsaLevel(skill)]),
            Text(
              'Last practised: ${dvsaDate(context, skill['lastPractisedAt'])}',
            ),
            Text(
              'Rating last updated: ${dvsaDate(context, skill['lastUpdatedAt'])}',
            ),
          ],
          if (id == '16') ...[
            const SizedBox(height: 4),
            const Text('Different types of crossings'),
            Text(dvsaExplanationStatus(context, skill)),
          ] else if (dvsaHasExplanation(id))
            Text(dvsaExplanationStatus(context, skill)),
        ],
      ),
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(dvsaDescriptions[id]!),
              if (dvsaCustomGuideDescriptions.containsKey(id)) ...[
                const SizedBox(height: 12),
                Text(
                  'Related DVSA guide explanation',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(dvsaCustomGuideDescriptions[id]!),
              ],
              if (dvsaIsRated(id)) ...[
                const SizedBox(height: 12),
                Text(
                  'Dates reached',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (var i = 1; i <= 5; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text(dvsaLevels[i])),
                        Text(dvsaDate(context, dates['$i'])),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
