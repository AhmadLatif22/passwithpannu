import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { db } from '../firebase';
import { findDeletionBlockers } from '../services/account_deletion_guard';

export const listAccountDeletions = onCall({ region: 'europe-west2' }, async request => {
  if (request.auth?.token.admin !== true) {
    throw new HttpsError('permission-denied', 'Instructor access required.');
  }
  const snapshot = await db.collection('account_deletion_requests').limit(200).get();
  const items = snapshot.docs.filter(d => ['pending', 'processing'].includes(d.get('status'))).map(d => ({
    uid: d.id,
    email: d.get('email') ?? '',
    status: d.get('status'),
    requestedAt: d.get('requestedAt')?.toDate?.()?.toISOString() ?? null,
    retentionPlan: d.get('retentionPlan') ?? [],
  }));
  items.sort((a, b) => (a.requestedAt ?? '').localeCompare(b.requestedAt ?? ''));
  return { items };
});

export const inspectAccountDeletion = onCall({ region: 'europe-west2' }, async request => {
  if (request.auth?.token.admin !== true) throw new HttpsError('permission-denied', 'Instructor access required.');
  const uid = request.data?.uid;
  if (typeof uid !== 'string' || !/^[a-zA-Z0-9_-]{8,160}$/.test(uid)) {
    throw new HttpsError('invalid-argument', 'Invalid student UID.');
  }
  const ref = db.collection('account_deletion_requests').doc(uid);
  const record = await ref.get();
  if (!record.exists || !['pending', 'processing'].includes(record.get('status'))) {
    throw new HttpsError('failed-precondition', 'No active deletion request.');
  }
  const [bookings, blockers] = await Promise.all([
    db.collection('bookings').where('studentId', '==', uid).get(),
    findDeletionBlockers(uid),
  ]);
  return {
    status: record.get('status'),
    retentionPlan: record.get('retentionPlan') ?? [],
    // Everything the student has (kept for older app versions).
    bookings: bookings.docs.map(d => ({
      id: d.id, reference: d.get('reference') ?? '', status: d.get('status') ?? '',
      start: d.get('startDateTime')?.toDate?.()?.toISOString() ?? null,
      lessonType: d.get('lessonType') ?? '',
    })),
    // What is actually blocking deletion right now.
    openBookings: blockers.bookings,
    scheduledTests: blockers.tests,
    pendingRequests: blockers.requests,
    outstandingTests: blockers.tests.length,
    outstandingRequests: blockers.requests.length,
  };
});