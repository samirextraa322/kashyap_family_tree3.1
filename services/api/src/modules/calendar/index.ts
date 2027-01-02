/** Public surface of the calendar module. */
export { eventManageability, eventViewableOrSuperAdmin, eventVisibility } from './calendar-eligibility';
export { eventNoticeDetail, eventNoticeDetails } from './calendar-event-view';
export { eventNoticeRowsSql, eventNoticeDetailsFromRows } from './calendar-event-view';
export type { EventNoticeRow } from './calendar-event-view';
export { validateViewerTimeZone } from './calendar-local-time';
export { CALENDAR_CLOCK, calendarPushResumeAt, nptDateString } from './calendar-notification-time';
export { birthdayNoticePersonId, birthdayNoticeStillValid } from './birthday-eligibility';
export { BIRTHDAY_ACTION, BIRTHDAY_MESSAGE, birthdaySendWindow } from './birthday-policy';
export { REMEMBRANCE_MESSAGE, isRemembranceAction, remembranceNoticeStillValid, shraddhaRemindersEnabled } from './shraddha-eligibility';

export { eventListVisibility, calendarNoticeEligibility, verifiedCalendarIdentity } from './calendar-eligibility';
export { adBirthdayCelebrationDate, birthMonthDaysCelebratedOn, recipientMaySeeBirthday } from './birthday-policy';
export { shiftCalendarDate } from './calendar-notification-time';
export { remembrancePerson } from './shraddha-eligibility';
export { withinAudience } from './shraddha-policy';
export { ELIGIBLE_PERSON_SQL as birthdayEligiblePersonSql, PERSON_COLUMNS as birthdayPersonColumnsSql } from './birthday.service';
export type { PersonRow as BirthdayPersonRow } from './birthday.service';
export { loadReaderDays, withDays } from './event-days';
export type { ReaderEventDays } from './event-days';
export { dayGuestSql, dayOrganizerSql, dayVisibleSql, eventHasDayForSql } from './calendar-eligibility';
export { heldForReader, heldNotices, isPersonNotice, personInFamiliesSql, personNoticeFactsSql, personNoticeReaders } from './person-notices';
export type { PersonNoticeFact } from './person-notices';
