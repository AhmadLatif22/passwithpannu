import { DateTime } from 'luxon';
import { checkCandidate, computeAvailableSlots, STUDENT_START_TIMES } from './availability';
import { DEFAULT_SETTINGS } from './types';

const zone = 'Europe/London';
const local = (s: string) => DateTime.fromISO(s, { zone }).toJSDate();
const pickup = { lat: 52.9, lng: -1.5 };
const travel = { getMinutes: async () => 0 };
const settings = {
  ...DEFAULT_SETTINGS,
  minBookingNoticeHours: 0,
  workingHours: { ...DEFAULT_SETTINGS.workingHours, '2': { start: '07:00', end: '18:00' } },
};
const context = { settings, now: local('2026-10-26T08:00'), pickup, travel, bookings: [], blocks: [] };

test('students see exactly five anchored starts when their working day permits', async () => {
  const slots = await computeAvailableSlots(context, '2026-10-27');
  expect(slots.map(s => DateTime.fromJSDate(s.start, { zone }).toFormat('HH:mm'))).toEqual(STUDENT_START_TIMES);
  expect(slots.every(s => s.end.getTime() - s.start.getTime() === 7_200_000)).toBe(true);
});
test('students cannot bypass standard slots by calling createBooking directly', async () => {
  expect(await checkCandidate({ ...context, studentStandardSlots: true }, local('2026-10-27T09:30'))).toEqual({ ok: false, reason: 'misaligned' });
});
test('working hours and blocks remove affected student slots', async () => {
  const slots = await computeAvailableSlots({ ...context, blocks: [{ start: local('2026-10-27T09:30'), end: local('2026-10-27T10:00') }] }, '2026-10-27');
  expect(slots.map(s => DateTime.fromJSDate(s.start, { zone }).toFormat('HH:mm'))).not.toContain('09:15');
});
test('custom instructor start and end accepted when outside slot pattern', async () => {
  const start = local('2026-10-27T09:30');
  const end = local('2026-10-27T10:45');
  expect(await checkCandidate({ ...context, end, overrides: { skipAlignment: true, skipNotice: true } }, start)).toEqual({ ok: true });
});
test('overlapping instructor lesson requires explicit override', async () => {
  const start = local('2026-10-27T09:30');
  const end = local('2026-10-27T11:00');
  const bookings = [{ id: 'existing', start: local('2026-10-27T09:15'), end: local('2026-10-27T11:15'), location: pickup }];
  const overrides = { skipAlignment: true, skipNotice: true, skipTravel: true };
  expect(await checkCandidate({ ...context, end, bookings, overrides }, start)).toEqual({ ok: false, reason: 'overlap' });
  expect(await checkCandidate({ ...context, end, bookings, overrides: { ...overrides, skipOverlap: true } }, start)).toEqual({ ok: true });
});

test('instructor gets outside-hours warning but may override', async () => {
  const start = local('2026-10-27T17:00');
  const end = local('2026-10-27T19:00');
  expect(await checkCandidate({ ...context, end, overrides: { skipNotice: true, skipAlignment: true } }, start))
    .toEqual({ ok: false, reason: 'outside_hours' });
  expect(await checkCandidate({ ...context, end, overrides: { skipNotice: true, skipHours: true, skipAlignment: true } }, start))
    .toEqual({ ok: true });
});
