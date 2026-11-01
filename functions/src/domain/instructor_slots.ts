import { DateTime } from 'luxon';
import {
  checkCandidate,
  CheckResult,
  RejectReason,
  ScheduleContext,
  STUDENT_LESSON_MINUTES,
  STUDENT_START_TIMES,
} from './availability';
import { addMinutes } from './time';

export interface InstructorSlotAssessment {
  /** Europe/London local HH:mm standard start, e.g. 09:15. */
  slotId: string;
  start: Date;
  end: Date;
  available: boolean;
  reason: RejectReason | null;
}

/**
 * Evaluate EVERY standard slot separately, so the admin can see why a slot
 * was excluded. Reuses the exact scheduling checks used when saving bookings.
 *
 * An instructor is not subject to the STUDENT's 12-hour booking-notice and
 * 90-day booking horizon. All other checks (past time, saved working hours,
 * pending/confirmed bookings, blocks, travel and buffer) still apply.
 */
export async function assessInstructorStandardSlots(
  ctx: ScheduleContext,
  dateKey: string,
): Promise<InstructorSlotAssessment[]> {
  const day = DateTime.fromISO(dateKey, { zone: ctx.settings.timezone }).startOf('day');
  if (!day.isValid) throw new Error('Invalid business date');

  const adminCtx: ScheduleContext = {
    ...ctx,
    studentStandardSlots: true,
    end: undefined,
    overrides: { skipNotice: true },
  };
  const results: InstructorSlotAssessment[] = [];
  for (const slotId of STUDENT_START_TIMES) {
    const [hour, minute] = slotId.split(':').map(Number);
    const start = day.set({ hour, minute, second: 0, millisecond: 0 }).toJSDate();
    const end = addMinutes(start, STUDENT_LESSON_MINUTES);
    const verdict: CheckResult = await checkCandidate(adminCtx, start);
    results.push({
      slotId,
      start,
      end,
      available: verdict.ok,
      reason: verdict.ok ? null : verdict.reason,
    });
  }
  return results;
}
