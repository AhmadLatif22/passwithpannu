import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pass_with_pannu/features/progress/dvsa_skills.dart';
import 'package:pass_with_pannu/features/progress/progress_autosave_queue.dart';

void main() {
  test('rapid edits save sequentially in their original order', () async {
    final gate = Completer<void>();
    final writes = <String>[];
    final queue = ProgressAutosaveQueue<String>(
      write: (change) async {
        writes.add(change);
        if (change == 'first') await gate.future;
      },
    );

    final first = queue.enqueue('first');
    final second = queue.enqueue('second');
    final third = queue.enqueue('third');
    expect(queue.isSaving, isTrue);
    expect(queue.hasPending, isTrue);
    expect(writes, ['first']);

    gate.complete();
    await Future.wait([first, second, third]);
    expect(writes, ['first', 'second', 'third']);
    expect(queue.isSaving, isFalse);
    expect(queue.hasPending, isFalse);
    expect(queue.error, isNull);
  });

  test('a failed edit waits for retry and is not lost or overtaken', () async {
    final attempts = <int>[];
    bool offline = true;
    final queue = ProgressAutosaveQueue<int>(
      write: (change) async {
        attempts.add(change);
        if (offline) throw StateError('Offline');
      },
    );

    await queue.enqueue(1);
    expect(queue.error, isA<StateError>());
    expect(queue.hasPending, isTrue);
    expect(queue.isSaving, isFalse);
    await queue.enqueue(2);
    await queue.enqueue(3);
    expect(attempts, [1]);

    offline = false;
    await queue.retry();
    expect(attempts, [1, 1, 2, 3]);
    expect(queue.error, isNull);
    expect(queue.hasPending, isFalse);
  });

  test('detaching the editor does not discard in-flight or queued writes', () async {
    final gate = Completer<void>();
    final writes = <int>[];
    int notifications = 0;
    final queue = ProgressAutosaveQueue<int>(
      write: (change) async {
        if (change == 1) await gate.future;
        writes.add(change);
      },
      onChanged: () => notifications++,
    );
    final first = queue.enqueue(1);
    final second = queue.enqueue(2);
    queue.detach();
    final before = notifications;
    gate.complete();
    await Future.wait([first, second]);
    expect(writes, [1, 2]);
    expect(notifications, before);
    expect(queue.hasPending, isFalse);
  });

  test('rapid rating changes and repeated practice preserve achievement dates',
      () async {
    final first = Timestamp.fromDate(DateTime.utc(2026, 12, 17));
    final second = Timestamp.fromDate(DateTime.utc(2026, 12, 18));
    final third = Timestamp.fromDate(DateTime.utc(2026, 12, 19));
    final gate = Completer<void>();
    final timestamps = [first, second, third];
    int index = 0;
    var skill = <String, dynamic>{
      'level': 2,
      'achievedAt': {'2': first},
      'other': 'preserve',
    };
    final queue = ProgressAutosaveQueue<int?>(
      write: (level) async {
        if (index == 0) await gate.future;
        skill = dvsaApplySkillUpdate(
          '15',
          skill,
          practised: true,
          requestedLevel: level,
          timestamp: timestamps[index++],
        );
      },
    );
    final prompted = queue.enqueue(3);
    final independent = queue.enqueue(4);
    final repeatedPractice = queue.enqueue(null);
    gate.complete();
    await Future.wait([prompted, independent, repeatedPractice]);
    expect(skill['level'], 4);
    expect(skill['achievedAt'], {'2': first, '3': first, '4': second});
    expect(skill['lastPractisedAt'], third);
    expect(skill['lastUpdatedAt'], second);
    expect(skill['other'], 'preserve');
  });
}
