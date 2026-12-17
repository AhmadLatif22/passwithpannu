import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

const dvsaLevels = [
  'Not yet assessed',
  'Introduced',
  'Helped',
  'Prompted',
  'Independent',
  'Reflection',
];
const dvsaLevelDescriptions = [
  'The subject is introduced and you’re able to follow the instructions you’re given.',
  'You’re improving with the skill, but still need a bit of help.',
  'Sometimes you need prompting with the skill, especially if it’s a new or unusual situation.',
  'You’re dealing with the skill consistently, confidently and independently.',
  'When you talk to your instructor, you show that you understand how things would have been different if you had done something differently. You can adapt to situations and see why perfecting the skill makes you safer and more fuel-efficient.',
];
// Stable storage IDs are independent of the displayed section order.
// New manoeuvres and route entries have their own IDs, rather than reusing
// the old general reversing, turning, parking or independent-driving IDs.
const dvsaGroups = <String, List<String>>{
  'Basics': ['1', '2', '3', '4'],
  'Control and positioning': ['5', '6', '7'],
  'Observations, signalling and planning': ['8', '9', '10', '11', '12', '13'],
  'Junctions, roundabouts and crossings': ['14', '15', '16'],
  'Manoeuvres': [
    'park_right_reverse',
    'reverse_bay_parking',
    'front_bay_parking',
    'parallel_parking',
    '20',
  ],
  'Road types': ['21', '22', '23'],
  'Driving conditions': ['24', '25', '26'],
  'Following routes': ['27A', '27B', '27C'],
};

const dvsaSkills = <String, String>{
  '1': 'Legal responsibilities',
  '2': 'Safety checks',
  '3': 'Cockpit checks',
  '4': 'Security',
  '5': 'Controls and instruments',
  '6': 'Moving away and stopping',
  '7': 'Safe positioning',
  '8': 'Mirrors – vision and use',
  '9': 'Signals',
  '10': 'Anticipation and planning',
  '11': 'Use of speed',
  '12': 'Other traffic',
  '13': 'Fuel-efficient driving',
  '14': 'Junctions',
  '15': 'Roundabouts',
  '16': 'Pedestrian crossings',
  'park_right_reverse': 'Park on the right and reverse',
  'reverse_bay_parking': 'Reverse bay parking',
  'front_bay_parking': 'Front bay parking',
  'parallel_parking': 'Parallel parking',
  '20': 'Emergency stop',
  '21': 'Country roads',
  '22': 'Dual carriageways',
  '23': 'Motorways',
  '24': 'Driving in the dark',
  '25': 'Weather conditions',
  '26': 'Passengers and loads',
  '27A': 'Following road signs',
  '27B': 'Following the instructor’s directions',
  '27C': 'Following sat nav directions',
};

const dvsaDescriptions = <String, String>{
  '1':
      'As a driver, it’s your responsibility to know how the law relates to both yourself and your vehicle, so make sure that you’re up to date with the rules and regulations.',
  '2':
      'It’s important that your car is in good working order before you start the engine. You need to be aware of what to check, how to do it and how often to do it.',
  '3':
      'These checks may be simple, but they’re essential. The car you’re using needs to be comfortable and ready for you to drive before you start the engine.',
  '4':
      'This covers not only the security of your vehicle but also its contents and your personal security. You need to be aware of the ways that you can reduce the risks.',
  '5':
      'You need to concentrate on what’s happening around you when you’re driving, so operating the vehicle’s controls should become second nature.',
  '6':
      'You have to move away and stop every time you drive and that’s why it’s so important to make sure that you know how to move away and stop safely.',
  '7':
      'Make sure that you drive in the correct position for the road on which you’re travelling. It’s important not only for your safety but also for the safety of other road users.',
  '8':
      'You must know what’s happening around you at all times and act safely on what you see.',
  '9':
      'You need to understand, and respond safely to, signals given by other motorists and give clear, well-timed signals to other road users so that they know what you’re planning to do.',
  '10':
      'These skills are found in all areas of driving. You should always be aware of what’s going on around you while planning what you need to do in response. Planning ahead can also save you fuel, because easing off the accelerator earlier means you may not need to use the brakes as often or as heavily.',
  '11':
      'Your speed should be based on various factors, including the condition of the road, weather and traffic, and the presence of pedestrians. Always drive within the speed limit.',
  '12':
      'In most cases when you’re driving, there will be other traffic on the road. You need to be able to deal safely and confidently when meeting, crossing and overtaking other vehicles.',
  '13':
      'Everything from the type of car and its fuel consumption to the way in which you drive influences the environment. You need to understand how to minimise the negative effects and how to contribute to keeping the air we breathe cleaner.',
  '14':
      'There are many different types of junction. You need to be able to negotiate any junction on any type of road safely, without holding up other traffic unnecessarily.',
  '15':
      'To deal with roundabouts safely and confidently, you should have a thorough understanding of the rules that apply when approaching and negotiating them.',
  '16':
      'You should be aware of the basic rules that apply to all pedestrian crossings but you also need to know the differences between each type of crossing.',
  'park_right_reverse':
      'Practise parking on the right and reversing safely, with effective observation and control.',
  'reverse_bay_parking':
      'Practise reversing into a parking bay and leaving it safely.',
  'front_bay_parking':
      'Practise driving forward into a parking bay and reversing out safely.',
  'parallel_parking':
      'Practise parking parallel to the kerb safely and with effective observation.',
  '20':
      'Effective scanning and reading of the road ahead will cut down the risk of having to make an emergency stop. If it’s unavoidable, brake as quickly as possible while keeping the car under full control.',
  '21':
      'Country roads can be trunk roads carrying heavy traffic or narrow lanes where there’s single-file traffic. You must be able to judge the safe speed to drive at, while taking account of the visibility, signs, hazards and other traffic, as well as road and weather conditions.',
  '22':
      'Some dual carriageways are similar to motorways, with the same speed limit and slip roads to join and leave. Unlike motorways, dual carriageways can have junctions and roundabouts where traffic can join, leave, cross and turn right from the carriageway.',
  '23':
      'Learner drivers can only drive on motorways with an approved driving instructor (ADI) and in a car fitted with dual controls that’s clearly displaying L plates. Your ADI will be able to tell you when you’re ready to take lessons on the motorway. However, motorway driving is not part of the driving test.',
  '24':
      'There are many factors that make driving in the dark more hazardous. Judging speed at night can be difficult, so be particularly careful at junctions.',
  '25':
      'You need to be aware of the effect some weather conditions, such as fog and low sun, can have on visibility. Other conditions, such as ice, snow and rain, can affect the way that your vehicle handles.',
  '26':
      'As a driver, you need to understand the responsibilities that you have to any passengers, whether they’re adults or children, and also how to secure any items that you’re transporting.',
  '27A':
      'Practise following road signs independently while maintaining safe control of the car.',
  '27B':
      'Practise following the instructor’s directions while making safe driving decisions.',
  '27C':
      'Practise following sat nav directions while staying aware of road signs and the surrounding traffic.',
};

// Preserve the original guide's relevant general descriptions for the
// customised items, without presenting new text as quotations from DVSA.
const dvsaCustomGuideDescriptions = <String, String>{
  'park_right_reverse':
      'You should be able to reverse smoothly and safely while under complete control. This includes reversing to the left and right around sweeping curves and sharp corners. Whether you’re parking at the side of the road or using a bay in a car park, you need to gain the skills to do this safely before you drive on your own.',
  'reverse_bay_parking':
      'Whether you’re parking at the side of the road or using a bay in a car park, you need to gain the skills to do this safely before you drive on your own.',
  'front_bay_parking':
      'Whether you’re parking at the side of the road or using a bay in a car park, you need to gain the skills to do this safely before you drive on your own.',
  'parallel_parking':
      'Whether you’re parking at the side of the road or using a bay in a car park, you need to gain the skills to do this safely before you drive on your own.',
  '27A':
      'You need to be able to drive and keep full controls when following directions from a sat nav or a series of traffic signs.',
  '27B':
      'You need to be able to drive and keep full controls when following directions from a sat nav or a series of traffic signs.',
  '27C':
      'You need to be able to drive and keep full controls when following directions from a sat nav or a series of traffic signs.',
};

const dvsaExplanationOnly = <String>{
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '26',
};
bool dvsaIsRated(String id) => !dvsaExplanationOnly.contains(id);
bool dvsaHasExplanation(String id) =>
    dvsaExplanationOnly.contains(id) || id == '16';

String dvsaSkillTitle(String id) {
  final name = dvsaSkills[id]!;
  // The five custom manoeuvres are numbered within their section, as
  // requested by the instructor. They replace the original DVSA items 17–20.
  final manoeuvreIndex = dvsaGroups['Manoeuvres']!.indexOf(id);
  if (manoeuvreIndex >= 0) {
    return '${manoeuvreIndex + 1}. $name';
  }
  return '$id. $name';
}

Map<String, dynamic> dvsaMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

Map<String, dynamic> dvsaSkill(dynamic tracker, String id) =>
    dvsaMap(dvsaMap(tracker)[id]);

int dvsaLevel(Map<String, dynamic> skill) {
  final level = skill['level'];
  return level is int && level >= 0 && level <= 5 ? level : 0;
}

bool dvsaIsExplained(Map<String, dynamic> skill) => skill['explained'] == true;

// Build only the requested changes; the timestamp is injected to make the
// transition rules testable without a live Firestore connection.
Map<String, dynamic> dvsaApplySkillUpdate(
  String id,
  Map<String, dynamic> skill, {
  required bool practised,
  int? requestedLevel,
  bool? explained,
  required Object timestamp,
}) {
  final result = <String, dynamic>{...skill};
  if (practised && dvsaIsRated(id)) {
    final oldLevel = dvsaLevel(skill);
    final level = requestedLevel ?? oldLevel;
    assert(level >= 0 && level <= 5);
    final dates = dvsaMap(skill['achievedAt']);
    if (level > 0 && dates['$level'] == null) {
      dates['$level'] = timestamp;
    }
    result.addAll({
      'level': level,
      'achievedAt': dates,
      'lastPractisedAt': timestamp,
      if (level != oldLevel) 'lastUpdatedAt': timestamp,
    });
  }
  if (explained != null && dvsaHasExplanation(id)) {
    result['explained'] = explained;
    if (explained) {
      if (!dvsaIsExplained(skill) || skill['explainedAt'] == null) {
        result['explainedAt'] = timestamp;
      }
    } else {
      // An explicit untick corrects a previously recorded explanation.
      result['explainedAt'] = null;
    }
  }
  return result;
}

String dvsaDate(BuildContext context, dynamic value) => value is Timestamp
    ? MaterialLocalizations.of(context).formatMediumDate(value.toDate().toLocal())
    : '—';

String dvsaExplanationStatus(
  BuildContext context,
  Map<String, dynamic> skill,
) {
  if (!dvsaIsExplained(skill)) return 'Not yet explained';
  final date = skill['explainedAt'];
  return date is Timestamp
      ? 'Explained on ${dvsaDate(context, date)}'
      : 'Explained (date not recorded)';
}

const dvsaCredit =
    'Source: Driver and Vehicle Standards Agency (DVSA), Learning to drive record. Open Government Licence v3.0. www.gov.uk/dvsa/record-pupils-driving-lessons. Tracker adapted for Pass with Pannu, with customised manoeuvres, route entries and explanation checkboxes.';
