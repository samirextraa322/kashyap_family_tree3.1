/** What an event page and its notices say beyond the stored row: names in both languages and what changed. */
import { SqlQueryExecutor } from './calendar-late-claimer';

export interface BothNames { nameNepali?: string; nameEnglish?: string }

/** Both recorded names, primary first. Callers pass only people whose name this viewer is already shown. */
export async function namesByPerson(db: SqlQueryExecutor, personIds: ReadonlyArray<string>): Promise<Map<string, BothNames>> {
  const found = new Map<string, BothNames>();
  if (!personIds.length) return found;
  const rows = (await db.query(
    bothNamesSql('$1::uuid[]'), [[...new Set(personIds)]])).rows as Array<{ person_id: string; language: string; full_name: string }>;
  return bothNamesOf(rows);
}

export const bothNamesSql = (ids:string) => `SELECT person_id,language,full_name FROM person_names
      WHERE person_id=ANY(${ids}) AND NULLIF(BTRIM(full_name),'') IS NOT NULL
      ORDER BY is_primary DESC,id`;
export function bothNamesOf(rows: ReadonlyArray<{person_id:string;language:string;full_name:string}>):Map<string,BothNames>{
  const found=new Map<string,BothNames>();
  for (const row of rows) {
    const names = found.get(row.person_id) ?? {};
    const key = row.language === 'ne' ? 'nameNepali' : row.language === 'en' ? 'nameEnglish' : null;
    if (key && !names[key]) names[key] = row.full_name.trim();
    found.set(row.person_id, names);
  }
  return found;
}

export interface EventChange { old: string | null; new: string | null }
export interface EventChanges { startsAt?: EventChange; location?: EventChange }

/** Invited-only events: an earlier time or venue was this viewer's to see only if they were invited then. */
const OPEN_SCOPES = ['PUBLIC', 'COMMUNITY', 'BRANCH'];

/**
 * Date, time and venue changes from the revision history, the latest one for each. Only call for a viewer who
 * may see the event now. `onlyVersion` limits it to what that one edit changed.
 */
export async function eventChanges(
  db: SqlQueryExecutor,
  event: { id: string; version: number; host_user_id: string },
  viewerId: string,
  onlyVersion?: number,
): Promise<EventChanges> {
  const rows = (await db.query(
    `SELECT version,snapshot->>'starts_at' AS starts_at,snapshot->>'location' AS location,
        snapshot->>'audience_scope' AS scope,
        COALESCE(snapshot->'invitedUserIds' ? $3::text,FALSE) AS invited
       FROM calendar_event_revisions WHERE event_id=$1 AND version<=$2
         -- An event with several days has no date or place of its own, so nothing "changed" there to tell of.
         AND NOT EXISTS(SELECT 1 FROM calendar_events several WHERE several.id=$1 AND several.has_days) ORDER BY version`,
    [event.id, event.version, viewerId])).rows as Array<{
      version: number; starts_at: string | null; location: string | null; scope: string | null; invited: boolean;
    }>;
  return changesFromRows(rows, event, viewerId, onlyVersion);
}

interface RevisionRow {
  version: number; starts_at: string | null; location: string | null; scope: string | null; invited: boolean;
}
function changesFromRows(
  rows: RevisionRow[], event: {host_user_id: string}, viewerId: string, onlyVersion?: number,
): EventChanges {
  const instant = (value: string | null) => (value ? new Date(value).toISOString() : null);
  const changes: EventChanges = {};
  for (let i = 1; i < rows.length; i++) {
    const before = rows[i - 1];
    const after = rows[i];
    if (onlyVersion !== undefined && after.version !== onlyVersion) continue;
    if (event.host_user_id !== viewerId && !before.invited && !OPEN_SCOPES.includes(before.scope ?? '')) continue;
    const from = instant(before.starts_at), to = instant(after.starts_at);
    if (from !== to) changes.startsAt = { old: from, new: to };
    const oldPlace = before.location?.trim() || null, newPlace = after.location?.trim() || null;
    if (oldPlace !== newPlace) changes.location = { old: oldPlace, new: newPlace };
  }
  return changes;
}

const nepalParts = (iso: string) => {
  const wall = new Date(Date.parse(iso) + (5 * 60 + 45) * 60_000);
  return { year: wall.getUTCFullYear(), month: wall.getUTCMonth(), day: wall.getUTCDate(), hour: wall.getUTCHours(), minute: wall.getUTCMinutes() };
};
const MONTHS_EN = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const MONTHS_NE = ['जनवरी', 'फेब्रुअरी', 'मार्च', 'अप्रिल', 'मे', 'जुन', 'जुलाई', 'अगस्ट', 'सेप्टेम्बर', 'अक्टोबर', 'नोभेम्बर', 'डिसेम्बर'];
const devanagari = (value: string) => value.replace(/\d/g, (d) => '०१२३४५६७८९'[Number(d)]);

function clock(iso: string, nepali: boolean): string {
  const { hour, minute } = nepalParts(iso);
  const time = `${hour % 12 || 12}:${String(minute).padStart(2, '0')}`;
  if (!nepali) return `${time} ${hour < 12 ? 'AM' : 'PM'}`;
  const part = hour < 4 ? 'राति' : hour < 12 ? 'बिहान' : hour < 16 ? 'दिउँसो' : hour < 20 ? 'साँझ' : 'राति';
  return `${part} ${devanagari(time)}`;
}

function date(iso: string, nepali: boolean): string {
  const { year, month, day } = nepalParts(iso);
  return nepali ? devanagari(`${day} ${MONTHS_NE[month]} ${year}`) : `${day} ${MONTHS_EN[month]} ${year}`;
}

/** "Time: 10:00 AM is now 10:00 PM", one part for each thing that changed. Null when none of them did. */
export function changeSentences(changes: EventChanges): { ne: string; en: string } | null {
  const ne: string[] = [], en: string[] = [];
  const add = (labelNe: string, labelEn: string, from: [string, string], to: [string, string]) => {
    ne.push(`${labelNe}: पहिले ${from[0]}, अब ${to[0]}`);
    en.push(`${labelEn}: ${from[1]} is now ${to[1]}`);
  };
  const { startsAt, location } = changes;
  if (startsAt?.old && startsAt.new) {
    const both = (format: typeof clock, iso: string): [string, string] => [format(iso, true), format(iso, false)];
    if (date(startsAt.old, false) !== date(startsAt.new, false)) add('मिति', 'Date', both(date, startsAt.old), both(date, startsAt.new));
    if (clock(startsAt.old, false) !== clock(startsAt.new, false)) add('समय', 'Time', both(clock, startsAt.old), both(clock, startsAt.new));
  }
  if (location) {
    add('स्थान', 'Place', [location.old ?? 'नलेखिएको', location.old ?? 'not given'], [location.new ?? 'नलेखिएको', location.new ?? 'not given']);
  }
  return en.length ? { ne: ne.join('। '), en: en.join('. ') } : null;
}

/** The words for an "event changed" or "event cancelled" notice, or null to keep the general line. */
export async function eventNoticeDetail(
  db: SqlQueryExecutor,
  eventId: string,
  viewerId: string,
  action: string,
): Promise<{ ne: string; en: string } | null> {
  const event = (await db.query(
    `SELECT id,version,host_user_id,provenance->>'cancellationReason' AS reason FROM calendar_events WHERE id=$1`,
    [eventId])).rows[0] as { id: string; version: number; host_user_id: string; reason: string | null } | undefined;
  if (!event) return null;
  if (action === 'CALENDAR_EVENT_CANCELLED') {
    const reason = event.reason?.trim();
    return reason ? { ne: `यो कार्यक्रम रद्द भयो। कारण: ${reason}`, en: `This event was cancelled. Reason: ${reason}` } : null;
  }
  return changeSentences(await eventChanges(db, event, viewerId, event.version));
}

/** The inbox already checked access. Batch its bounded page, preserving the
 * revision-history rule used by eventNoticeDetail (including earlier invitations).
 * This is request-local work, never a retained event or authority snapshot. */
export async function eventNoticeDetails(
  db: SqlQueryExecutor, notices: ReadonlyArray<{id:string;eventId:string;action:string}>, viewerId:string,
): Promise<Map<string, {ne:string;en:string}>> {
  const found = new Map<string, {ne:string;en:string}>();
  if (!notices.length) return found;
  const events = (await db.query<EventNoticeRow>(eventNoticeRowsSql(),
    [[...new Set(notices.map(n=>n.eventId))],viewerId,
      [...new Set(notices.filter(n=>n.action==='CALENDAR_EVENT_UPDATED').map(n=>n.eventId))]])).rows;
  return eventNoticeDetailsFromRows(events, notices, viewerId);
}

export interface EventNoticeRow {
  id:string; version:number; host_user_id:string; reason:string|null; revisions:RevisionRow[];
}

/** Audited read projection, also used in the inbox's combined names/revisions trip. */
export function eventNoticeRowsSql(ids = '$1', viewer = '$2', updated = '$3'): string {
  return `SELECT e.id,e.version,e.host_user_id,e.provenance->>'cancellationReason' AS reason,
      COALESCE((SELECT json_agg(revision ORDER BY revision.version) FROM (
        SELECT r.version,r.snapshot->>'starts_at' AS starts_at,r.snapshot->>'location' AS location,
          r.snapshot->>'audience_scope' AS scope,
          COALESCE(r.snapshot->'invitedUserIds' ? ${viewer}::text,FALSE) AS invited
        FROM calendar_event_revisions r WHERE r.event_id=e.id AND r.version<=e.version
          AND e.id=ANY(${updated}::uuid[]) AND NOT e.has_days
      ) revision),'[]'::json) AS revisions
    FROM calendar_events e WHERE e.id=ANY(${ids}::uuid[])`;
}

export function eventNoticeDetailsFromRows(
  events: ReadonlyArray<EventNoticeRow>, notices: ReadonlyArray<{id:string;eventId:string;action:string}>, viewerId:string,
): Map<string, {ne:string;en:string}> {
  const found = new Map<string, {ne:string;en:string}>();
  const byId = new Map(events.map(e=>[e.id,e]));
  for (const notice of notices) {
    const event = byId.get(notice.eventId);
    if (!event) continue;
    const reason = event.reason?.trim();
    const detail = notice.action==='CALENDAR_EVENT_CANCELLED'
      ? reason ? {ne:`यो कार्यक्रम रद्द भयो। कारण: ${reason}`,en:`This event was cancelled. Reason: ${reason}`} : null
      : changeSentences(changesFromRows(event.revisions,event,viewerId,event.version));
    if (detail) found.set(notice.id,detail);
  }
  return found;
}
