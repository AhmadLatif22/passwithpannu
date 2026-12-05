import { HttpsError } from 'firebase-functions/v2/https';
import { Firestore, Timestamp, Transaction } from 'firebase-admin/firestore';
import { db } from '../firebase';

/**
 * Blocks new scheduling actions once a student has
 * requested account deletion.
 *
 * Can run inside an existing Firestore transaction
 * to protect against concurrent deletion requests.
 */
export async function assertAccountNotDeleting(
  uid: string,
  tx?: Transaction,
): Promise<void> {
  const ref = db
    .collection('account_deletion_requests')
    .doc(uid);

  const snap = tx
    ? await tx.get(ref)
    : await ref.get();

  if (!snap.exists) return;

  const status = snap.get('status');

  if (
    status === 'pending' ||
    status === 'processing' ||
    status === 'completed'
  ) {
    throw new HttpsError(
      'failed-precondition',
      'This account has an account-deletion request. ' +
        'Please contact Pass With Pannu before making ' +
        'new lesson bookings.',
    );
  }
}

const CLOSED_BOOKING = ['cancelled', 'completed', 'rejected'];

export interface DeletionBlockers {
  bookings: Array<{ id: string; reference: string; status: string; start: string | null; lessonType: string }>;
  tests: Array<{ id: string; testAt: string | null; testCentre: string }>;
  requests: Array<{ id: string; type: string }>;
}

/**
 * What still has to be resolved before a student's account can be deleted. The review
 * screen and the deletion itself both use this, so they can never disagree.
 *
 *  - bookings: any lesson that is not cancelled / completed / rejected
 *  - tests:    driving tests that are still scheduled AND have not happened yet.
 *              A test whose time has passed needs nothing from the instructor (nothing
 *              ever flips old tests to "completed"), so it must not block deletion.
 *  - requests: change / cancellation requests waiting for a decision
 */
export async function findDeletionBlockers(
  uid: string,
  now: Date = new Date(),
  database: Firestore = db,
): Promise<DeletionBlockers> {
  const [bookings, tests, requests] = await Promise.all([
    database.collection('bookings').where('studentId', '==', uid).get(),
    database.collection('drivingTests').where('studentId', '==', uid).get(),
    database.collection('booking_requests').where('studentId', '==', uid).get(),
  ]);
  const iso = (v: unknown): string | null => (v instanceof Timestamp ? v.toDate().toISOString() : null);
  return {
    bookings: bookings.docs
      .filter((d) => !CLOSED_BOOKING.includes(d.get('status')))
      .map((d) => ({
        id: d.id,
        reference: d.get('reference') ?? '',
        status: d.get('status') ?? '',
        start: iso(d.get('startDateTime')),
        lessonType: d.get('lessonType') ?? '',
      })),
    tests: tests.docs
      .filter((d) => {
        if (d.get('status') !== 'scheduled') return false;
        const at = d.get('testAt');
        return !(at instanceof Timestamp) || at.toMillis() > now.getTime();
      })
      .map((d) => ({ id: d.id, testAt: iso(d.get('testAt')), testCentre: d.get('testCentre') ?? '' })),
    requests: requests.docs
      .filter((d) => d.get('status') === 'pending')
      .map((d) => ({ id: d.id, type: d.get('requestType') ?? d.get('type') ?? '' })),
  };
}