import { DateTime } from 'luxon';
import { assessInstructorStandardSlots } from './instructor_slots';
import { ScheduleContext } from './availability';
import { DEFAULT_SETTINGS } from './types';

const zone = 'Europe/London';
const date = '2026-11-02'; // Monday
const startAt = (hhmm: string) => DateTime.fromISO(`${date}T${hhmm}`, { zone }).toJSDate();
const pickup = { lat: 52.9225, lng: -1.4746 };
const makeContext = (minutes = 0): ScheduleContext => ({
  settings: {
    ...DEFAULT_SETTINGS,
    minBookingNoticeHours: 2000, // instructors must still see free slots
    workingHours: {
      ...DEFAULT_SETTINGS.workingHours,
      '1': { start: '07:00', end: '18:00' },
    },
  },
  now: startAt('06:00'),
  pickup,
  bookings: [],
  blocks: [],
  travel: { getMinutes: async () => minutes },
});

describe('admin-only standard-slot availability', () => {
  test('all five appear when genuinely available; student notice does not hide them', async () => {
    const result = await assessInstructorStandardSlots(makeContext(), date);
    expect(result.map((s) => s.slotId)).toEqual(['07:00', '09:15', '11:30', '13:45', '16:00']);
    expect(result.filter((s) => s.available)).toHaveLength(5);
    expect(result.every((s) => s.end.getTime() - s.start.getTime() === 120 * 60000)).toBe(true);
  });

  test('shorter saved working hours hide only outside-hours slots', async () => {
    const ctx = makeContext();
    ctx.settings.workingHours['1'] = { start: '09:00', end: '16:00' };
    const result = await assessInstructorStandardSlots(ctx, date);
    expect(result.filter((s) => s.available).map((s) => s.slotId)).toEqual(['09:15', '11:30', '13:45']);
    expect(result.find((s) => s.slotId === '07:00')?.reason).toBe('outside_hours');
  });

  test('one occupied standard slot hides only itself when pickups are co-located', async () => {
    const ctx = makeContext();
    ctx.bookings = [{ id: 'b1', start: startAt('09:15'), end: startAt('11:15'), location: pickup }];
    const result = await assessInstructorStandardSlots(ctx, date);
    expect(result.filter((s) => s.available).map((s) => s.slotId)).toEqual(['07:00', '11:30', '13:45', '16:00']);
    expect(result.find((s) => s.slotId === '09:15')?.reason).toBe('overlap');
  });

  test('real travel-time constraints explain a hidden adjacent slot', async () => {
    const ctx = makeContext(8);
    ctx.bookings = [{ id: 'b1', start: startAt('09:15'), end: startAt('11:15'), location: pickup }];
    const result = await assessInstructorStandardSlots(ctx, date);
    expect(result.find((s) => s.slotId === '11:30')?.reason).toBe('travel_before');
  });

  test('blocked periods hide only overlapping slots', async () => {
    const ctx = makeContext();
    ctx.blocks = [{ start: startAt('13:50'), end: startAt('14:05') }];
    const result = await assessInstructorStandardSlots(ctx, date);
    expect(result.find((s) => s.slotId === '13:45')?.reason).toBe('blocked');
    expect(result.filter((s) => s.available)).toHaveLength(4);
  });
});
