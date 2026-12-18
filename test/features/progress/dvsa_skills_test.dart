import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pass_with_pannu/features/progress/dvsa_skills.dart';

void main() {
  final first = Timestamp.fromDate(DateTime.utc(2026, 12, 17));
  final second = Timestamp.fromDate(DateTime.utc(2026, 12, 18));
  final third = Timestamp.fromDate(DateTime.utc(2026, 12, 19));

  test('30 unique entries, with exactly the requested tracking types', () {
    final ids = dvsaGroups.values.expand((group) => group).toList();
    expect(dvsaGroups.length, 8);
    expect(ids.length, 30);
    expect(ids.toSet().length, 30);
    expect(dvsaSkills.keys.toSet(), ids.toSet());
    expect(dvsaDescriptions.keys.toSet(), ids.toSet());
    expect(ids.where((id) => !dvsaIsRated(id)).toSet(),
        {'1', '2', '3', '4', '5', '6', '7', '16', '26'});
    expect(ids.where(dvsaHasExplanation).length, 9);
    expect(ids.where(dvsaIsRated).length, 21);
    expect(dvsaIsRated('16'), isFalse);
    expect(dvsaHasExplanation('16'), isTrue);
    expect(dvsaSkillTitle('23'), '23. Motorways');
    expect(dvsaGroups['Manoeuvres']!.map(dvsaSkillTitle), [
      '1. Park on the right and reverse',
      '2. Reverse bay parking',
      '3. Front bay parking',
      '4. Parallel parking',
      '5. Emergency stop',
    ]);
    expect(dvsaGroups['Following routes']!.map(dvsaSkillTitle), [
      '27A. Following road signs',
      '27B. Following the instructor’s directions',
      '27C. Following sat nav directions',
    ]);
    for (final id in [
      ...List.generate(16, (index) => '${index + 1}'),
      ...List.generate(6, (index) => '${index + 21}'),
    ]) {
      expect(dvsaSkillTitle(id), '$id. ${dvsaSkills[id]}');
    }
    expect(dvsaGroups['Manoeuvres']!.map((id) => dvsaSkills[id]), [
      'Park on the right and reverse',
      'Reverse bay parking',
      'Front bay parking',
      'Parallel parking',
      'Emergency stop',
    ]);
    expect(dvsaGroups['Following routes'], ['27A', '27B', '27C']);
    expect(dvsaLevelDescriptions.length, 5);
  });

  test('explanation-only items start unticked, date once and can be corrected',
      () {
    expect(dvsaIsExplained({}), isFalse);
    final explained = dvsaApplySkillUpdate(
      '1', {},
      practised: false,
      explained: true,
      timestamp: first,
    );
    expect(explained, {'explained': true, 'explainedAt': first});
    final unchanged = dvsaApplySkillUpdate(
      '1', explained,
      practised: true,
      requestedLevel: 4,
      explained: true,
      timestamp: second,
    );
    expect(unchanged, explained);
    final cleared = dvsaApplySkillUpdate(
      '1', explained,
      practised: false,
      explained: false,
      timestamp: second,
    );
    expect(cleared, {'explained': false, 'explainedAt': null});
    final recordedAgain = dvsaApplySkillUpdate(
      '1', cleared,
      practised: false,
      explained: true,
      timestamp: third,
    );
    expect(recordedAgain['explainedAt'], third);
  });

  test('pedestrian crossings is explanation-only and records its date', () {
    expect(dvsaIsRated('16'), isFalse);
    expect(dvsaHasExplanation('16'), isTrue);
    final explained = dvsaApplySkillUpdate(
      '16', {},
      practised: false,
      explained: true,
      timestamp: first,
    );
    expect(explained, {'explained': true, 'explainedAt': first});
    final unchanged = dvsaApplySkillUpdate(
      '16', explained,
      practised: true,
      requestedLevel: 3,
      explained: true,
      timestamp: second,
    );
    expect(unchanged, explained);
    expect(unchanged.containsKey('lastPractisedAt'), isFalse);
    expect(unchanged.containsKey('achievedAt'), isFalse);
    final cleared = dvsaApplySkillUpdate(
      '16', unchanged,
      practised: false,
      explained: false,
      timestamp: third,
    );
    expect(cleared, {'explained': false, 'explainedAt': null});
  });

  test('existing pedestrian crossing ratings are retained but not updated', () {
    final previous = <String, dynamic>{
      'level': 3,
      'achievedAt': {'3': first},
      'lastPractisedAt': first,
      'lastUpdatedAt': first,
    };
    final updated = dvsaApplySkillUpdate(
      '16', previous,
      practised: true,
      requestedLevel: 4,
      explained: true,
      timestamp: second,
    );
    expect(updated, {
      ...previous,
      'explained': true,
      'explainedAt': second,
    });
    expect(dvsaIsRated('16'), isFalse);
  });

  test('ratings preserve original dates on practice, advancement and downgrade',
      () {
    final prompted = dvsaApplySkillUpdate(
      '15', {},
      practised: true,
      requestedLevel: 3,
      timestamp: first,
    );
    final independent = dvsaApplySkillUpdate(
      '15', prompted,
      practised: true,
      requestedLevel: 4,
      timestamp: second,
    );
    final repeated = dvsaApplySkillUpdate(
      '15', independent,
      practised: true,
      timestamp: third,
    );
    expect(repeated['level'], 4);
    expect(repeated['achievedAt'], {'3': first, '4': second});
    expect(repeated['lastPractisedAt'], third);
    expect(repeated['lastUpdatedAt'], second);
    final downgraded = dvsaApplySkillUpdate(
      '15', repeated,
      practised: true,
      requestedLevel: 3,
      timestamp: third,
    );
    expect(downgraded['achievedAt'], {'3': first, '4': second});
    expect(downgraded['lastUpdatedAt'], third);
    expect(downgraded['level'], 3);
    expect(prompted['achievedAt'], {'3': first});
  });

  test('practising an unassessed skill does not invent an achieved date', () {
    final result = dvsaApplySkillUpdate(
      '23', {},
      practised: true,
      timestamp: first,
    );
    expect(result['level'], 0);
    expect(result['achievedAt'], isEmpty);
    expect(result.containsKey('lastUpdatedAt'), isFalse);
    expect(result['lastPractisedAt'], first);
  });

  test('new manoeuvres and route entries have independent storage keys', () {
    final tracker = <String, dynamic>{};
    tracker['reverse_bay_parking'] = dvsaApplySkillUpdate(
      'reverse_bay_parking', {},
      practised: true,
      requestedLevel: 3,
      timestamp: first,
    );
    tracker['27A'] = dvsaApplySkillUpdate(
      '27A', {},
      practised: true,
      requestedLevel: 4,
      timestamp: first,
    );
    expect(dvsaLevel(dvsaSkill(tracker, 'reverse_bay_parking')), 3);
    expect(dvsaLevel(dvsaSkill(tracker, 'front_bay_parking')), 0);
    expect(dvsaLevel(dvsaSkill(tracker, '27A')), 4);
    expect(dvsaLevel(dvsaSkill(tracker, '27B')), 0);
    expect(dvsaLevel(dvsaSkill(tracker, '27C')), 0);
  });

  test('unselected skill and unrelated fields are not altered', () {
    final skill = <String, dynamic>{'level': 2, 'extra': 'keep me'};
    final result = dvsaApplySkillUpdate(
      '8', skill,
      practised: false,
      requestedLevel: 4,
      explained: true,
      timestamp: first,
    );
    expect(result, skill);
  });
}
