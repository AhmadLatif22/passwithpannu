import { Firestore, Query, Timestamp, Transaction } from 'firebase-admin/firestore';
import { BusyBooking, TimeBlock } from '../domain/availability';
import { dayBounds } from '../domain/time';
import { occupiesDiary } from '../domain/types';
import { BLOCK_AFTER_TEST_MINUTES, drivingTestWindow } from './driving_test';

export interface ScheduleSnapshot {
  bookings: BusyBooking[];
  blocks: TimeBlock[];
}

/**
 * Reads only active, instructor-approved bookings and availability blocks for [dateKey].
 * Pending, rejected, cancelled and completed records remain in Firestore for history,
 * but are excluded from both overlap and travel-time checks.
 * Scheduled driving tests also block the diary: from 1 h before the test until
 * 1 h 30 min after it (2 h 30 min in total), so no lesson can be booked then.
 * Pass [tx] to read inside a transaction.
 * Queries use a single field each, so no composite indexes are needed.
 */
export async function readSchedule(
  db: Firestore,
  tx: Transaction | null,
  dateKey: string,
  zone: string,
  excludeBookingId?: string,
): Promise<ScheduleSnapshot> {
  const run = (q: Query) => (tx ? tx.get(q) : q.get());
  const { start, end } = dayBounds(dateKey, zone);
  const [bSnap, blSnap, tSnap] = await Promise.all([
    run(db.collection('bookings').where('dayKey', '==', dateKey)),
    run(db.collection('availability_blocks').where('endDateTime', '>', Timestamp.fromDate(start))),
    // Single-field range (no composite index); the upper bound is filtered below.
    run(db.collection('drivingTests').where('testAt', '>=', Timestamp.fromMillis(start.getTime() - BLOCK_AFTER_TEST_MINUTES * 60_000))),
  ]);

  const bookings: BusyBooking[] = bSnap.docs
    .filter((d) => d.id !== excludeBookingId && occupiesDiary(d.get('status')))
    .map((d) => ({
      id: d.id,
      start: (d.get('startDateTime') as Timestamp).toDate(),
      end: (d.get('endDateTime') as Timestamp).toDate(),
      location: { lat: d.get('pickupLatitude') as number, lng: d.get('pickupLongitude') as number },
    }));

  const blocks: TimeBlock[] = blSnap.docs
    .map((d) => ({ start: (d.get('startDateTime') as Timestamp).toDate(), end: (d.get('endDateTime') as Timestamp).toDate() }))
    .filter((b) => b.start.getTime() < end.getTime());

  const testBlocks: TimeBlock[] = tSnap.docs
    .filter((d) => d.get('status') === 'scheduled' && d.get('testAt'))
    .map((d) => drivingTestWindow((d.get('testAt') as Timestamp).toDate()))
    .filter((w) => w.end.getTime() > start.getTime() && w.start.getTime() < end.getTime());

  return { bookings, blocks: [...blocks, ...testBlocks] };
}