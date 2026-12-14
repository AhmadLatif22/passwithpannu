import { DateTime } from 'luxon';

export const TEST_ZONE = 'Europe/London';

/** The instructor collects the student one hour before the test. */
export const PICKUP_LEAD_MINUTES = 60;

const clock = (ms: number): string => DateTime.fromMillis(ms, { zone: TEST_ZONE }).toFormat('h:mm a');

/**
 * Short reminder sent to the student at 6 pm the evening before (or straight away when a
 * test is saved after that moment). Test time, pickup time and the licence reminder only:
 * no pickup address. `when` is "tomorrow" normally, or "today" for a same-day late save.
 */
export function drivingTestReminder(args: {
  testAtMs: number;
  when: 'today' | 'tomorrow';
}): { title: string; body: string } {
  const testTime = clock(args.testAtMs);
  const pickupTime = clock(args.testAtMs - PICKUP_LEAD_MINUTES * 60_000);
  return {
    title: 'Driving test reminder',
    body:
      `Your driving test is ${args.when} at ${testTime}. ` +
      `Your instructor will collect you at ${pickupTime}. ` +
      `Please bring your provisional driving licence.`,
  };
}