import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { FieldValue } from 'firebase-admin/firestore';
import { db } from '../firebase';
import { requireAdmin } from './common';

/**
 * Admin-initiated student deletion.
 *
 * This only OPENS a deletion request. The existing, audited pipeline then does the
 * work: the admin reviews outstanding lessons / retention in the review screen and
 * confirms, and `processAccountDeletion` performs the irreversible deletion
 * (Firestore data, then the sign-in account). Nothing is deleted by these functions.
 */
const REGION = 'europe-west2';
const REQUESTS = 'account_deletion_requests';
const UID = /^[a-zA-Z0-9_-]{8,160}$/;

function studentUid(data: unknown): string {
  const uid = (data as { uid?: unknown } | undefined)?.uid;
  if (typeof uid !== 'string' || !UID.test(uid)) {
    throw new HttpsError('invalid-argument', 'Invalid student.');
  }
  return uid;
}

export const adminRequestAccountDeletion = onCall({ region: REGION }, async (request) => {
  const adminUid = requireAdmin(request);
  const uid = studentUid(request.data);
  const userRef = db.collection('users').doc(uid);
  const requestRef = db.collection(REQUESTS).doc(uid);

  const result = await db.runTransaction(async (tx) => {
    const [user, existing] = await Promise.all([tx.get(userRef), tx.get(requestRef)]);

    // Only student accounts can be deleted here: never an admin.
    if (!user.exists || user.get('role') !== 'student') {
      throw new HttpsError('failed-precondition', 'Student account not found.');
    }
    if (existing.exists) {
      const status = existing.get('status');
      if (status === 'pending' || status === 'processing') return { status, created: false };
      if (status === 'completed') {
        throw new HttpsError('failed-precondition', 'This account has already been deleted.');
      }
    }
    tx.set(requestRef, {
      uid,
      email: user.get('email') ?? null,
      status: 'pending',
      requestedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      source: 'admin_panel',
      requestedBy: adminUid,
      processedAt: null,
    });
    return { status: 'pending', created: true };
  });

  return { success: true, ...result };
});

/**
 * Withdraws a deletion request that was opened from the admin panel and has not been
 * processed yet (e.g. the admin changed their mind on the review screen), so the
 * student is not left blocked from booking. Student-initiated requests and requests
 * already being processed cannot be cancelled here.
 */
export const adminCancelAccountDeletion = onCall({ region: REGION }, async (request) => {
  requireAdmin(request);
  const uid = studentUid(request.data);
  const requestRef = db.collection(REQUESTS).doc(uid);

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(requestRef);
    if (!snap.exists) return;
    if (snap.get('status') !== 'pending' || snap.get('source') !== 'admin_panel') {
      throw new HttpsError(
        'failed-precondition',
        'Only an unprocessed deletion started from the admin panel can be cancelled.',
      );
    }
    tx.delete(requestRef);
  });

  return { success: true };
});