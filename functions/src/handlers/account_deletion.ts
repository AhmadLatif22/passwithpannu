
import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { FieldValue } from 'firebase-admin/firestore';
import { db } from '../firebase';

export const requestAccountDeletion = onCall(
  { region: 'europe-west2' },
  async (request) => {
  const uid = request.auth?.uid;

  if (!uid) {
    throw new HttpsError(
      'unauthenticated',
      'Please sign in to request account deletion.',
    );
  }

  if (request.auth?.token.admin === true) {
    throw new HttpsError(
      'permission-denied',
      'This request is only available for student accounts.',
    );
  }

  const userRef = db.collection('users').doc(uid);
  const deletionRef = db.collection('account_deletion_requests').doc(uid);

  const result = await db.runTransaction(async (tx) => {
    const [userSnap, deletionSnap] = await Promise.all([
      tx.get(userRef),
      tx.get(deletionRef),
    ]);

    if (!userSnap.exists || userSnap.get('role') !== 'student') {
      throw new HttpsError(
        'permission-denied',
        'A valid student account is required.',
      );
    }

    if (deletionSnap.exists) {
      const status = deletionSnap.get('status');

      if (status === 'pending' || status === 'processing') {
        return { status, alreadyRequested: true };
      }

      if (status === 'completed') {
        throw new HttpsError(
          'failed-precondition',
          'This account deletion has already been completed.',
        );
      }
    }

    tx.set(deletionRef, {
      uid,
      email: userSnap.get('email') ?? request.auth?.token.email ?? null,
      status: 'pending',
      requestedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      source: 'student_app',
      processedAt: null,
    });

    return { status: 'pending', alreadyRequested: false };
  });

  return { success: true, ...result };
});
