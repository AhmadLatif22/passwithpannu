import { DateTime } from 'luxon';
import { db } from '../firebase';

export const TEST_ZONE = 'Europe/London';

/** Instructor collects the student one hour before the test. */
export const PICKUP_LEAD_MINUTES = 60;
/** Diary is blocked from pickup for 2 h 30 min => test time + 90 minutes. */
export const BLOCK_AFTER_TEST_MINUTES = 90;

/** Diary-blocking window for a test: [test - 1 h, test + 1 h 30 min). */
export function drivingTestWindow(testAt: Date): { start: Date; end: Date } {
  return {
    start: new Date(testAt.getTime() - PICKUP_LEAD_MINUTES * 60_000),
    end: new Date(testAt.getTime() + BLOCK_AFTER_TEST_MINUTES * 60_000),
  };
}

const clock = (ms: number): string => DateTime.fromMillis(ms, { zone: TEST_ZONE }).toFormat('h:mm a');

/** Student's name for the message: stored on the test, else their profile. */
export async function studentNameFor(studentId: string, stored?: unknown): Promise<string> {
  if (typeof stored === 'string' && stored.trim()) return stored.trim();
  try {
    const snap = await db.collection('users').doc(studentId).get();
    const name = snap.get('fullName');
    if (typeof name === 'string' && name.trim()) return name.trim();
  } catch {
    /* fall through */
  }
  return 'there';
}

/**
 * The client-approved reminder wording. `when` is "tomorrow" for the normal
 * 6 pm reminder, or "today" when a test is saved on the day itself.
 * Pickup time is always one hour before the test.
 */
export function drivingTestReminder(args: {
  name: string;
  testAtMs: number;
  testCentre?: unknown;
  when: 'today' | 'tomorrow';
}): { title: string; body: string } {
  const centre =
    typeof args.testCentre === 'string' && args.testCentre.trim() ? args.testCentre.trim() : 'your test centre';
  const testTime = clock(args.testAtMs);
  const pickupTime = clock(args.testAtMs - PICKUP_LEAD_MINUTES * 60_000);
  return {
    title: 'Driving test reminder',
    body:
      `Hi ${args.name},\n\n` +
      `This is a reminder that your driving test is ${args.when} at ${testTime} at ${centre}.\n\n` +
      `Your instructor will collect you one hour before your test, at ${pickupTime}.\n\n` +
      `Please make sure you bring your provisional driving licence with you, as you will need it for your driving test.\n\n` +
      `Good luck with your test!\n\n` +
      `Pass with Pannu`,
  };
}