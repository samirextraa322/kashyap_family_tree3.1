/**
 * DAYS-116: events of several days. The lists, guests and answers, as plain functions over the caller's
 * transaction. Who may see a day is decided only in calendar-eligibility.ts.
 * The number of statements never depends on how many days or guests there are.
 */
import { randomUUID } from 'crypto';
import { BadRequestException, ConflictException, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { bsToAd, isValidBsDate } from '@kashyap/localization';
import {
  CalendarEventDetailDto, EVENT_DAYS_ERROR_CODES as CODES, EventDayDto, EventDayProxyDto, EventDayResponse, MAX_EVENT_DAYS,
} from '@kashyap/contracts';
import { accountPersonSql } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { dayGuestSql, dayOrganizerSql, dayVisibleSql } from './calendar-eligibility';
import type { SqlQueryExecutor } from './calendar-late-claimer';

const NPT_MS = (5 * 60 + 45) * 60_000;
export const nepalDayOf = (instant: Date) => new Date(instant.getTime() + NPT_MS).toISOString().slice(0, 10);

const bad = (message: string, errorCode: string = CODES.INVALID) => new BadRequestException({ errorCode, message });
export const dayNotFound = () => new NotFoundException({ errorCode: CODES.DAY_NOT_FOUND, message: 'Day not found' });

export interface ParsedDay {
  id: string | null;
  nameNepali: string | null;
  nameEnglish: string | null;
  day: string;
  dateAd: string | null;
  dateBs: string | null;
  time: string | null;
  place: string | null;
  note: string | null;
  guestPersonIds: string[] | null;
}

const optional = (value: unknown, name: string, max: number): string | null => {
  if (value === undefined || value === null || value === '') return null;
  return textField(value, name, max, 0).trim() || null;
};

const realAdDay = (value: string) => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const [y, m, d] = value.split('-').map(Number);
  const check = new Date(Date.UTC(y, m - 1, d));
  return y >= 1900 && y <= 2100 && check.getUTCFullYear() === y && check.getUTCMonth() === m - 1 && check.getUTCDate() === d;
};

/** The list as sent. `approvedBs` converts a BS day only where the same event date would be converted. */
export function parseDays(value: unknown, approvedBs: ((y: number, m: number, d: number) => Date | null) | null): ParsedDay[] {
  if (!Array.isArray(value) || value.length < 1 || value.length > MAX_EVENT_DAYS) throw bad(`Give 1 to ${MAX_EVENT_DAYS} days`);
  const seen = new Set<string>();
  return value.map((item: unknown): ParsedDay => {
    const raw = item as Record<'id' | 'nameNepali' | 'nameEnglish' | 'date' | 'solarDate' | 'time' | 'place' | 'note' | 'guestPersonIds', unknown>;
    allowedFields(raw, ['id', 'nameNepali', 'nameEnglish', 'date', 'solarDate', 'time', 'place', 'note', 'guestPersonIds']);
    const id = raw.id === undefined || raw.id === null ? null : uuid(raw.id, 'day').toLowerCase();
    if (id) { if (seen.has(id)) throw bad('A day is listed twice'); seen.add(id); }
    const nameNepali = optional(raw.nameNepali, 'Name', 100), nameEnglish = optional(raw.nameEnglish, 'Name', 100);
    if (!nameNepali && !nameEnglish) throw bad('Each day needs a name');
    const ad = raw.date || null, bs = raw.solarDate || null;
    if (Boolean(ad) === Boolean(bs)) throw bad('Each day needs one date: date or solarDate');
    let day: string, dateAd: string | null = null;
    if (ad) {
      if (typeof ad !== 'string' || !realAdDay(ad)) throw bad('Invalid date');
      day = dateAd = ad;
    } else {
      if (typeof bs !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(bs)) throw bad('Invalid solarDate format. Expected YYYY-MM-DD');
      const [y, m, d] = bs.split('-').map(Number);
      const real = isValidBsDate(y, m, d) ? bsToAd(y, m, d) : null;
      if (!real) throw bad(`Invalid Bikram Sambat date: ${bs}`);
      day = nepalDayOf(real);
      const converted = approvedBs?.(y, m, d);
      if (converted) dateAd = nepalDayOf(converted);
    }
    const time = raw.time || null;
    if (time !== null && (typeof time !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(time))) throw bad('Time is HH:MM');
    let guestPersonIds: string[] | null = null;
    if (raw.guestPersonIds !== undefined && raw.guestPersonIds !== null) {
      if (!Array.isArray(raw.guestPersonIds) || raw.guestPersonIds.length > 500) throw bad('Choose guests from the guest list');
      guestPersonIds = [...new Set<string>(raw.guestPersonIds.map((g: unknown) => uuid(g, 'person').toLowerCase()))];
    }
    return { id, nameNepali, nameEnglish, day, dateAd, dateBs: bs as string | null, time: time as string | null, place: optional(raw.place, 'Venue', 255),
      note: optional(raw.note, 'Note', 1000), guestPersonIds };
  });
}

/** Everybody a day of `dayIds` is for, cancelled ones included. The notice rules then decide who may be told. */
async function guestsOfDays(client: SqlQueryExecutor, eventId: string, dayIds: string[]): Promise<string[]> {
  if (!dayIds.length) return [];
  return (await client.query<{ id: string }>(
    `SELECT u.id FROM calendar_events e JOIN user_accounts u ON (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i
        WHERE i.event_id=e.id AND i.revoked_at IS NULL AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
      WHERE e.id=$1 AND EXISTS(SELECT 1 FROM event_days d WHERE d.event_id=e.id AND d.id=ANY($2::uuid[]) AND ${dayGuestSql('d', 'u')})`,
    [eventId, dayIds])).rows.map((r) => r.id);
}

export interface StoredEvent {
  id: string; has_days: boolean; starts_at: Date | string | null; date_bs: string | null; days_version: number;
}
export interface SavedDays {
  /** Nothing a guest can see was touched. */
  unchanged: boolean;
  /** Who a change is for; empty when `unchanged`. */
  told: string[];
}

interface StoredDay {
  id: string; position: number; name_nepali: string | null; name_english: string | null; day: string; date_ad: string | null;
  date_bs: string | null; time: string | null; place: string | null; note: string | null; everybody: boolean; guests: string[];
}

/** The whole list, replacing the one before. The caller holds the event row lock. */
export async function writeDays(client: PoolClient, event: StoredEvent, days: ParsedDay[], organizerId: string): Promise<SavedDays> {
  const stored = (await client.query<StoredDay>(
    `SELECT d.id,d.position,d.name_nepali,d.name_english,d.day::text,d.date_ad::text,d.date_bs,to_char(d.start_time,'HH24:MI') AS time,
        d.place,d.note,d.everybody,ARRAY(SELECT g.invitation_id FROM event_day_guests g WHERE g.day_id=d.id) AS guests
      FROM event_days d WHERE d.event_id=$1 AND d.cancelled_at IS NULL ORDER BY d.position`, [event.id])).rows;
  const byId = new Map(stored.map((d) => [d.id, d]));
  if (days.some((d) => d.id && !byId.has(d.id))) throw bad('A day in this list is not part of the event');

  const invitations = (await client.query<{ id: string; person: string | null }>(
    `SELECT i.id,COALESCE(i.invited_person_id,${accountPersonSql('u')}) AS person
      FROM event_invitations i LEFT JOIN user_accounts u ON u.id=i.invited_user_id
      WHERE i.event_id=$1 AND i.revoked_at IS NULL`, [event.id])).rows;
  // A guest the organizer is not shown (a private branch) can neither be named here nor silently dropped.
  const hidden = await branchHidden(client, organizerId);
  const hiddenPeople = new Set(hidden.persons);
  const byPerson = new Map<string, string[]>();
  const hiddenInvitations = new Set<string>();
  const active = new Set(invitations.map((i) => i.id));
  for (const i of invitations) {
    if (!i.person) continue;
    if (hiddenPeople.has(i.person)) hiddenInvitations.add(i.id);
    else byPerson.set(i.person, [...(byPerson.get(i.person) ?? []), i.id]);
  }

  const next = days.map((d, index) => {
    const before = d.id ? byId.get(d.id)! : undefined;
    let guests: string[] = [];
    if (d.guestPersonIds) {
      if (d.guestPersonIds.some((p) => !byPerson.has(p)))
        throw bad('A chosen guest is not on the guest list of this event', CODES.GUEST_NOT_INVITED);
      guests = [...d.guestPersonIds.flatMap((p) => byPerson.get(p)!),
        ...(before?.guests ?? []).filter((g) => hiddenInvitations.has(g))];
    }
    const everybody = d.guestPersonIds === null;
    const moved = Boolean(before) && (before!.day !== d.day || before!.time !== d.time);
    const shown = before?.guests.filter((g) => active.has(g)).sort().join() ?? '';
    const changed = !before || moved || before.name_nepali !== d.nameNepali || before.name_english !== d.nameEnglish
      || before.date_bs !== d.dateBs || before.place !== d.place || before.note !== d.note || before.everybody !== everybody
      || shown !== [...new Set(guests)].sort().join();
    return { ...d, id: d.id ?? randomUUID(), fresh: !before, changed, moved, everybody, guests, position: index + 1 };
  });
  const kept = new Set(next.map((d) => d.id));
  const removed = stored.filter((d) => !kept.has(d.id)).map((d) => d.id);
  const touched = next.filter((d) => d.changed).map((d) => d.id);
  const reordered = next.some((d) => !d.fresh && byId.get(d.id)!.position !== d.position);
  const converting = !event.has_days;
  if (!removed.length && !touched.length && !reordered && !converting) return { unchanged: true, told: [] };

  const toldBefore = await guestsOfDays(client, event.id, [...removed, ...touched.filter((id) => byId.has(id))]);
  if (removed.length) await client.query('UPDATE event_days SET cancelled_at=NOW() WHERE id=ANY($1::uuid[])', [removed]);
  const rows = JSON.stringify(next.map((d) => ({
    id: d.id, position: d.position, name_nepali: d.nameNepali, name_english: d.nameEnglish, day: d.day, date_ad: d.dateAd,
    date_bs: d.dateBs, start_time: d.time, place: d.place, note: d.note, everybody: d.everybody, changed: d.changed, moved: d.moved,
  })));
  const shape = `jsonb_to_recordset($2::jsonb) AS x(id uuid,position smallint,name_nepali text,name_english text,day date,date_ad date,
    date_bs text,start_time time,place text,note text,everybody boolean,changed boolean,moved boolean)`;
  await client.query(`UPDATE event_days d SET position=x.position,name_nepali=x.name_nepali,name_english=x.name_english,day=x.day,
      date_ad=x.date_ad,date_bs=x.date_bs,start_time=x.start_time,place=x.place,note=x.note,everybody=x.everybody,
      version=d.version+CASE WHEN x.changed THEN 1 ELSE 0 END,moved_at=CASE WHEN x.moved THEN NOW() ELSE d.moved_at END
    FROM ${shape} WHERE d.id=x.id AND d.event_id=$1`, [event.id, rows]);
  await client.query(`INSERT INTO event_days(id,event_id,position,name_nepali,name_english,day,date_ad,date_bs,start_time,place,note,everybody)
    SELECT x.id,$1,x.position,x.name_nepali,x.name_english,x.day,x.date_ad,x.date_bs,x.start_time,x.place,x.note,x.everybody
    FROM ${shape} ON CONFLICT(id) DO NOTHING`, [event.id, rows]);
  await client.query('DELETE FROM event_day_guests WHERE day_id=ANY($1::uuid[])', [next.map((d) => d.id)]);
  const pairs = next.flatMap((d) => [...new Set(d.guests)].map((g) => [d.id, g]));
  await client.query('INSERT INTO event_day_guests(day_id,invitation_id) SELECT * FROM unnest($1::uuid[],$2::uuid[])',
    [pairs.map((p) => p[0]), pairs.map((p) => p[1])]);

  if (converting) {
    // An answer given to the one date stays with the days on that same date; no other day is answered for anybody.
    const old = event.starts_at ? nepalDayOf(new Date(event.starts_at)) : event.date_bs ? bsDay(event.date_bs) : null;
    if (old) {
      await client.query(`INSERT INTO event_day_answers(day_id,invitation_id,response,party_size,proxy_by,responded_at)
        SELECT d.id,i.id,i.rsvp_status,i.party_size,i.proxy_by,COALESCE(i.responded_at,NOW()) FROM event_days d
        JOIN event_invitations i ON i.event_id=d.event_id AND i.revoked_at IS NULL AND i.rsvp_status IN ('GOING','MAYBE','DECLINED')
        WHERE d.event_id=$1 AND d.day=$2::date AND (d.everybody OR EXISTS(SELECT 1 FROM event_day_guests g WHERE g.day_id=d.id AND g.invitation_id=i.id))
        ON CONFLICT DO NOTHING`, [event.id, old]);
    }
    await client.query("UPDATE calendar_event_reminders SET status='CANCELLED' WHERE event_id=$1 AND status='PENDING'", [event.id]);
    await client.query("UPDATE calendar_event_day_reminders SET status='CANCELLED' WHERE event_id=$1 AND status='PENDING'", [event.id]);
  }
  // The event row keeps no date or place of its own: nothing that reads it alone can tell of a day.
  await client.query(`UPDATE calendar_events SET has_days=TRUE,days_version=days_version+1,starts_at=NULL,date_bs=NULL,
    tithi_year_bs=NULL,tithi_month_bs=NULL,tithi_paksha=NULL,tithi_number=NULL,location=NULL,reminder_offsets='{}'${
      converting ? ",provenance='{}'::jsonb,updated_at=NOW()" : ''} WHERE id=$1`, [event.id]);
  await syncEventAnswers(client, event.id);
  if (!removed.length && !touched.length && !converting) return { unchanged: true, told: [] };
  const toldAfter = await guestsOfDays(client, event.id, converting ? next.map((d) => d.id) : touched);
  return { unchanged: false, told: [...new Set([...toldBefore, ...toldAfter])] };
}

function bsDay(value: string): string | null {
  const [y, m, d] = value.split('-').map(Number);
  const real = bsToAd(y, m, d);
  return real ? nepalDayOf(real) : null;
}

/**
 * The invitation's own answer, which the chat, the organizer's notices and apps that know one date read:
 * coming to any day, else maybe, else not yet answered while any day is open, else not coming.
 */
export async function syncEventAnswers(client: SqlQueryExecutor, eventId: string, invitationId: string | null = null): Promise<void> {
  await client.query(`UPDATE event_invitations i SET rsvp_status=agg.status,party_size=agg.party,updated_at=NOW() FROM (
      SELECT x.id,CASE WHEN bool_or(a.response='GOING') THEN 'GOING' WHEN bool_or(a.response='MAYBE') THEN 'MAYBE'
          WHEN bool_or(a.response IS NULL) THEN 'INVITED' ELSE 'DECLINED' END AS status,
        max(a.party_size) FILTER (WHERE a.response='GOING') AS party
      FROM event_invitations x
      JOIN event_days d ON d.event_id=x.event_id AND d.cancelled_at IS NULL
        AND (d.everybody OR EXISTS(SELECT 1 FROM event_day_guests g WHERE g.day_id=d.id AND g.invitation_id=x.id))
      LEFT JOIN event_day_answers a ON a.day_id=d.id AND a.invitation_id=x.id
      WHERE x.event_id=$1 AND x.revoked_at IS NULL AND ($2::uuid IS NULL OR x.id=$2)
      GROUP BY x.id) agg
    WHERE i.id=agg.id AND (i.rsvp_status IS DISTINCT FROM agg.status OR i.party_size IS DISTINCT FROM agg.party)`,
  [eventId, invitationId]);
}

/** A guest taken off the event is taken off its days too, so that adding them again starts afresh. */
export async function forgetRemovedGuests(client: SqlQueryExecutor, eventId: string): Promise<void> {
  await client.query(`DELETE FROM event_day_guests g USING event_invitations i
    WHERE i.id=g.invitation_id AND i.event_id=$1 AND i.revoked_at IS NOT NULL`, [eventId]);
}

/**
 * From 08:00 on the day itself, what was just published or answered stands for the morning reminder: these
 * people are not reminded again today.
 */
export async function markRemindedToday(client: SqlQueryExecutor, eventId: string, now: Date, onlyUserIds: string[] | null = null): Promise<void> {
  if (new Date(now.getTime() + NPT_MS).getUTCHours() < 8) return;
  await client.query(`INSERT INTO event_day_program_reminders(event_id,recipient_user_id,local_date)
    SELECT e.id,u.id,$2::date FROM calendar_events e JOIN user_accounts u ON (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i
        WHERE i.event_id=e.id AND i.revoked_at IS NULL AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
    WHERE e.id=$1 AND ($3::uuid[] IS NULL OR u.id=ANY($3::uuid[]))
      AND EXISTS(SELECT 1 FROM event_days d WHERE d.event_id=e.id AND d.date_ad=$2::date AND d.cancelled_at IS NULL AND ${dayGuestSql('d', 'u')})
    ON CONFLICT DO NOTHING`, [eventId, nepalDayOf(now), onlyUserIds]);
}

interface ReaderRow {
  event_id: string; id: string | null; name_nepali: string | null; name_english: string | null; date_ad: string | null;
  date_bs: string | null; time: string | null; place: string | null; note: string | null; version: number; day: string;
  cancelled: boolean; organizer: boolean; days_version: number; is_guest: boolean; response: EventDayResponse | null;
  party_size: number | null; old_time: boolean | null; guests: string[] | null; relatives: EventDayProxyDto[] | null;
}

export interface ReaderEventDays {
  organizer: boolean;
  scheduleVersion: number;
  /** The reader's days in the family's order, none of them cancelled. */
  days: EventDayDto[];
  /** The real day of each, in the same order, for "next" and "past". */
  realDays: string[];
}

const startsAt = (date: string | null, time: string | null) =>
  date ? new Date(Date.parse(`${date}T${time ?? '00:00'}:00Z`) - NPT_MS).toISOString() : null;

/** One statement for any number of events: what this reader is told of their days. */
export async function loadReaderDays(
  db: SqlQueryExecutor, eventIds: string[], userId: string, relativeIds: string[] = [], now = new Date(),
): Promise<Map<string, ReaderEventDays>> {
  const rows = (await db.query<ReaderRow>(
    `SELECT e.id AS event_id,e.days_version,org.yes AS organizer,d.id,d.name_nepali,d.name_english,d.date_ad::text,d.date_bs,
        to_char(d.start_time,'HH24:MI') AS time,d.place,d.note,d.version,d.day::text,d.cancelled_at IS NOT NULL AS cancelled,
        ${dayGuestSql('d', 'u')} AS is_guest,a.response,a.party_size,a.responded_at<d.moved_at AS old_time,
        CASE WHEN org.yes AND NOT d.everybody THEN ARRAY(SELECT DISTINCT COALESCE(gi.invited_person_id,${accountPersonSql('gu')})
          FROM event_day_guests g JOIN event_invitations gi ON gi.id=g.invitation_id AND gi.revoked_at IS NULL
          LEFT JOIN user_accounts gu ON gu.id=gi.invited_user_id WHERE g.day_id=d.id) END AS guests,
        CASE WHEN cardinality($3::uuid[])>0 THEN (SELECT jsonb_agg(jsonb_build_object('personId',r.person,'response',COALESCE(ra.response,'INVITED'),'partySize',ra.party_size))
          FROM (SELECT DISTINCT ON (person) ri.id,COALESCE(ri.invited_person_id,${accountPersonSql('ru')}) AS person
              FROM event_invitations ri LEFT JOIN user_accounts ru ON ru.id=ri.invited_user_id
              WHERE ri.event_id=e.id AND ri.revoked_at IS NULL AND COALESCE(ri.invited_person_id,${accountPersonSql('ru')})=ANY($3::uuid[])
                AND (d.everybody OR EXISTS(SELECT 1 FROM event_day_guests rg WHERE rg.day_id=d.id AND rg.invitation_id=ri.id))
              ORDER BY person,ri.updated_at DESC) r
          LEFT JOIN event_day_answers ra ON ra.day_id=d.id AND ra.invitation_id=r.id) END AS relatives
      FROM calendar_events e JOIN user_accounts u ON u.id=$2
      CROSS JOIN LATERAL (SELECT ${dayOrganizerSql('e', 'u')} AS yes) org
      LEFT JOIN event_days d ON d.event_id=e.id AND (org.yes OR ${dayGuestSql('d', 'u')})
      LEFT JOIN LATERAL (SELECT i.id FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
        AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})
        ORDER BY (i.invited_user_id=u.id) DESC,i.updated_at DESC LIMIT 1) mine ON TRUE
      LEFT JOIN event_day_answers a ON a.day_id=d.id AND a.invitation_id=mine.id
      WHERE e.id=ANY($1::uuid[]) AND e.has_days
      ORDER BY e.id,d.position,d.id`, [eventIds, userId, relativeIds])).rows;
  const today = nepalDayOf(now);
  const hidden = rows.some((r) => r.guests?.length) ? new Set((await branchHidden(db as PoolClient, userId)).persons) : new Set<string>();
  const found = new Map<string, ReaderEventDays>();
  for (const r of rows) {
    const entry = found.get(r.event_id) ?? { organizer: r.organizer, scheduleVersion: r.days_version, days: [], realDays: [] };
    found.set(r.event_id, entry);
    if (!r.id || r.cancelled) continue;
    entry.realDays.push(r.day);
    entry.days.push({
      id: r.id, position: entry.days.length + 1, nameNepali: r.name_nepali, nameEnglish: r.name_english,
      date: r.date_ad, solarDate: r.date_bs, time: r.time, startsAt: startsAt(r.date_ad, r.time), place: r.place, note: r.note,
      isPast: r.day < today, version: r.version,
      myResponse: r.is_guest ? r.response ?? 'INVITED' : null, myPartySize: r.is_guest && r.response === 'GOING' ? r.party_size : null,
      ...(r.is_guest && r.response && r.old_time ? { answeredForOldTime: true } : {}),
      ...(relativeIds.length ? { answerFor: r.relatives ?? [] } : {}),
      ...(r.organizer ? { guestPersonIds: r.guests ? r.guests.filter((g) => g && !hidden.has(g)) : null } : {}),
    });
  }
  return found;
}

const strongest = (responses: EventDayResponse[]): EventDayResponse =>
  responses.includes('GOING') ? 'GOING' : responses.includes('MAYBE') ? 'MAYBE' : responses.includes('INVITED') ? 'INVITED' : 'DECLINED';

/** The event as this reader sees it: the first of their days stands where an event has its one date. */
export function withDays(dto: CalendarEventDetailDto, found: ReaderEventDays | undefined, full: boolean): CalendarEventDetailDto {
  const days = found?.days ?? [];
  const realDays = found?.realDays ?? [];
  const order = days.map((_, i) => i).sort((a, b) =>
    realDays[a].localeCompare(realDays[b]) || (days[a].time ?? '').localeCompare(days[b].time ?? '') || a - b);
  const first = order.length ? days[order[0]] : undefined;
  const last = order.length ? days[order[order.length - 1]] : undefined;
  const nextIndex = order.find((i) => !days[i].isPast);
  const date = (d?: EventDayDto) => ({ date: d?.date ?? null, solarDate: d?.solarDate ?? null });
  // A relative is listed, and summed up, only over days both of them see.
  const relatives = (dto.answerFor ?? []).flatMap((target) => {
    const theirs = days.flatMap((d) => d.answerFor?.filter((a) => a.personId === target.personId) ?? []);
    return theirs.length ? [{ ...target, response: strongest(theirs.map((a) => a.response)) }] : [];
  });
  const dropped = (dto.answerFor?.length ?? 0) - relatives.length;
  return {
    ...dto,
    startsAt: first?.startsAt ?? null,
    solarDate: first?.solarDate ?? null,
    location: first?.place ?? null,
    isAllDay: !first?.startsAt || !first.time,
    reminderOffsets: [],
    ...(dto.answerFor ? { answerFor: relatives, answerForTotal: Math.max(0, (dto.answerForTotal ?? 0) - dropped) } : {}),
    schedule: {
      dayCount: days.length, first: date(first), last: date(last), next: nextIndex === undefined ? null : days[nextIndex],
      dates: order.filter((i, n) => n === 0 || realDays[i] !== realDays[order[n - 1]]).map((i) => date(days[i])),
    },
    ...(full ? { days } : {}),
  };
}

export interface DayAnswer {
  response: 'GOING' | 'MAYBE' | 'DECLINED';
  dayId: string | null;
  seenVersion?: number;
  partySize?: number | null;
  /** The invitation being answered, and whom the answer is for when it is not the caller. */
  invitationId: string;
  forPersonId: string | null;
}

/** Writes one answer to one day, or to every day of theirs that is not past. The caller holds the event row lock. */
export async function answerDays(
  client: PoolClient, eventId: string, actorId: string, answer: DayAnswer, now = new Date(),
): Promise<{ dayIds: string[]; changed: boolean; total: EventDayResponse }> {
  // The caller's own days; for a relative, only days of theirs that the caller sees too.
  const mine = answer.forPersonId ? dayVisibleSql('d', 'e', 'u') : dayGuestSql('d', 'u');
  const found = (await client.query<{ id: string; day: string; version: number; response: string | null; party_size: number | null; proxy_by: string | null }>(
    `SELECT d.id,d.day::text,d.version,a.response,a.party_size,a.proxy_by FROM calendar_events e JOIN user_accounts u ON u.id=$2
      JOIN event_days d ON d.event_id=e.id AND d.cancelled_at IS NULL AND ${mine}
        AND (d.everybody OR EXISTS(SELECT 1 FROM event_day_guests g WHERE g.day_id=d.id AND g.invitation_id=$3))
      LEFT JOIN event_day_answers a ON a.day_id=d.id AND a.invitation_id=$3
      WHERE e.id=$1 AND ($4::uuid IS NULL OR d.id=$4)`, [eventId, actorId, answer.invitationId, answer.dayId])).rows;
  if (!found.length) throw dayNotFound();
  const today = nepalDayOf(now);
  const open = found.filter((d) => d.day >= today);
  if (!open.length) throw new ConflictException({ errorCode: 'EVENT_OVER', message: 'Event is over' });
  if (answer.dayId && answer.seenVersion !== undefined && answer.seenVersion !== open[0].version)
    throw new ConflictException({ errorCode: 'EVENT_CHANGED', message: 'Event changed; look again before replying' });
  const keep = answer.response === 'GOING' && answer.partySize === undefined;
  const party = answer.response === 'GOING' ? answer.partySize ?? null : null;
  const proxyBy = answer.forPersonId ? actorId : null;
  const changed = open.some((d) => d.response !== answer.response || (!keep && d.party_size !== party) || d.proxy_by !== proxyBy);
  const dayIds = open.map((d) => d.id);
  await client.query(`INSERT INTO event_day_answers(day_id,invitation_id,response,party_size,proxy_by)
    SELECT x,$2,$3,$4::smallint,$5::uuid FROM unnest($1::uuid[]) x
    ON CONFLICT(day_id,invitation_id) DO UPDATE SET response=$3,proxy_by=$5::uuid,responded_at=NOW(),
      party_size=CASE WHEN $6 THEN event_day_answers.party_size ELSE $4::smallint END`,
  [dayIds, answer.invitationId, answer.response, party, proxyBy, keep]);
  await syncEventAnswers(client, eventId, answer.invitationId);
  const total = (await client.query<{ rsvp_status: EventDayResponse }>(
    'UPDATE event_invitations SET responded_at=NOW(),proxy_by=$2,updated_at=NOW() WHERE id=$1 RETURNING rsvp_status',
    [answer.invitationId, proxyBy])).rows[0].rsvp_status;
  return { dayIds, changed, total };
}

/** Whether every day of the event is past: then nobody is asked to answer any more. */
export async function daysOver(client: SqlQueryExecutor, eventId: string, now = new Date()): Promise<boolean> {
  return (await client.query('SELECT 1 FROM event_days WHERE event_id=$1 AND cancelled_at IS NULL AND day>=$2::date LIMIT 1',
    [eventId, nepalDayOf(now)])).rows.length === 0;
}
