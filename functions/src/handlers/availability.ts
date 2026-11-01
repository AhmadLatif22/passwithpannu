import { onCall } from 'firebase-functions/v2/https';
import { Timestamp } from 'firebase-admin/firestore';
import { DateTime } from 'luxon';
import { db } from '../firebase';
import { mapsKey } from '../config';
import { computeAvailableSlots, STUDENT_LESSON_MINUTES } from '../domain/availability';
import { studentMayRequestChange } from '../domain/rules';
import { assessInstructorStandardSlots } from '../domain/instructor_slots';
import { LESSON_TYPES } from '../domain/types';
import { createTravelService } from '../travel/providers';
import { loadSettings } from '../services/settings';
import { readSchedule } from '../services/schedule';
import { appError, dateKey, enumOf, latLng, optStr, requireAdmin, requireAuth, str } from './common';
import { isoWeekday } from '../domain/time';

/**
 * Live availability for one day, specific to the student's pickup location
 * (travel time is checked both from the previous and to the next lesson).
 * Lesson type is validated and echoed; both types share one diary.
 */
export const getAvailableSlots = onCall({ secrets: [mapsKey] }, async (req) => {
  requireAuth(req);
  const date = dateKey(req.data, 'date');
  enumOf(req.data, 'lessonType', LESSON_TYPES);
  const pickup = latLng(req.data, 'pickupLatitude', 'pickupLongitude');
  const settings = await loadSettings();
  const travel = createTravelService(settings, mapsKey.value(), db);
  const sched = await readSchedule(db, null, date, settings.timezone);
  const slots = await computeAvailableSlots({ settings, now: new Date(), pickup, travel, ...sched }, date);
  return {
    durationMinutes: STUDENT_LESSON_MINUTES,
    slots: slots.map((s) => ({ start: s.start.toISOString(), end: s.end.toISOString() })),
  };
});

/** Which days of a month (yyyy-MM) have at least one bookable slot, so the calendar can grey out the rest. */
export const getAvailableDates = onCall({ secrets: [mapsKey] }, async (req) => {
  requireAuth(req);
  const month = str(req.data, 'month', 7); // "2026-10"
  if (!/^\d{4}-\d{2}$/.test(month)) throw new Error('bad month');
  const pickup = latLng(req.data, 'pickupLatitude', 'pickupLongitude');
  const settings = await loadSettings();
  const travel = createTravelService(settings, mapsKey.value(), db);
  const zone = settings.timezone;

  const first = DateTime.fromISO(`${month}-01`, { zone });
  const today = DateTime.now().setZone(zone).startOf('day');
  const last = today.plus({ days: settings.maxAdvanceBookingDays });
  const keys: string[] = [];
  for (let d = first; d.month === first.month; d = d.plus({ days: 1 })) {
    if (d >= today && d <= last) keys.push(d.toFormat('yyyy-MM-dd'));
  }

  const available: string[] = [];
  for (let i = 0; i < keys.length; i += 8) {
    const batch = keys.slice(i, i + 8);
    const results = await Promise.all(
      batch.map(async (k) => {
        const sched = await readSchedule(db, null, k, zone);
        const slots = await computeAvailableSlots({ settings, now: new Date(), pickup, travel, ...sched }, k, { stopAtFirst: true });
        return slots.length > 0 ? k : null;
      }),
    );
    available.push(...results.filter((k): k is string => k !== null));
  }
  return { dates: available };
});


/**
 * Instructor's AVAILABLE standard slots for a chosen date and pickup point.
 * A moved booking is excluded from its own conflict check. Only admin claims
 * may exclude a booking; students never call this endpoint.
 *
 * Custom times are intentionally NOT returned here: admins can enter those
 * separately, and the existing admin save action gives conflict warnings.
 */
export const getInstructorAvailableSlots = onCall({ secrets: [mapsKey] }, async (req) => {
  requireAdmin(req);
  const date = dateKey(req.data, 'date');
  const pickup = latLng(req.data, 'pickupLatitude', 'pickupLongitude');
  const excludeBookingId = optStr(req.data, 'excludeBookingId', 128);
  const settings = await loadSettings();
  const travel = createTravelService(settings, mapsKey.value(), db);
  const sched = await readSchedule(db, null, date, settings.timezone, excludeBookingId);
  const assessments = await assessInstructorStandardSlots(
    { settings, now: new Date(), pickup, travel, ...sched }, date,
  );
  const weekday = String(isoWeekday(date, settings.timezone));
  return {
    date,
    timezone: settings.timezone,
    // Helps diagnose real restrictions without exposing other students' data.
    workingHours: settings.workingHours[weekday] ?? null,
    slots: assessments.filter((a) => a.available).map((a) => ({
      slotId: a.slotId,
      start: a.start.toISOString(),
      end: a.end.toISOString(),
    })),
    diagnostics: assessments.map((a) => ({
      slotId: a.slotId,
      available: a.available,
      reason: a.reason,
    })),
  };
});

/**
 * Student's available standard times for requesting a move of their OWN lesson.
 * The existing booking is excluded from its own conflict checks, unlike a new
 * booking. The request itself does not move the lesson; approval is admin-only.
 * Never accept a client-provided pickup point or exclusion ID without checking
 * the booking owner.
 */
export const getRescheduleAvailableSlots = onCall({ secrets: [mapsKey] }, async (req) => {
  const uid = requireAuth(req);
  const bookingId = str(req.data, 'bookingId', 128);
  const date = dateKey(req.data, 'date');
  const bookingSnap = await db.collection('bookings').doc(bookingId).get();
  if (!bookingSnap.exists || bookingSnap.get('studentId') !== uid) {
    throw appError('not-found', 'booking_not_found', 'Booking not found.');
  }
  if (bookingSnap.get('status') !== 'confirmed') {
    throw appError('failed-precondition', 'not_confirmed', 'Only confirmed lessons can be changed.');
  }

  const settings = await loadSettings();
  const currentStart = bookingSnap.get('startDateTime') as Timestamp | undefined;
  if (!currentStart || !studentMayRequestChange(currentStart.toDate(), new Date(), settings.studentChangeNoticeHours)) {
    throw appError('failed-precondition', 'too_late_to_change',
      'Changes must normally be requested at least 48 hours before your lesson.');
  }
  const pickup = latLng({
    pickupLatitude: bookingSnap.get('pickupLatitude'),
    pickupLongitude: bookingSnap.get('pickupLongitude'),
  }, 'pickupLatitude', 'pickupLongitude');

  const travel = createTravelService(settings, mapsKey.value(), db);
  const sched = await readSchedule(db, null, date, settings.timezone, bookingId);
  const slots = await computeAvailableSlots({
    settings, now: new Date(), pickup, travel, ...sched,
  }, date);

  // No point requesting to move to the time the lesson already occupies.
  return {
    durationMinutes: STUDENT_LESSON_MINUTES,
    slots: slots.filter((s) => s.start.getTime() !== currentStart.toMillis())
      .map((s) => ({ start: s.start.toISOString(), end: s.end.toISOString() })),
  };
});
