import { Firestore, Timestamp } from 'firebase-admin/firestore';
import { DateTime } from 'luxon';
import { readSchedule } from './schedule';
import { assessInstructorStandardSlots } from '../domain/instructor_slots';
import { DEFAULT_SETTINGS, occupiesDiary } from '../domain/types';

const zone = 'Europe/London';
const date = '2026-11-02';
const at = (time: string) => DateTime.fromISO(`${date}T${time}`, { zone }).toJSDate();
const location = { lat: 52.9225, lng: -1.4746 };

type TestBooking = { id: string; status: string; start: string; end: string };

/** A minimal Firestore query stub: mirrors the stored status fields, not UI labels. */
function fakeFirestore(records: TestBooking[]): Firestore {
  const bookings = records.map(({ id, status, start, end }) => ({
    id,
    get: (field: string) => ({
      status,
      startDateTime: Timestamp.fromDate(at(start)),
      endDateTime: Timestamp.fromDate(at(end)),
      pickupLatitude: location.lat,
      pickupLongitude: location.lng,
    } as Record<string, unknown>)[field],
  }));
  return {
    collection(name: string) {
      return {
        where() {
          return { get: async () => ({ docs: name === 'bookings' ? bookings : [] }) };
        },
      };
    },
  } as unknown as Firestore;
}

async function freeStartTimes(records: TestBooking[], excludeBookingId?: string): Promise<string[]> {
  const diary = await readSchedule(fakeFirestore(records), null, date, zone, excludeBookingId);
  const results = await assessInstructorStandardSlots({
    settings: {
      ...DEFAULT_SETTINGS,
      workingHours: { ...DEFAULT_SETTINGS.workingHours, '1': { start: '07:00', end: '18:00' } },
    },
    now: at('06:00'),
    pickup: location,
    travel: { getMinutes: async () => 0 },
    ...diary,
  }, date);
  return results.filter((r) => r.available).map((r) => r.slotId);
}

describe('diary occupation based on actual booking state', () => {
  test('only confirmed and change/cancellation-requested CONFIRMED lessons reserve a slot', () => {
    for (const state of ['confirmed', 'changeRequested', 'cancellationRequested']) {
      expect(occupiesDiary(state)).toBe(true);
    }
    for (const state of ['pending', 'cancelled', 'rejected', 'completed', 'declined', null, undefined]) {
      expect(occupiesDiary(state)).toBe(false);
    }
  });

  test('cancelled, declined, pending and completed records do not affect availability', async () => {
    const records: TestBooking[] = [
      { id: 'cancelled', status: 'cancelled', start: '07:00', end: '09:00' },
      { id: 'declined', status: 'rejected', start: '09:15', end: '11:15' },
      { id: 'unapproved', status: 'pending', start: '11:30', end: '13:30' },
      { id: 'completed', status: 'completed', start: '13:45', end: '15:45' },
    ];
    expect(await freeStartTimes(records)).toEqual(['07:00', '09:15', '11:30', '13:45', '16:00']);
  });

  test('confirmed lessons still block their time, not other free slots', async () => {
    const records: TestBooking[] = [
      { id: 'confirmed', status: 'confirmed', start: '09:15', end: '11:15' },
      { id: 'cancelled', status: 'cancelled', start: '13:45', end: '15:45' },
    ];
    expect(await freeStartTimes(records)).toEqual(['07:00', '11:30', '13:45', '16:00']);
  });

  test('two pending requests can coexist, but a confirmed approval claims the slot', async () => {
    const records: TestBooking[] = [
      { id: 'request-a', status: 'pending', start: '09:15', end: '11:15' },
      { id: 'request-b', status: 'pending', start: '09:15', end: '11:15' },
    ];
    // Neither unapproved request reserves the slot.
    expect(await freeStartTimes(records)).toContain('09:15');
    // Once an instructor approves one, subsequent checks MUST see a conflict.
    records[0].status = 'confirmed';
    expect(await freeStartTimes(records)).not.toContain('09:15');
  });

  test('a pending cancellation still holds the lesson until approved', async () => {
    const records: TestBooking[] = [
      { id: 'requested', status: 'cancellationRequested', start: '09:15', end: '11:15' },
      { id: 'change', status: 'changeRequested', start: '13:45', end: '15:45' },
    ];
    expect(await freeStartTimes(records)).toEqual(['07:00', '11:30', '16:00']);
  });

  test('slot reopens immediately after the confirmed booking is cancelled', async () => {
    const records: TestBooking[] = [
      { id: 'lesson', status: 'confirmed', start: '09:15', end: '11:15' },
    ];
    expect(await freeStartTimes(records)).not.toContain('09:15');
    records[0].status = 'cancelled';
    expect(await freeStartTimes(records)).toContain('09:15');
  });

  test('moving a lesson excludes the lesson itself, but not other confirmed lessons', async () => {
    const records: TestBooking[] = [
      { id: 'moving', status: 'confirmed', start: '09:15', end: '11:15' },
      { id: 'other', status: 'confirmed', start: '13:45', end: '15:45' },
    ];
    expect(await freeStartTimes(records, 'moving')).toEqual(['07:00', '09:15', '11:30', '16:00']);
  });
});
