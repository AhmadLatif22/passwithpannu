
import { setGlobalOptions } from 'firebase-functions/v2';
import { REGION } from './config';
export { requestAccountDeletion } from './handlers/account_deletion';

setGlobalOptions({
  region: REGION,
  maxInstances: 10,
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

// Student email invitations
export { inviteStudent } from './handlers/invitations';

export { acceptStudentTerms } from './handlers/terms';

export { reverseGeocodePickup } from './handlers/reverse_geocode';
