import { FIRST_FAMILY_ID, firstFamilyAccountSql, firstFamilySql, requestFamilySql } from '../../database/repositories/families';
import { Injectable } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';

export interface FlooredCount {
  count: number | null;
  display: string;
  suppressed: boolean;
}

export interface RequestWaitQueue {
  key: string;
  label: string;
  open: FlooredCount;
  medianHours: number | null;
  oldestHours: number | null;
}

export interface HowItIsGoingDto {
  generatedAt: string;
  privacyFloor: number;
  invitedJoined7d: {
    invited: FlooredCount;
    joinedWithin7Days: FlooredCount;
    percent: number | null;
    note: string;
  };
  weeklyActiveMembers: {
    activeLast7Days: FlooredCount;
    estimated: true;
    note: string;
  };
  householdsConnected: {
    known: false;
    optInMapHouseholds: FlooredCount;
    note: string;
  };
  eventReplies3dBefore: {
    eventsCounted: FlooredCount;
    invited: FlooredCount;
    repliedBy3DaysBefore: FlooredCount;
    percent: number | null;
    note: string;
  };
  weeklyActiveOver55: {
    activeLast7Days: FlooredCount;
    knownBirthDateMembers: FlooredCount;
    note: string;
  };
  requestWaitHours: {
    totalOpen: FlooredCount;
    medianHours: number | null;
    oldestHours: number | null;
    queues: RequestWaitQueue[];
    note: string;
  };
}

export const SMALL_CELL_FLOOR = 5;

export function floorCount(raw: number): FlooredCount {
  const n = Number.isFinite(raw) ? Math.max(0, Math.floor(raw)) : 0;
  if (n === 0) return { count: 0, display: '0', suppressed: false };
  if (n < SMALL_CELL_FLOOR) {
    return { count: null, display: `fewer than ${SMALL_CELL_FLOOR}`, suppressed: true };
  }
  return { count: n, display: String(n), suppressed: false };
}

/** Suppresses percentage whenever either part or the remainder would expose a small cell (1..4). */
export function safePercent(numerator: number, denominator: number): number | null {
  const num = Math.max(0, Math.floor(numerator));
  const den = Math.max(0, Math.floor(denominator));
  if (den < SMALL_CELL_FLOOR) return null;
  if (num > 0 && num < SMALL_CELL_FLOOR) return null;
  const rest = den - num;
  if (rest > 0 && rest < SMALL_CELL_FLOOR) return null;
  return Math.round((num / den) * 100);
}

function roundHours(value: number | string | null | undefined): number | null {
  if (value === null || value === undefined) return null;
  const n = Number(value);
  if (!Number.isFinite(n) || n < 0) return null;
  return Math.round(n * 10) / 10;
}

interface WaitRow {
  key: string;
  open_count: number | string;
  median_hours: number | string | null;
  oldest_hours: number | string | null;
}

const QUEUE_LABELS: Record<string, string> = {
  claims: 'Requests to link a profile',
  changes: 'Suggested family tree changes',
  links: 'Family link requests',
  removals: 'Requests to remove a person',
  post_reports: 'Reported community posts',
  comment_reports: 'Reported comments',
  chat_reports: 'Reported chat messages',
  event_reports: 'Reported events and event photos',
};

// The numbers are read by the main admins, who have the first family: every count is of that family.
const person0 = (family: string) => firstFamilySql(`COALESCE(${family}, '${FIRST_FAMILY_ID}'::uuid)`);
const person = (id: string) => person0(`(SELECT family_id FROM persons WHERE id = ${id})`);

@Injectable()
export class HowItIsGoingService {
  constructor(private readonly db: DatabaseService) {}

  async summary(): Promise<HowItIsGoingDto> {
    const [
      invitedRes,
      weeklyRes,
      householdsRes,
      repliesRes,
      over55Res,
      waitTotalsRes,
      waitQueuesRes,
    ] = await Promise.all([
      this.db.query<{ invited: string; joined_7d: string }>(`
        WITH all_invites AS (
          SELECT created_at, consumed_at AS joined_at
          FROM person_link_invitations
          WHERE revoked_at IS NULL AND ${person('target_person_id')}
          UNION ALL
          SELECT created_at, used_at AS joined_at
          FROM access_invites
          WHERE revoked_at IS NULL AND ${firstFamilySql('family_id')}
        )
        SELECT
          COUNT(*)::text AS invited,
          COUNT(*) FILTER (
            WHERE joined_at IS NOT NULL
              AND joined_at <= created_at + INTERVAL '7 days'
          )::text AS joined_7d
        FROM all_invites
      `),
      this.db.query<{ active: string }>(`
        SELECT COUNT(DISTINCT u.id)::text AS active
        FROM user_accounts u
        WHERE u.deleted_at IS NULL
          AND u.is_active = TRUE
          AND u.is_suspended = FALSE
          AND u.analytics_opt_out = FALSE
          AND ${firstFamilyAccountSql('u.id')}
          AND (
            EXISTS (
              SELECT 1 FROM user_sessions s
              WHERE s.user_id = u.id
                AND s.created_at >= NOW() - INTERVAL '7 days'
            )
            OR EXISTS (
              SELECT 1 FROM devices d
              WHERE d.user_id = u.id
                AND d.last_active_at >= NOW() - INTERVAL '7 days'
            )
          )
      `),
      this.db.query<{ opt_in: string }>(`
        SELECT COUNT(*)::text AS opt_in
        FROM household_locations
        WHERE status = 'APPROVED' AND map_consent = TRUE AND ${person('person_id')}
      `),
      this.db.query<{ events: string; invited: string; replied: string }>(`
        WITH recent_events AS (
          SELECT id, starts_at
          FROM calendar_events
          WHERE lifecycle_state = 'ACTIVE' AND ${firstFamilySql('family_id')}
            AND starts_at IS NOT NULL
            AND starts_at <= NOW()
            AND starts_at >= NOW() - INTERVAL '90 days'
        ),
        live_invites AS (
          SELECT
            re.id AS event_id,
            re.starts_at,
            i.invited_person_id,
            i.invited_user_id,
            i.rsvp_status,
            i.responded_at
          FROM recent_events re
          JOIN event_invitations i ON i.event_id = re.id
          WHERE i.revoked_at IS NULL
        )
        SELECT
          COUNT(DISTINCT event_id)::text AS events,
          COUNT(*)::text AS invited,
          COUNT(*) FILTER (
            WHERE (
              responded_at IS NOT NULL
              AND rsvp_status <> 'INVITED'
              AND responded_at <= starts_at - INTERVAL '3 days'
            ) OR EXISTS (
              SELECT 1 FROM event_rsvp_history h
              WHERE h.event_id = live_invites.event_id
                AND (
                  (live_invites.invited_person_id IS NOT NULL AND h.invited_person_id = live_invites.invited_person_id)
                  OR (live_invites.invited_user_id IS NOT NULL AND h.invited_user_id = live_invites.invited_user_id)
                )
                AND h.recorded_at <= live_invites.starts_at - INTERVAL '3 days'
            )
          )::text AS replied
        FROM live_invites
      `),
      this.db.query<{ active_55: string; known_ad: string }>(`
        SELECT
          COUNT(DISTINCT u.id) FILTER (
            WHERE p.birth_date_ad <= (CURRENT_DATE - INTERVAL '55 years')
              AND (
                EXISTS (
                  SELECT 1 FROM user_sessions s
                  WHERE s.user_id = u.id
                    AND s.created_at >= NOW() - INTERVAL '7 days'
                )
                OR EXISTS (
                  SELECT 1 FROM devices d
                  WHERE d.user_id = u.id
                    AND d.last_active_at >= NOW() - INTERVAL '7 days'
                )
              )
          )::text AS active_55,
          COUNT(DISTINCT u.id)::text AS known_ad
        FROM user_accounts u
        JOIN persons p ON p.id = u.person_id
        WHERE u.deleted_at IS NULL
          AND u.is_active = TRUE
          AND u.is_suspended = FALSE
          AND u.analytics_opt_out = FALSE
          AND p.is_archived = FALSE AND ${firstFamilySql('p.family_id')}
          AND p.birth_date_ad IS NOT NULL
      `),
      this.db.query<{ open_count: string; median_hours: string | null; oldest_hours: string | null }>(`
        WITH open_items AS (
          SELECT created_at FROM profile_claims
            WHERE status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED', 'CORRECTION_REQUESTED') AND ${person('target_person_id')}
          UNION ALL
          SELECT created_at FROM genealogy_change_requests
            WHERE status IN ('PENDING', 'RESUBMITTED', 'ESCALATED') AND ${firstFamilySql(requestFamilySql('genealogy_change_requests'))}
          UNION ALL
          SELECT created_at FROM link_requests
            WHERE status IN ('proposed', 'half_accepted', 'needs_review') AND ${person('parent_person_id')}
          UNION ALL
          SELECT created_at FROM person_removal_requests
            WHERE status IN ('received', 'first_approved') AND ${person('person_id')}
          UNION ALL
          SELECT created_at FROM community_reports WHERE status = 'OPEN' AND ${person0(`(SELECT family_id FROM community_posts WHERE id = post_id)`)}
          UNION ALL
          SELECT created_at FROM community_comment_reports WHERE status = 'OPEN' AND ${person0(`(SELECT p.family_id FROM community_comments c JOIN community_posts p ON p.id = c.post_id WHERE c.id = comment_id)`)}
          UNION ALL
          SELECT created_at FROM chat_message_reports WHERE status = 'OPEN' AND ${firstFamilyAccountSql('(SELECT sender_id FROM chat_messages WHERE id = message_id)')}
          UNION ALL
          SELECT created_at FROM content_reports WHERE status = 'OPEN' AND ${person0(`(SELECT family_id FROM calendar_events WHERE id = event_id)`)}
        )
        SELECT
          COUNT(*)::text AS open_count,
          percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0)::text AS median_hours,
          MAX(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0)::text AS oldest_hours
        FROM open_items
      `),
      this.db.query<WaitRow>(`
        WITH open_items AS (
          SELECT 'claims' AS key, created_at FROM profile_claims
            WHERE status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED', 'CORRECTION_REQUESTED') AND ${person('target_person_id')}
          UNION ALL
          SELECT 'changes' AS key, created_at FROM genealogy_change_requests
            WHERE status IN ('PENDING', 'RESUBMITTED', 'ESCALATED') AND ${firstFamilySql(requestFamilySql('genealogy_change_requests'))}
          UNION ALL
          SELECT 'links' AS key, created_at FROM link_requests
            WHERE status IN ('proposed', 'half_accepted', 'needs_review') AND ${person('parent_person_id')}
          UNION ALL
          SELECT 'removals' AS key, created_at FROM person_removal_requests
            WHERE status IN ('received', 'first_approved') AND ${person('person_id')}
          UNION ALL
          SELECT 'post_reports' AS key, created_at FROM community_reports WHERE status = 'OPEN' AND ${person0(`(SELECT family_id FROM community_posts WHERE id = post_id)`)}
          UNION ALL
          SELECT 'comment_reports' AS key, created_at FROM community_comment_reports WHERE status = 'OPEN' AND ${person0(`(SELECT p.family_id FROM community_comments c JOIN community_posts p ON p.id = c.post_id WHERE c.id = comment_id)`)}
          UNION ALL
          SELECT 'chat_reports' AS key, created_at FROM chat_message_reports WHERE status = 'OPEN' AND ${firstFamilyAccountSql('(SELECT sender_id FROM chat_messages WHERE id = message_id)')}
          UNION ALL
          SELECT 'event_reports' AS key, created_at FROM content_reports WHERE status = 'OPEN' AND ${person0(`(SELECT family_id FROM calendar_events WHERE id = event_id)`)}
        )
        SELECT
          key,
          COUNT(*)::text AS open_count,
          percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0)::text AS median_hours,
          MAX(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0)::text AS oldest_hours
        FROM open_items
        GROUP BY key
        ORDER BY MAX(EXTRACT(EPOCH FROM (NOW() - created_at))) DESC
      `),
    ]);

    const invitedNum = Number(invitedRes.rows[0]?.invited ?? 0);
    const joined7dNum = Number(invitedRes.rows[0]?.joined_7d ?? 0);
    const activeNum = Number(weeklyRes.rows[0]?.active ?? 0);
    const optInHouseholds = Number(householdsRes.rows[0]?.opt_in ?? 0);
    const eventsCount = Number(repliesRes.rows[0]?.events ?? 0);
    const eventInvited = Number(repliesRes.rows[0]?.invited ?? 0);
    const eventReplied = Number(repliesRes.rows[0]?.replied ?? 0);
    const active55 = Number(over55Res.rows[0]?.active_55 ?? 0);
    const knownAd = Number(over55Res.rows[0]?.known_ad ?? 0);
    const openTotal = Number(waitTotalsRes.rows[0]?.open_count ?? 0);

    return {
      generatedAt: new Date().toISOString(),
      privacyFloor: SMALL_CELL_FLOOR,
      invitedJoined7d: {
        invited: floorCount(invitedNum),
        joinedWithin7Days: floorCount(joined7dNum),
        percent: safePercent(joined7dNum, invitedNum),
        note: 'Counts personal link invites and email/SMS access invites that were not revoked. Reusable family codes are left out because we cannot know how many people received them.',
      },
      weeklyActiveMembers: {
        activeLast7Days: floorCount(activeNum),
        estimated: true,
        note: 'Estimated from recent sign-ins, session refreshes, and device activity over the last 7 days for opted-in accounts. The app does not send a separate app-open signal yet.',
      },
      householdsConnected: {
        known: false,
        optInMapHouseholds: floorCount(optInHouseholds),
        note: 'Cannot be counted honestly yet: the app does not group every family into households. Only approved households shared on the map are shown.',
      },
      eventReplies3dBefore: {
        eventsCounted: floorCount(eventsCount),
        invited: floorCount(eventInvited),
        repliedBy3DaysBefore: floorCount(eventReplied),
        percent: safePercent(eventReplied, eventInvited),
        note: 'Covers active events from the past 90 days that had a start time and invite list. Counts guests with a reply recorded at least 3 days before the event.',
      },
      weeklyActiveOver55: {
        activeLast7Days: floorCount(active55),
        knownBirthDateMembers: floorCount(knownAd),
        note: 'Uses exact Gregorian birth dates only (for opted-in accounts active in the past 7 days). Bikram Sambat-only birth years are not converted because calendar conversion is not yet approved.',
      },
      requestWaitHours: {
        totalOpen: floorCount(openTotal),
        medianHours: openTotal >= SMALL_CELL_FLOOR ? roundHours(waitTotalsRes.rows[0]?.median_hours) : null,
        oldestHours: openTotal > 0 ? roundHours(waitTotalsRes.rows[0]?.oldest_hours) : null,
        queues: waitQueuesRes.rows.map((row) => {
          const count = Number(row.open_count ?? 0);
          return {
            key: row.key,
            label: QUEUE_LABELS[row.key] ?? row.key,
            open: floorCount(count),
            medianHours: count >= SMALL_CELL_FLOOR ? roundHours(row.median_hours) : null,
            oldestHours: count > 0 ? roundHours(row.oldest_hours) : null,
          };
        }),
        note: 'Shows how long currently open requests have waited, with no names. Median hours are hidden for groups smaller than 5.',
      },
    };
  }
}
