
import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { FieldValue } from 'firebase-admin/firestore';
import { db } from '../firebase';

import {
  TERMS_VERSION,
  TERMS_TEXT,
  TERMS_SHA256,
} from '../policies/terms_v1_1';

export const acceptStudentTerms = onCall(async (req) => {
  const uid = req.auth?.uid;

  if (!uid) {
    throw new HttpsError(
      'unauthenticated',
      'Sign in to accept the terms.',
    );
  }

  if (req.auth?.token.admin === true) {
    throw new HttpsError(
      'permission-denied',
      'This flow is for students only.',
    );
  }

  if (req.data?.version !== TERMS_VERSION) {
    throw new HttpsError(
      'failed-precondition',
      'Please update the app to review the current terms.',
    );
  }

  const userRef = db.collection('users').doc(uid);

  const acceptanceRef = userRef
    .collection('termsAcceptances')
    .doc(TERMS_VERSION);

  await db.runTransaction(async (tx) => {
    const [userSnap, acceptanceSnap] = await Promise.all([
      tx.get(userRef),
      tx.get(acceptanceRef),
    ]);

    if (!userSnap.exists || userSnap.get('role') !== 'student') {
      throw new HttpsError(
        'permission-denied',
        'A valid student profile is required.',
      );
    }

    const profileEmail = userSnap.get('email');
    const authEmail = req.auth?.token.email;

    if (
      typeof profileEmail !== 'string' ||
      typeof authEmail !== 'string' ||
      profileEmail.trim().toLowerCase() !==
        authEmail.trim().toLowerCase()
    ) {
      throw new HttpsError(
        'permission-denied',
        'The authenticated email does not match the student profile.',
      );
    }

    const isActive = userSnap.get('isActive') === true;

    const invitationStatus = userSnap.get('invitationStatus');
    const invitedBy = userSnap.get('invitedBy');

    const isPendingInvitation =
      !isActive &&
      !acceptanceSnap.exists &&
      userSnap.get('termsAccepted') !== true &&
      userSnap.get('termsVersion') == null &&
      ['invited', 'sent'].includes(invitationStatus) &&
      typeof invitedBy === 'string' &&
      invitedBy.trim().length > 0;

    // An inactive existing account cannot reactivate itself.
    if (!isActive && !isPendingInvitation) {
      throw new HttpsError(
        'permission-denied',
        'This account is inactive. Please contact your instructor.',
      );
    }

    const acceptedAt = acceptanceSnap.exists
      ? acceptanceSnap.get('acceptedAt')
      : FieldValue.serverTimestamp();

    // Keep the exact accepted document as an immutable record.
    if (!acceptanceSnap.exists) {
      tx.create(acceptanceRef, {
        uid,
        version: TERMS_VERSION,
        documentTitle:
          'Pass With Pannu Driving Lesson Terms & Conditions',
        effectiveDate: '2026-10-18',
        policyText: TERMS_TEXT,
        sha256: TERMS_SHA256,
        acceptedAt: FieldValue.serverTimestamp(),
        confirmation:
          'I have read and agree to the Terms & Conditions',
      });
    }

    const profileUpdate: Record<string, unknown> = {
      termsAccepted: true,
      termsVersion: TERMS_VERSION,
      termsAcceptedAt: acceptedAt,
      updatedAt: FieldValue.serverTimestamp(),
    };

    // Activation only applies to a verified first-time invitation.
    if (isPendingInvitation) {
      profileUpdate.isActive = true;
      profileUpdate.invitationStatus = 'active';
      profileUpdate.activatedAt =
        userSnap.get('activatedAt') ??
        FieldValue.serverTimestamp();
    }

    // For existing active students, never change account status.
    tx.update(userRef, profileUpdate);
  });

  return {
    success: true,
    version: TERMS_VERSION,
  };
});
