import { accountPersonSql } from './request-place';

/*
 * DAYS-116: WHO IS A GUEST OF A DAY OF AN EVENT. This is the one place; whatever later lets another family be invited
 * to an event extends it here. The rest of who-may-see is in modules/calendar/calendar-eligibility.ts, which uses it.
 * It lives here so that the copy of a member's information can use it without importing the calendar module.
 * Arguments are SQL written in this code, never request values.
 */
/** Account `u` is a guest of day `d`: the day is for everybody invited, or this person was chosen for it. */
export function dayGuestSql(d = 'd', u = 'u'): string {
  return `(${d}.everybody OR EXISTS(SELECT 1 FROM event_day_guests dg JOIN event_invitations dgi ON dgi.id=dg.invitation_id AND dgi.revoked_at IS NULL
    WHERE dg.day_id=${d}.id AND (dgi.invited_user_id=${u}.id OR dgi.invited_person_id=${accountPersonSql(u)})))`;
}
