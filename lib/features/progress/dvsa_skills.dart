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
const dvsaGroups = <String, List<int>>{
  'Basics': [1, 2, 3, 4],
  'Control and positioning': [5, 6, 7],
  'Observations, signalling and planning': [8, 9, 10, 11, 12, 13],
  'Junctions, roundabouts and crossings': [14, 15, 16],
  'Manoeuvres': [17, 18, 19, 20],
  'Road types': [21, 22, 23],
  'Driving conditions': [24, 25, 26],
  'Following routes': [27],
};
const dvsaSkills = <String>[
  'Legal responsibilities',
  'Safety checks',
  'Cockpit checks',
  'Security',
  'Controls and instruments',
  'Moving away and stopping',
  'Safe positioning',
  'Mirrors – vision and use',
  'Signals',
  'Anticipation and planning',
  'Use of speed',
  'Other traffic',
  'Fuel-efficient driving',
  'Junctions',
  'Roundabouts',
  'Pedestrian crossings',
  'Reversing',
  'Turning the car around',
  'Parking',
  'Emergency stop',
  'Country roads',
  'Dual carriageways',
  'Motorways',
  'Driving in the dark',
  'Weather conditions',
  'Passengers and loads',
  'Independent driving and using a sat nav',
];
const dvsaDescriptions = <String>[
  'As a driver, it’s your responsibility to know how the law relates to both yourself and your vehicle, so make sure that you’re up to date with the rules and regulations.',
  'It’s important that your car is in good working order before you start the engine. You need to be aware of what to check, how to do it and how often to do it.',
  'These checks may be simple, but they’re essential. The car you’re using needs to be comfortable and ready for you to drive before you start the engine.',
  'This covers not only the security of your vehicle but also its contents and your personal security. You need to be aware of the ways that you can reduce the risks.',
  'You need to concentrate on what’s happening around you when you’re driving, so operating the vehicle’s controls should become second nature.',
  'You have to move away and stop every time you drive and that’s why it’s so important to make sure that you know how to move away and stop safely.',
  'Make sure that you drive in the correct position for the road on which you’re travelling. It’s important not only for your safety but also for the safety of other road users.',
  'You must know what’s happening around you at all times and act safely on what you see.',
  'You need to understand, and respond safely to, signals given by other motorists and give clear, well-timed signals to other road users so that they know what you’re planning to do.',
  'These skills are found in all areas of driving. You should always be aware of what’s going on around you while planning what you need to do in response. Planning ahead can also save you fuel, because easing off the accelerator earlier means you may not need to use the brakes as often or as heavily.',
  'Your speed should be based on various factors, including the condition of the road, weather and traffic, and the presence of pedestrians. Always drive within the speed limit.',
  'In most cases when you’re driving, there will be other traffic on the road. You need to be able to deal safely and confidently when meeting, crossing and overtaking other vehicles.',
  'Everything from the type of car and its fuel consumption to the way in which you drive influences the environment. You need to understand how to minimise the negative effects and how to contribute to keeping the air we breathe cleaner.',
  'There are many different types of junction. You need to be able to negotiate any junction on any type of road safely, without holding up other traffic unnecessarily.',
  'To deal with roundabouts safely and confidently, you should have a thorough understanding of the rules that apply when approaching and negotiating them.',
  'You should be aware of the basic rules that apply to all pedestrian crossings but you also need to know the differences between each type of crossing.',
  'You should be able to reverse smoothly and safely while under complete control. This includes reversing to the left and right around sweeping curves and sharp corners.',
  'To turn your vehicle around, it’s often easiest and safest to use a roundabout or reverse into a side street. However, if these options are not available, you may need to turn your vehicle around in the road.',
  'Whether you’re parking at the side of the road or using a bay in a car park, you need to gain the skills to do this safely before you drive on your own.',
  'Effective scanning and reading of the road ahead will cut down the risk of having to make an emergency stop. If it’s unavoidable, brake as quickly as possible while keeping the car under full control.',
  'Country roads can be trunk roads carrying heavy traffic or narrow lanes where there’s single-file traffic. You must be able to judge the safe speed to drive at, while taking account of the visibility, signs, hazards and other traffic, as well as road and weather conditions.',
  'Some dual carriageways are similar to motorways, with the same speed limit and slip roads to join and leave. Unlike motorways, dual carriageways can have junctions and roundabouts where traffic can join, leave, cross and turn right from the carriageway.',
  'Learner drivers can only drive on motorways with an approved driving instructor (ADI) and in a car fitted with dual controls that’s clearly displaying L plates. Your ADI will be able to tell you when you’re ready to take lessons on the motorway. However, motorway driving is not part of the driving test.',
  'There are many factors that make driving in the dark more hazardous. Judging speed at night can be difficult, so be particularly careful at junctions.',
  'You need to be aware of the effect some weather conditions, such as fog and low sun, can have on visibility. Other conditions, such as ice, snow and rain, can affect the way that your vehicle handles.',
  'As a driver, you need to understand the responsibilities that you have to any passengers, whether they’re adults or children, and also how to secure any items that you’re transporting.',
  'You need to be able to drive and keep full controls when following directions from a sat nav or a series of traffic signs.',
];
Map<String, dynamic> dvsaMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
Map<String, dynamic> dvsaSkill(dynamic tracker, int id) =>
    dvsaMap(dvsaMap(tracker)['$id']);
int dvsaLevel(Map<String, dynamic> skill) {
  final level = skill['level'];
  return level is int && level >= 0 && level <= 5 ? level : 0;
}

String dvsaDate(BuildContext context, dynamic value) => value is Timestamp
    ? MaterialLocalizations.of(
        context,
      ).formatMediumDate(value.toDate().toLocal())
    : '—';
const dvsaCredit =
    'Source: Driver and Vehicle Standards Agency (DVSA), Learning to drive record. Open Government Licence v3.0. www.gov.uk/dvsa/record-pupils-driving-lessons';
