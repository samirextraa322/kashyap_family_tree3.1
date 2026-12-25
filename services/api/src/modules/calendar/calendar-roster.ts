import {
  CalendarEventRosterDto,
  CalendarEventRosterGroupDto,
  CalendarEventRosterPersonDto,
  CalendarRosterResponseStatus,
} from '@kashyap/contracts';

export interface CalendarRosterRow {
  invitationId?: string;
  personId: string | null;
  userId: string | null;
  displayName: string | null;
  displayNameNepali?: string | null;
  displayNameEnglish?: string | null;
  photoVersion?: string | null;
  response: string | null;
  hasApp: boolean;
  proxyBy: string | null;
  proxyByName: string | null;
  proxyByNameNepali?: string | null;
  proxyByNameEnglish?: string | null;
  answeredByMe?: boolean;
  canAnswerFor?: boolean;
  respondedAt: Date | string | null;
  partySize?: number | null;
  answeredForOldTime?: boolean;
}

const GROUP_DEFINITIONS: ReadonlyArray<{
  status: CalendarRosterResponseStatus;
  key: CalendarEventRosterGroupDto['key'];
  label: CalendarEventRosterGroupDto['label'];
}> = [
  { status: 'GOING', key: 'going', label: 'Going' },
  { status: 'MAYBE', key: 'maybe', label: 'Maybe' },
  { status: 'DECLINED', key: 'declined', label: 'Not going' },
  { status: 'INVITED', key: 'awaiting', label: 'Awaiting' },
];

/** Normalizes a Person display name, falling back to neutral 'Member' when unavailable. */
export function normalizeRosterDisplayName(name?: string | null): string {
  if (typeof name !== 'string') return 'Member';
  const trimmed = name.trim();
  return trimmed.length > 0 ? trimmed : 'Member';
}

/** Maps raw invitation RSVP statuses into the four canonical roster groups. */
export function normalizeRosterResponse(status?: string | null): CalendarRosterResponseStatus {
  switch (status) {
    case 'GOING':
    case 'ATTENDING':
      return 'GOING';
    case 'MAYBE':
      return 'MAYBE';
    case 'DECLINED':
    case 'NOT_ATTENDING':
      return 'DECLINED';
    default:
      return 'INVITED';
  }
}

/** Formats proxy attribution label when an answer was submitted on behalf of an invitee. */
export function formatAnsweredByLabel(
  proxyBy: string | null,
  proxyByName?: string | null,
): string | null {
  if (!proxyBy) return null;
  return `answered by ${normalizeRosterDisplayName(proxyByName)}`;
}

function parseRespondedAt(value: Date | string | null): string | null {
  if (!value) return null;
  const parsed = value instanceof Date ? value : new Date(value);
  return Number.isNaN(parsed.getTime()) ? null : parsed.toISOString();
}

/**
 * RELATED #3: returns true when two or more Going replies with a household headcount
 * could double-count someone (same verified current spouse, verified parent-child link,
 * or proxy/relative link, and at least one of the pair reported more than 1 person).
 */
export function detectPossibleDoubleCount(
  rows: ReadonlyArray<Pick<CalendarRosterRow, 'personId' | 'userId' | 'proxyBy' | 'response' | 'partySize'>>,
  sharedHousePairs: ReadonlyArray<readonly [string, string]> = [],
): boolean {
  const counted = rows.filter(
    (r) =>
      normalizeRosterResponse(r.response) === 'GOING' &&
      typeof r.partySize === 'number' &&
      Number.isInteger(r.partySize) &&
      r.partySize >= 1 &&
      r.partySize <= 20,
  );
  if (counted.length < 2) return false;

  const pairKey = (a: string, b: string) => (a < b ? `${a}|${b}` : `${b}|${a}`);
  const houseSet = new Set(sharedHousePairs.map(([a, b]) => pairKey(a.toLowerCase(), b.toLowerCase())));

  for (let i = 0; i < counted.length; i++) {
    for (let j = i + 1; j < counted.length; j++) {
      const a = counted[i];
      const b = counted[j];
      if ((a.partySize ?? 0) <= 1 && (b.partySize ?? 0) <= 1) continue;
      if (a.proxyBy && b.proxyBy && a.proxyBy === b.proxyBy) return true;
      if (a.proxyBy && b.userId && a.proxyBy === b.userId) return true;
      if (b.proxyBy && a.userId && b.proxyBy === a.userId) return true;
      if (a.personId && b.personId && houseSet.has(pairKey(a.personId.toLowerCase(), b.personId.toLowerCase()))) {
        return true;
      }
    }
  }
  return false;
}

/** Groups individual RSVP rows into Going, Maybe, Not going, and Awaiting with counts. */
export function buildCalendarEventRoster(
  eventId: string,
  rows: ReadonlyArray<CalendarRosterRow>,
  opts?: { askPartySize?: boolean; possibleDoubleCount?: boolean },
): CalendarEventRosterDto {
  const hasAnyPartySize = rows.some((r) => typeof r.partySize === 'number' && r.partySize >= 1 && r.partySize <= 20);
  const includePartySize = Boolean(opts?.askPartySize) || hasAnyPartySize;
  const grouped: Record<
    CalendarRosterResponseStatus,
    Array<{ entry: CalendarEventRosterPersonDto; sortId: string }>
  > = {
    GOING: [],
    MAYBE: [],
    DECLINED: [],
    INVITED: [],
  };

  let peopleComing = 0;
  let partyReplies = 0;

  for (const row of rows) {
    const response = normalizeRosterResponse(row.response);
    const hasApp = Boolean(row.hasApp);
    const proxyBy = row.proxyBy ?? null;
    const proxyByName = proxyBy ? normalizeRosterDisplayName(row.proxyByName) : null;
    const validPartySize =
      response === 'GOING' &&
      typeof row.partySize === 'number' &&
      Number.isInteger(row.partySize) &&
      row.partySize >= 1 &&
      row.partySize <= 20
        ? row.partySize
        : null;
    if (validPartySize !== null) {
      peopleComing += validPartySize;
      partyReplies += 1;
    }
    const entry: CalendarEventRosterPersonDto = {
      personId: row.personId ?? null,
      userId: hasApp ? (row.userId ?? null) : null,
      displayName: normalizeRosterDisplayName(row.displayName),
      ...(row.displayNameNepali !== undefined ? { displayNameNepali: row.displayNameNepali } : {}),
      ...(row.displayNameEnglish !== undefined ? { displayNameEnglish: row.displayNameEnglish } : {}),
      ...(row.photoVersion !== undefined ? { photoVersion: row.photoVersion } : {}),
      response,
      hasApp,
      marker: hasApp ? null : 'no app',
      proxyBy,
      proxyByName,
      ...(row.proxyByNameNepali !== undefined ? { proxyByNameNepali: row.proxyByNameNepali } : {}),
      ...(row.proxyByNameEnglish !== undefined ? { proxyByNameEnglish: row.proxyByNameEnglish } : {}),
      ...(row.answeredByMe !== undefined ? { answeredByMe: row.answeredByMe } : {}),
      ...(row.canAnswerFor !== undefined ? { canAnswerFor: row.canAnswerFor } : {}),
      answeredByLabel: formatAnsweredByLabel(proxyBy, proxyByName),
      respondedAt: parseRespondedAt(row.respondedAt),
      ...(includePartySize ? { partySize: validPartySize } : {}),
      ...(row.answeredForOldTime ? { answeredForOldTime: true } : {}),
    };
    const sortId = `${entry.personId ?? ''}:${entry.userId ?? ''}:${row.invitationId ?? ''}`;
    grouped[response].push({ entry, sortId });
  }

  const groups: CalendarEventRosterGroupDto[] = GROUP_DEFINITIONS.map((def) => {
    const people = grouped[def.status]
      .sort((a, b) => {
        const byName = a.entry.displayName.localeCompare(b.entry.displayName, 'en', {
          sensitivity: 'base',
        });
        return byName !== 0 ? byName : a.sortId.localeCompare(b.sortId);
      })
      .map((item) => item.entry);
    return {
      status: def.status,
      key: def.key,
      label: def.label,
      count: people.length,
      people,
    };
  });

  const going = groups[0].count;
  const maybe = groups[1].count;
  const declined = groups[2].count;
  const awaiting = groups[3].count;

  return {
    eventId,
    ...(includePartySize ? { askPartySize: Boolean(opts?.askPartySize) } : {}),
    counts: {
      going,
      maybe,
      declined,
      notGoing: declined,
      awaiting,
      total: going + maybe + declined + awaiting,
      ...(includePartySize
        ? {
            peopleComing,
            partyReplies,
            possibleDoubleCount: Boolean(opts?.possibleDoubleCount),
          }
        : {}),
    },
    groups,
    people: groups.flatMap((group) => group.people),
  };
}
