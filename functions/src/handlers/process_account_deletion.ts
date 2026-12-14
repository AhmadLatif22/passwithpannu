import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret } from 'firebase-functions/params';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, Timestamp, QueryDocumentSnapshot } from 'firebase-admin/firestore';
import { randomUUID } from 'crypto';
import { db } from '../firebase';
import { findDeletionBlockers } from '../services/account_deletion_guard';

// IMPORTANT: This is an irreversible operation. Test in a separate Firebase project first.
// Retain *only* business records explicitly authorised by the controller, not all lessons.
const resendKey = defineSecret('RESEND_API_KEY');
const REGION = 'europe-west2';
const REQUESTS = 'account_deletion_requests';
const RETAINED = 'retained_business_records';
const reasons = ['tax_record', 'legal_obligation', 'active_legal_claim'] as const;
type Reason = typeof reasons[number];
type Instruction = { bookingId: string; reason: Reason; retainUntil: string };

function parsePlan(raw: unknown): Instruction[] {
  if (!Array.isArray(raw) || raw.length > 100) {
    throw new HttpsError('invalid-argument', 'Invalid retention plan.');
  }
  const ids = new Set<string>();
  return raw.map((entry: unknown) => {
    if (!entry || typeof entry !== 'object') throw new HttpsError('invalid-argument', 'Invalid retention item.');
    const value = entry as Record<string, unknown>;
    const { bookingId, reason, retainUntil } = value;
    if (typeof bookingId !== 'string' || !/^[a-zA-Z0-9_-]{1,160}$/.test(bookingId) ||
        typeof reason !== 'string' || !reasons.includes(reason as Reason) ||
        typeof retainUntil !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(retainUntil)) {
      throw new HttpsError('invalid-argument', 'Invalid booking ID, retention reason or date.');
    }
    const date = new Date(`${retainUntil}T00:00:00Z`);
    if (!Number.isFinite(date.getTime()) || date.toISOString().slice(0, 10) !== retainUntil || date.getTime() <= Date.now()) {
      throw new HttpsError('invalid-argument', 'Retention end date must be a valid future date.');
    }
    if (ids.has(bookingId)) throw new HttpsError('invalid-argument', 'Duplicate retained booking.');
    ids.add(bookingId);
    return { bookingId, reason: reason as Reason, retainUntil };
  });
}

async function deleteByField(collection: string, field: string, uid: string): Promise<void> {
  while (true) {
    const docs = await db.collection(collection).where(field, '==', uid).limit(150).get();
    if (docs.empty) return;
    const batch = db.batch();
    for (const doc of docs.docs) batch.delete(doc.ref);
    await batch.commit();
  }
}

// Deletion uses an expiring processing lease so a failed invocation can safely be retried.
// Each deletion step is idempotent. The approved plan is persisted BEFORE destructive work.
export const processAccountDeletion = onCall({
  region: REGION, timeoutSeconds: 540, memory: '1GiB', maxInstances: 3,
  secrets: [resendKey],
}, async (request) => {
  if (request.auth?.token.admin !== true) throw new HttpsError('permission-denied', 'Instructor access required.');
  const uid: unknown = request.data?.uid;
  if (typeof uid !== 'string' || !/^[a-zA-Z0-9_-]{8,160}$/.test(uid)) {
    throw new HttpsError('invalid-argument', 'Invalid student UID.');
  }
  const requestedPlan = parsePlan(request.data?.retainBookings ?? []);
  const requestRef = db.collection(REQUESTS).doc(uid);
  const userRef = db.collection('users').doc(uid);
  const initial = await requestRef.get();
  if (!initial.exists || !['pending', 'processing'].includes(initial.get('status'))) {
    throw new HttpsError('failed-precondition', 'A pending or interrupted request is required.');
  }
  const isResume = initial.get('status') === 'processing';
  const plan: Instruction[] = isResume ? parsePlan(initial.get('retentionPlan') ?? []) : requestedPlan;
  if (isResume && JSON.stringify(plan) !== JSON.stringify(requestedPlan)) {
    throw new HttpsError('failed-precondition', 'To resume, use the original approved retention plan.');
  }
  if (!isResume) {
    const profile = await userRef.get();
    if (!profile.exists || profile.get('role') !== 'student') {
      throw new HttpsError('failed-precondition', 'Student account not found.');
    }
    const blockers = await findDeletionBlockers(uid);
    if (blockers.bookings.length || blockers.tests.length || blockers.requests.length) {
      throw new HttpsError('failed-precondition', 'Resolve outstanding lessons, change requests and driving tests first.');
    }
    const bookings = await db.collection('bookings').where('studentId', '==', uid).get();
    const eligible = new Set(bookings.docs.map(d => d.id));
    if (plan.some(p => !eligible.has(p.bookingId))) {
      throw new HttpsError('invalid-argument', 'The retention plan includes a booking belonging to another student.');
    }
  }
  const lease = randomUUID();
  await db.runTransaction(async tx => {
    const snap = await tx.get(requestRef);
    const userSnapshot = await tx.get(userRef);
    const status = snap.get('status');
    if (status === 'completed') throw new HttpsError('failed-precondition', 'Already completed.');
    if (status === 'processing') {
      const until = snap.get('leaseUntil') as Timestamp | undefined;
      if (until && until.toMillis() > Date.now()) throw new HttpsError('aborted', 'Another deletion is in progress.');
      if (JSON.stringify(snap.get('retentionPlan') ?? []) !== JSON.stringify(plan)) {
        throw new HttpsError('failed-precondition', 'Retention plan mismatch.');
      }
    } else if (status !== 'pending') {
      throw new HttpsError('failed-precondition', 'Unexpected deletion status.');
    }
    tx.update(requestRef, {
      status: 'processing', retentionPlan: plan,
      lease, leaseUntil: Timestamp.fromMillis(Date.now() + 11 * 60_000),
      processedBy: request.auth!.uid, processingStartedAt: snap.get('processingStartedAt') ?? FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    // This locks out profile access where the document still exists.
    if (userSnapshot.exists) tx.update(userRef, { isActive: false, updatedAt: FieldValue.serverTimestamp() });
  });

  // Minimise retained records. No user ID, email, phone, pickup address or GPS.
  // Identifiable booking references are intentionally NOT retained.
  for (const item of plan) {
    const original = await db.collection('bookings').doc(item.bookingId).get();
    const retainedRef = db.collection(RETAINED).doc(item.bookingId);
    if (!original.exists) {
      if (!(await retainedRef.get()).exists) throw new Error(`Missing retention source ${item.bookingId}; manual reconciliation required.`);
      continue;
    }
    if (original.get('studentId') !== uid) throw new Error('Retention source ownership changed.');
    await retainedRef.set({
      recordType: 'lesson', lessonType: original.get('lessonType') ?? null,
      startDateTime: original.get('startDateTime') ?? null,
      durationMinutes: original.get('durationMinutes') ?? null,
      status: original.get('status') ?? null,
      retentionReason: item.reason,
      retainUntil: Timestamp.fromDate(new Date(`${item.retainUntil}T00:00:00Z`)),
      createdAt: FieldValue.serverTimestamp(),
    }, { merge: true });
  }

  // Admin notification content may include the student's name; remove references
  // associated with their bookings. Text-only notifications require an extra audit.
  const profile = await userRef.get();
  const name = (profile.get('fullName') as string | undefined)?.trim();
  const email = (profile.get('email') as string | undefined)?.trim();
  const bookingIds = new Set<string>();
  // The request document stores related booking IDs so retries can still scrub admin notices.
  const existingIds = (initial.get('bookingIds') as string[] | undefined) ?? [];
  existingIds.forEach(x => bookingIds.add(x));
  const currentBookings = await db.collection('bookings').where('studentId', '==', uid).get();
  currentBookings.docs.forEach(d => bookingIds.add(d.id));
  if (!isResume) await requestRef.update({ bookingIds: [...bookingIds] });
  // Page through notices; avoid loading the entire collection into memory.
  let lastNotice: QueryDocumentSnapshot | undefined;
  while (true) {
    let query = db.collection('notifications').orderBy('__name__').limit(150);
    if (lastNotice) query = query.startAfter(lastNotice);
    const page = await query.get();
    if (page.empty) break;
    lastNotice = page.docs[page.docs.length - 1];
    const batch = db.batch();
    let hasDelete = false;
    for (const doc of page.docs) {
      const val = doc.data();
      const body = `${val.title ?? ''} ${val.body ?? ''}`.toLowerCase();
      if (val.userId === uid || (typeof val.bookingId === 'string' && bookingIds.has(val.bookingId)) ||
          (name && name.length >= 5 && body.includes(name.toLowerCase())) ||
          (email && body.includes(email.toLowerCase()))) {
        batch.delete(doc.ref); hasDelete = true;
      }
    }
    if (hasDelete) await batch.commit();
  }
  await deleteByField('booking_requests', 'studentId', uid);
  // A manual diary block made from a driving test is stored as availability_blocks/test_<testId>.
  const testDocs = await db.collection('drivingTests').where('studentId', '==', uid).get();
  for (const t of testDocs.docs) {
    await db.collection('availability_blocks').doc(`test_${t.id}`).delete().catch(() => undefined);
  }
  await deleteByField('drivingTests', 'studentId', uid);
  await deleteByField('bookings', 'studentId', uid);
  await db.recursiveDelete(userRef);
  try { await getAuth().deleteUser(uid); }
  catch (error: unknown) {
    if ((error as { code?: string })?.code !== 'auth/user-not-found') throw error;
  }

  // Send a completion email before removing contact details from the request.
  // Delivery failure is logged but does not block deletion completion.
  const latest = await requestRef.get();
  const emailToNotify = latest.get('email');
  if (typeof emailToNotify === 'string' && emailToNotify.includes('@')) {
    try {

const response = await fetch('https://api.resend.com/emails', {
  method: 'POST',
  headers: {
    Authorization: `Bearer ${resendKey.value()}`,
    'Content-Type': 'application/json',
  },
  body: JSON.stringify({
    from: 'Pass With Pannu <bookings@updates.passwithpannu.com>',
    to: [emailToNotify],
    reply_to: 'passwithpannu@passwithpannu.com',
    subject: 'Your Pass With Pannu Account Has Been Deleted',

    html: `
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Account Deletion Confirmed</title>
</head>
<body style="margin:0;padding:32px 16px;background-color:#f5f6f8;font-family:Arial,Helvetica,sans-serif;">
  <table role="presentation" cellpadding="0" cellspacing="0" border="0"
    style="width:100%;max-width:640px;margin:0 auto;">
    <tr>
      <td style="background-color:#090c13;border-radius:16px;padding:40px 32px;color:#ffffff;">

        <h1 style="color:#407bff;font-size:30px;font-weight:800;margin:0 0 30px;">
          Pass With Pannu
        </h1>

        <h2 style="font-size:24px;color:#ffffff;margin:0 0 24px;">
          Account Deletion Confirmed
        </h2>

        <p style="font-size:16px;line-height:1.7;color:#e5e7eb;">
          Hello,
        </p>

        <p style="font-size:16px;line-height:1.7;color:#e5e7eb;">
          Your request to permanently delete your
          <strong>Pass With Pannu</strong> student account
          has been successfully processed.
        </p>

        <table role="presentation" cellpadding="0" cellspacing="0"
          style="width:100%;margin:24px 0;">
          <tr>
            <td style="background-color:#10251f;border:1px solid #21d48b;border-radius:10px;padding:16px;color:#21d48b;font-size:16px;font-weight:bold;">
              &#10003; Your account has been deleted successfully
            </td>
          </tr>
        </table>

        <p style="font-size:16px;line-height:1.7;color:#e5e7eb;">
          Your account access has been removed, and eligible
          personal information associated with your account
          has been deleted in accordance with our Privacy Policy.
        </p>

        <p style="font-size:16px;line-height:1.7;color:#e5e7eb;">
          Thank you for being part of Pass With Pannu.
        </p>

        <p style="font-size:16px;font-weight:700;color:#00d889;margin:30px 0 16px;">
          Master the Road to Success
        </p>

        <p style="font-size:15px;line-height:1.6;color:#ffffff;margin:0;">
          <strong>Pass With Pannu</strong><br>
          Derby, United Kingdom
        </p>

        <p style="font-size:13px;line-height:1.7;color:#a9b3c6;margin:28px 0 0;">
          If you did not request this deletion or have any questions,
          please contact
          <a href="mailto:passwithpannu@passwithpannu.com"
             style="color:#407bff;text-decoration:none;">
            Pass With Pannu
          </a>.
        </p>

      </td>
    </tr>
  </table>
</body>
</html>
`,

    text: `Pass With Pannu

Account Deletion Confirmed

Hello,

Your request to permanently delete your Pass With Pannu student account has been successfully processed.

Your account has been deleted successfully.

Your account access has been removed, and eligible personal information associated with your account has been deleted in accordance with our Privacy Policy.

Thank you for being part of Pass With Pannu.

Master the Road to Success

Pass With Pannu
Derby, United Kingdom

If you did not request this deletion or have any questions, please contact passwithpannu@passwithpannu.com.`,
  }),
});

if (!response.ok) {
  console.error(
    'Deletion email delivery failed',
    response.status,
    await response.text(),
  );
}
} catch (error) {
  console.error('Deletion email error', error);
}
}

  // Minimal audit retained; explicitly remove personal contact details and booking identifiers.
  await requestRef.set({
    status: 'completed', completedAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(), processedBy: request.auth!.uid,
    retainedRecordCount: plan.length,
  });
  return { success: true, status: 'completed', retainedRecordCount: plan.length };
});

// Retention expiry is automatic, not an indefinitely held copy.
export const expireRetainedBusinessRecords = onSchedule({ schedule: 'every day 03:00', timeZone: 'Europe/London', region: REGION }, async () => {
  while (true) {
    const docs = await db.collection(RETAINED).where('retainUntil', '<=', Timestamp.now()).limit(150).get();
    if (docs.empty) break;
    const batch = db.batch();
    docs.docs.forEach(doc => batch.delete(doc.ref));
    await batch.commit();
  }
});