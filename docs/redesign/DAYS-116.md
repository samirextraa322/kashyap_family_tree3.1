# DAYS-116: events of several days (server)

Switch: `EVENT_DAYS_ENABLED=true` (default off). Off: the new routes answer 404, and `schedule`, `days` and the
capability are absent or false. `/capabilities` shows `eventDays`. Migration 185. Shapes and error codes:
`packages/contracts/src/event-days.ts`.

## Routes

| Route | Who |
| --- | --- |
| `POST /calendar/events` with `days` | whoever may make the event |
| `GET /calendar/events/:id` (`schedule`, `days`) | anybody who sees the event |
| `GET /calendar/events/:id/days` | same; organizers also get `scheduleVersion`, `guestPersonIds` |
| `PUT /calendar/events/:id/days` | organizer; whole list, at least one day |
| `POST /calendar/events/:id/days/rsvp`, `.../days/:dayId/rsvp` | guest, or for a relative |
| `GET /calendar/events/:id/days/roster` | organizer |
| `GET`, `POST /calendar/event-templates`, `DELETE .../:templateId` | list/save: may make family events; delete: saver or family admin |

## Rules

- A day is seen by its guests and the organizers. Everybody else is told nothing of it, including that it exists.
  The one place this is decided is `calendar-eligibility.ts`.
- Somebody invited to none of the days does not see the event.
- The event row keeps no date or place of its own.
- `schedule`: `dayCount`, `first`, `last`, `next` (null when all are past), `dates` (the reader's own dates only).
  It is on the event page, lists, period, `/me/events`, Home and the chat event card.
- `/calendar/period` lists the event when any of the reader's days is in the window.
- Reminder: from 08:00 Nepal time, one for each person and date, to those coming or not yet answered.
- A save tells only the guests of the days that changed, at most once. The event `version` does not move.
- A day left out of a save is cancelled; its guests keep the page (with no days) so the notice opens.

## What apps that know one date see and do

- Date, time and place: the reader's first day. Without a time it is an all-day item.
- `POST /calendar/events/:id/rsvp` answers every day of theirs that is not past; the reply has today's shape.
- Guests route: as today. A guest added gets the days that are for everybody; one removed loses all.
- `POST .../remind`: only people with a day still to come that they have not answered; once a day as today.
- `GET .../roster`: as today; `response` is the sum over their days (coming to any, else maybe, else
  unanswered while any is open, else not coming).
- `PATCH`: title, description and the like work. A different date or place is refused (`EVENT_HAS_DAYS`);
  the first day sent back unchanged is accepted.

## Not done, or limits

- `manner` is stored; `QUIET` is refused.
- A lunar day (tithi) cannot be a program date. A BS date that is not approved for conversion is shown but never
  reminded.
- Search does not match program names. The "how it is going" analytics leaves these events out.
- `seenVersion` from an old app is the event's version, so it does not notice a changed day.
- A publication held by quiet hours and a program reminder are not merged into one push.
- Change history (`changes`) is not shown for these events.
- Notices use the existing neutral sentences; no new push text.
