import { setGlobalOptions } from 'firebase-functions/v2';
import { REGION } from './config';
export { requestAccountDeletion } from './handlers/account_deletion';
export { processAccountDeletion, expireRetainedBusinessRecords } from './handlers/process_account_deletion';
export { listAccountDeletions, inspectAccountDeletion } from './handlers/list_account_deletions';

setGlobalOptions({
  region: REGION,
  maxInstances: 2,
});

export { getAvailableSlots, getAvailableDates, getInstructorAvailableSlots, getRescheduleAvailableSlots } from './handlers/availability';

export {
  createBooking,
  adminCreateBooking,
  adminRescheduleBooking,
  adminCancelBooking,
  adminCompleteBooking,
  adminUpdateBooking,
  adminDecideBooking,
} from './handlers/bookings';

export {
  createBookingRequest,
  resolveBookingRequest,
} from './handlers/requests';

export {
  placesAutocomplete,
  placeDetails,
} from './handlers/places';

export { sendLessonReminders } from './handlers/reminders';
export { notifyDrivingTestSaved } from './handlers/test_notifications';

// Admin: delete a student (opens the existing reviewed deletion flow)
export { adminRequestAccountDeletion, adminCancelAccountDeletion } from './handlers/admin_student_deletion';

// Announcement banner + optional push to all students
export { publishAnnouncement, withdrawAnnouncement } from './handlers/announcements';

// Admin: save / change / remove a student's home address (default pickup)
export { setStudentHomeAddress, updateMyHomeAddress } from './handlers/student_address';

// Student email invitations
export { inviteStudent } from './handlers/invitations';

export { acceptStudentTerms } from './handlers/terms';

export { reverseGeocodePickup } from './handlers/reverse_geocode';