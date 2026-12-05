import { onCall } from 'firebase-functions/v2/https';
import { FieldValue, Timestamp } from 'firebase-admin/firestore';
import { db } from '../firebase';
import { notifyUser } from '../services/notify';
import { appError, bool, num, optStr, requireAdmin, str } from './common';

/**
 * Announcements: a banner on every student's home screen, optionally with a push
 * notification (delivered even when the app is closed, via FCM like every other
 * notification in the app).
 *
 * Clients can READ `announcements` (rules) but never write: publishing and removing
 * go through these admin-only callables.
 */
const REGION = 'europe-west2';

/** The banner stays up for at least 24 hours; admins can extend it up to 90 days. */
export const MIN_DISPLAY_HOURS = 24;
export const MAX_DISPLAY_HOURS = 24 * 90;

/** Pushes to every active student, a small batch at a time. Returns the student count. */
async function pushToStudents(title: string, body: string): Promise<number> {
  const snap = await db.collection('users').where('role', '==', 'student').get();
  const uids = snap.docs.filter((d) => d.get('isActive') !== false).map((d) => d.id);
  const BATCH = 20;
  for (let i = 0; i < uids.length; i += BATCH) {
    // notifyUser never throws; it also stores the in-app notification history.
    await Promise.all(
      uids.slice(i, i + BATCH).map((uid) => notifyUser(uid, { title, body, type: 'announcement' })),
    );
  }
  return uids.length;
}

export const publishAnnouncement = onCall(
  { region: REGION, timeoutSeconds: 300, memory: '512MiB', maxInstances: 3 },
  async (request) => {
    const adminUid = requireAdmin(request);
    const message = str(request.data, 'message', 500);
    const title = optStr(request.data, 'title', 80);
    const hours = num(request.data, 'durationHours');
    const sendPush = bool(request.data, 'sendPush');

    if (!Number.isInteger(hours) || hours < MIN_DISPLAY_HOURS || hours > MAX_DISPLAY_HOURS) {
      throw appError(
        'invalid-argument',
        'invalid_duration',
        'The banner must be displayed for between 24 hours and 90 days.',
      );
    }

    const now = Timestamp.now();
    const ref = db.collection('announcements').doc();
    await ref.set({
      title: title ?? null,
      message,
      durationHours: hours,
      startsAt: now,
      expiresAt: Timestamp.fromMillis(now.toMillis() + hours * 3_600_000),
      status: 'active',
      pushRequested: sendPush,
      pushRecipients: 0,
      createdBy: adminUid,
      createdAt: FieldValue.serverTimestamp(),
    });

    let recipients = 0;
    if (sendPush) {
      recipients = await pushToStudents(title ?? 'Pass With Pannu', message);
      await ref.update({ pushRecipients: recipients, pushSentAt: FieldValue.serverTimestamp() });
    }
    return { success: true, id: ref.id, recipients };
  },
);

/** Takes a live banner down early (e.g. a typo). Students no longer see it. */
export const withdrawAnnouncement = onCall({ region: REGION }, async (request) => {
  requireAdmin(request);
  const id = str(request.data, 'id', 128);
  if (id.includes('/')) throw appError('invalid-argument', 'invalid_input', 'Invalid announcement.');
  const ref = db.collection('announcements').doc(id);
  const snap = await ref.get();
  if (!snap.exists) throw appError('not-found', 'not_found', 'Announcement not found.');
  await ref.update({ status: 'withdrawn', withdrawnAt: FieldValue.serverTimestamp() });
  return { success: true };
});