import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { FieldValue } from 'firebase-admin/firestore';
import { db } from '../firebase';
import { assertAccountNotDeleting } from '../services/account_deletion_guard';
import { bool, latLng, requireAdmin, requireAuth, str } from './common';

/**
 * Admin-only: set, change or remove a student's saved HOME ADDRESS.
 *
 * It is used as the default pickup location when the instructor books a lesson, and
 * can still be overridden per lesson. Students cannot edit it (the Firestore rules only
 * let students change their name and phone), so it is written here with the Admin SDK.
 */
const UID = /^[a-zA-Z0-9_-]{8,160}$/;

export const setStudentHomeAddress = onCall({ region: 'europe-west2' }, async (request) => {
  requireAdmin(request);
  const uid = str(request.data, 'uid', 160);
  if (!UID.test(uid)) throw new HttpsError('invalid-argument', 'Invalid student.');

  const ref = db.collection('users').doc(uid);
  const snap = await ref.get();
  if (!snap.exists || snap.get('role') !== 'student') {
    throw new HttpsError('failed-precondition', 'Student account not found.');
  }

  if (bool(request.data, 'clear')) {
    await ref.update({
      homeAddress: FieldValue.delete(),
      homeLatitude: FieldValue.delete(),
      homeLongitude: FieldValue.delete(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    return { success: true, cleared: true };
  }

  const address = str(request.data, 'address', 300);
  const { lat, lng } = latLng(request.data, 'latitude', 'longitude');
  await ref.update({
    homeAddress: address,
    homeLatitude: lat,
    homeLongitude: lng,
    updatedAt: FieldValue.serverTimestamp(),
  });
  return { success: true, cleared: false };
});

/**
 * A student changes THEIR OWN saved home address (Profile screen). Writes only the three
 * address fields of the caller's own profile; Firestore rules still stop students writing
 * anything else on their user document.
 */
export const updateMyHomeAddress = onCall({ region: 'europe-west2' }, async (request) => {
  const uid = requireAuth(request);
  const ref = db.collection('users').doc(uid);
  const clear = bool(request.data, 'clear');
  const address = clear ? '' : str(request.data, 'address', 300);
  const coords = clear ? null : latLng(request.data, 'latitude', 'longitude');

  await db.runTransaction(async (tx) => {
    await assertAccountNotDeleting(uid, tx);
    const snap = await tx.get(ref);
    if (!snap.exists || snap.get('role') !== 'student') {
      throw new HttpsError('failed-precondition', 'Student account not found.');
    }
    tx.update(
      ref,
      coords
        ? { homeAddress: address, homeLatitude: coords.lat, homeLongitude: coords.lng, updatedAt: FieldValue.serverTimestamp() }
        : {
            homeAddress: FieldValue.delete(),
            homeLatitude: FieldValue.delete(),
            homeLongitude: FieldValue.delete(),
            updatedAt: FieldValue.serverTimestamp(),
          },
    );
  });
  return { success: true, cleared: clear };
});