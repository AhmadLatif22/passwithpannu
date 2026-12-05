import { onDocumentWritten } from 'firebase-functions/v2/firestore';
import { FieldValue, Timestamp } from 'firebase-admin/firestore';
import { DateTime } from 'luxon';
import { REGION } from '../config';
import { db } from '../firebase';
import { notifyUser } from '../services/notify';
import { drivingTestReminder, studentNameFor } from '../services/driving_test';

const ZONE = 'Europe/London';

/**
 * Immediate notice for a driving test saved (or re-timed) AFTER its normal
 * "6 pm the evening before" reminder moment has already passed.
 *
 * - Saved earlier than that moment: nothing happens here, the 18:00 scheduler
 *   (sendLessonReminders) sends the usual reminder.
 * - Saved at/after that moment and before the test: the student is told straight away.
 *
 * Both paths claim the same `remindersSent.evening_<testAt>` flag inside a
 * transaction, so the student can never get two reminders for one test time.
 */
export const notifyDrivingTestSaved = onDocumentWritten(
  { document: 'drivingTests/{testId}', region: REGION },
  async (event) => {
    const after = event.data?.after;
    const before = event.data?.before;
    if (!after?.exists) return;

    const testAt = after.get('testAt') as Timestamp | undefined;
    if (!testAt || after.get('status') !== 'scheduled') return;
    const start = testAt.toMillis();

    // Only react to a NEW test or a CHANGED test time. This also ignores the
    // function's own `remindersSent` write and the scheduler's writes.
    if (
      before?.exists &&
      before.get('status') === 'scheduled' &&
      (before.get('testAt') as Timestamp | undefined)?.toMillis() === start
    ) return;

    const now = DateTime.now().setZone(ZONE);
    const testTime = DateTime.fromMillis(start, { zone: ZONE });
    if (testTime <= now) return; // already happened

    const reminderMoment = testTime.startOf('day').minus({ days: 1 }).set({ hour: 18 });
    if (now < reminderMoment) return; // the 6 pm scheduler will handle it

    const key = `evening_${start}`;
    const claimed = await db.runTransaction(async (tx) => {
      const latest = await tx.get(after.ref);
      if (
        latest.get('status') !== 'scheduled' ||
        (latest.get('testAt') as Timestamp | undefined)?.toMillis() !== start ||
        latest.get(`remindersSent.${key}`) === true
      ) return false;
      tx.update(after.ref, {
        [`remindersSent.${key}`]: true,
        updatedAt: FieldValue.serverTimestamp(),
      });
      return true;
    });
    if (!claimed) return;

    const studentId = after.get('studentId') as string | undefined;
    if (!studentId) return;
    const when = testTime.hasSame(now, 'day') ? 'today' : 'tomorrow';
    const msg = drivingTestReminder({
      name: await studentNameFor(studentId, after.get('studentName')),
      testAtMs: start,
      testCentre: after.get('testCentre'),
      when,
    });
    await notifyUser(studentId, { title: msg.title, body: msg.body, type: 'reminder' });
  },
);