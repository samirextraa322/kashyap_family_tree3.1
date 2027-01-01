import { accountPersonSql, selectedRoleSql, selectedAccountRolesSql } from '../../common/family/request-place';
import type { PoolClient } from 'pg';
import {
  CalendarRosterResponseStatus,
  CalendarRsvpProxyTargetDto,
  LivingStatus,
  PrivacyVisibility,
  Role,
} from '@kashyap/contracts';
import { FamilyCirclesService, PrivacyEngineService, type ViewerContext } from '../genealogy';
import { normalizeRosterDisplayName, normalizeRosterResponse } from './calendar-roster';

/** Maximum number of proxy-eligible invitees returned inline on the event detail payload. */
export const PROXY_TARGET_CAP = 50;

export interface ProxyQueryExecutor {
  query<T = Record<string, unknown>>(
    text: string,
    params?: unknown[],
    client?: PoolClient,
  ): Promise<{ rows: T[] }>;
}

export interface ProxyPersonVisibilityRow {
  id: string;
  branch_id: string | null;
  living_status: LivingStatus;
  birth_date_ad: string | Date | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  is_minor_protected: boolean;
  is_archived: boolean;
  profile_visibility: PrivacyVisibility;
  claimed_user_id: string | null;
}

export interface PersonNameRow {
  person_id: string;
  language: string;
  full_name: string | null;
}

export interface DualNames {
  displayName: string;
  displayNameNepali: string | null;
  displayNameEnglish: string | null;
}

export interface EventProxySummary {
  items: CalendarRsvpProxyTargetDto[];
  total: number;
}

export interface ProxyCandidateRow extends ProxyPersonVisibilityRow {
  eventId: string;
  response: string | null;
  proxyBy: string | null;
  proxyByPersonId: string | null;
  pp_id: string | null;
  pp_branch_id: string | null;
  pp_living_status: LivingStatus | null;
  pp_birth_date_ad: string | Date | null;
  pp_birth_date_bs: string | null;
  pp_birth_year_bs: number | null;
  pp_is_minor_protected: boolean | null;
  pp_is_archived: boolean | null;
  pp_profile_visibility: PrivacyVisibility | null;
  pp_claimed_user_id: string | null;
  isCloseRelative: boolean;
}

export interface LoadedEventProxyContext {
  answerForByEvent: Map<string, EventProxySummary>;
  loadViewer: () => Promise<ViewerContext | undefined>;
  isVisible: (viewer: ViewerContext | undefined, row: ProxyPersonVisibilityRow) => boolean;
}

/**
 * Canonical SQL predicate for the one-step verified relationship that lets a member
 * answer an event invitation on behalf of another Person. Shared by RSVP enforcement,
 * event detail payloads, and organizer roster flags so the rule never drifts.
 */
export function proxyRelationshipSql(personExpr: string, actorPersonParam: string): string {
  return `(EXISTS(SELECT 1 FROM parent_links pl WHERE pl.confidence='VERIFIED'
      AND ((pl.parent_id=${actorPersonParam} AND pl.child_id=${personExpr})
        OR (pl.parent_id=${personExpr} AND pl.child_id=${actorPersonParam})))
    OR EXISTS(SELECT 1 FROM spouse_links sl WHERE sl.confidence='VERIFIED' AND sl.status='CURRENT'
      AND ((sl.person_id=${actorPersonParam} AND sl.spouse_id=${personExpr})
        OR (sl.person_id=${personExpr} AND sl.spouse_id=${actorPersonParam}))))`;
}

/**
 * Canonical SQL predicate for who may answer on behalf of `personExpr` on `eventAlias`:
 * the event organizer, or a verified parent, child, or current spouse of that person.
 */
export function canProxyForInviteeSql(opts: {
  eventAlias: string;
  actorIdParam: string;
  actorPersonParam: string;
  personExpr: string;
}): string {
  const { eventAlias, actorIdParam, actorPersonParam, personExpr } = opts;
  return `(${eventAlias}.host_user_id=${actorIdParam}
    OR (${actorPersonParam}::uuid IS NOT NULL
      AND ${actorPersonParam}::uuid <> ${personExpr}
      AND ${proxyRelationshipSql(personExpr, actorPersonParam)}))`;
}

/** True when a Person already has an active, non-suspended, non-deleted account. */
export function activeAccountExistsSql(personAlias: string): string {
  return `EXISTS(SELECT 1 FROM user_accounts ua
    WHERE ua.is_active=TRUE AND ua.is_suspended=FALSE AND ua.deleted_at IS NULL
      AND (${accountPersonSql('ua')}=${personAlias}.id OR (${personAlias}.is_claimed=TRUE AND ${personAlias}.claimed_user_id=ua.id)))`;
}

/** True when a Person has no deceased status or death date recorded. */
export function notDeceasedSql(personAlias: string): string {
  return `(${personAlias}.living_status<>'DECEASED'
    AND ${personAlias}.death_date_ad IS NULL
    AND ${personAlias}.death_date_bs IS NULL
    AND ${personAlias}.death_year_bs IS NULL)`;
}

export type ProxyCheckOutcome = 'ALLOWED' | 'NO_PERSON' | 'SELF' | 'NOT_LINKED';

/** Runtime enforcement using the exact same `proxyRelationshipSql` rule as list queries. */
export async function checkProxyAllowed(
  client: Pick<PoolClient, 'query'>,
  params: {
    eventHostUserId: string;
    actorUserId: string;
    actorPersonId: string | null;
    inviteePersonId: string;
  },
): Promise<ProxyCheckOutcome> {
  if (params.eventHostUserId === params.actorUserId) return 'ALLOWED';
  if (!params.actorPersonId) return 'NO_PERSON';
  if (params.actorPersonId === params.inviteePersonId) return 'SELF';
  const result = await client.query(
    `SELECT 1 WHERE ${proxyRelationshipSql('$2::uuid', '$1::uuid')}`,
    [params.actorPersonId, params.inviteePersonId],
  );
  return result.rows.length > 0 ? 'ALLOWED' : 'NOT_LINKED';
}

export function isPersonVisibleForProxy(
  privacy: PrivacyEngineService,
  viewer: ViewerContext | undefined,
  row: ProxyPersonVisibilityRow,
): boolean {
  if (!viewer?.userId || row.is_archived || row.is_minor_protected) return false;
  return (
    privacy.isRecordVisible(
      {
        ...row,
        branch_id: row.branch_id ?? undefined,
        claimed_user_id: row.claimed_user_id ?? undefined,
      },
      viewer,
    ) && !privacy.isNameOnly(viewer, row.id, row.branch_id ?? undefined)
  );
}

export function extractProxyActorRow(row: {
  pp_id: string | null;
  pp_branch_id: string | null;
  pp_living_status: LivingStatus | null;
  pp_birth_date_ad: string | Date | null;
  pp_birth_date_bs: string | null;
  pp_birth_year_bs: number | null;
  pp_is_minor_protected: boolean | null;
  pp_is_archived: boolean | null;
  pp_profile_visibility: PrivacyVisibility | null;
  pp_claimed_user_id: string | null;
}): ProxyPersonVisibilityRow | null {
  if (
    !row.pp_id ||
    !row.pp_living_status ||
    !row.pp_profile_visibility ||
    row.pp_is_minor_protected === null ||
    row.pp_is_archived === null
  ) {
    return null;
  }
  return {
    id: row.pp_id,
    branch_id: row.pp_branch_id,
    living_status: row.pp_living_status,
    birth_date_ad: row.pp_birth_date_ad,
    birth_date_bs: row.pp_birth_date_bs,
    birth_year_bs: row.pp_birth_year_bs,
    is_minor_protected: row.pp_is_minor_protected,
    is_archived: row.pp_is_archived,
    profile_visibility: row.pp_profile_visibility,
    claimed_user_id: row.pp_claimed_user_id,
  };
}

export function pickDualNames(
  names: ReadonlyArray<PersonNameRow>,
  personId: string,
): DualNames {
  const rows = names.filter((n) => n.person_id === personId);
  const first = rows[0]?.full_name ?? null;
  const ne = rows.find((n) => n.language === 'ne')?.full_name ?? null;
  const en = rows.find((n) => n.language === 'en')?.full_name ?? null;
  return {
    displayName: normalizeRosterDisplayName(first ?? en ?? ne),
    displayNameNepali: ne ? ne.trim() : null,
    displayNameEnglish: en ? en.trim() : null,
  };
}

export async function loadDualNamesMap(
  executor: ProxyQueryExecutor,
  personIds: Iterable<string>,
  client?: PoolClient,
): Promise<Map<string, DualNames>> {
  const uniqueIds = [...new Set(personIds)].filter(Boolean);
  const out = new Map<string, DualNames>();
  if (uniqueIds.length === 0) return out;
  const rows = (
    await executor.query<PersonNameRow>(
      `SELECT person_id, language, full_name
       FROM person_names
       WHERE person_id = ANY($1::uuid[]) AND NULLIF(BTRIM(full_name), '') IS NOT NULL
       ORDER BY person_id, is_primary DESC, id`,
      [uniqueIds],
      client,
    )
  ).rows;
  for (const id of uniqueIds) {
    out.set(id, pickDualNames(rows, id));
  }
  return out;
}

export async function loadProxyViewerContext(
  executor: ProxyQueryExecutor,
  userId: string,
  circles: FamilyCirclesService | undefined,
  client?: PoolClient,
): Promise<ViewerContext | undefined> {
  const row = (
    await executor.query<{
      person_id: string | null;
      roles: string[];
      assignments: Array<{ role: Role; branchId: string | null }>;
    }>(
      proxyViewerSql(),
      [userId],
      client,
    )
  ).rows[0];
  if (!row) return undefined;
  return proxyViewerOf(row, userId, circles, client);
}

/**
 * Batch-loads proxy-eligible invitees for a list of calendar events using the exact
 * shared eligibility rule, family circles visibility, dual-language names, and a
 * cap of 50 per event (prioritizing verified 1-step relatives).
 */
export async function loadProxyTargetsForEvents(params: {
  executor: ProxyQueryExecutor;
  events: ReadonlyArray<{
    id: string;
    lifecycle_state: string;
    recurrence_rule_id: string | null;
  }>;
  userId: string;
  privacy: PrivacyEngineService;
  circles?: FamilyCirclesService;
  client?: PoolClient;
  preloaded?: { candidates: ProxyCandidateRow[]; viewer: ViewerContext | undefined; names: Map<string, DualNames> };
}): Promise<LoadedEventProxyContext> {
  const { executor, events, userId, privacy, circles, client } = params;
  let cachedViewer = params.preloaded?.viewer;
  let viewerLoaded = params.preloaded !== undefined;

  const loadViewer = async (): Promise<ViewerContext | undefined> => {
    if (!viewerLoaded) {
      cachedViewer = await loadProxyViewerContext(executor, userId, circles, client);
      viewerLoaded = true;
    }
    return cachedViewer;
  };
  const isVisible = (viewer: ViewerContext | undefined, row: ProxyPersonVisibilityRow): boolean =>
    isPersonVisibleForProxy(privacy, viewer, row);

  const answerForByEvent = new Map<string, EventProxySummary>();
  const eligibleEventIds = events
    .filter((e) => e.lifecycle_state === 'ACTIVE' && !e.recurrence_rule_id)
    .map((e) => e.id);

  if (eligibleEventIds.length === 0) {
    return { answerForByEvent, loadViewer, isVisible };
  }

  const candidateRows = params.preloaded?.candidates ?? (
    await executor.query<ProxyCandidateRow>(
      proxyCandidatesSql(),
      [eligibleEventIds, userId],
      client,
    )
  ).rows;

  if (candidateRows.length === 0) {
    return { answerForByEvent, loadViewer, isVisible };
  }

  const viewer = await loadViewer();
  const visibleRows = candidateRows.filter((row) => isVisible(viewer, row));
  if (visibleRows.length === 0) {
    return { answerForByEvent, loadViewer, isVisible };
  }

  const nameIds = new Set<string>();
  const visibleProxyByPerson = new Map<string, boolean>();
  for (const row of visibleRows) {
    nameIds.add(row.id);
    if (row.proxyBy && row.proxyBy !== userId && row.proxyByPersonId) {
      const ppRow = extractProxyActorRow(row);
      const canSeeProxyActor = ppRow !== null && isVisible(viewer, ppRow);
      visibleProxyByPerson.set(row.proxyByPersonId, canSeeProxyActor);
      if (canSeeProxyActor) nameIds.add(row.proxyByPersonId);
    }
  }

  const namesMap = params.preloaded?.names ?? await loadDualNamesMap(executor, nameIds, client);
  const byEvent = new Map<string, CalendarRsvpProxyTargetDto[]>();

  for (const row of visibleRows) {
    const names = namesMap.get(row.id) ?? {
      displayName: 'Member',
      displayNameNepali: null,
      displayNameEnglish: null,
    };
    const answeredByMe = Boolean(row.proxyBy && row.proxyBy === userId);
    let proxyByName: string | null = null;
    let proxyByNameNepali: string | null = null;
    let proxyByNameEnglish: string | null = null;
    if (row.proxyBy && !answeredByMe && row.proxyByPersonId && visibleProxyByPerson.get(row.proxyByPersonId)) {
      const actorNames = namesMap.get(row.proxyByPersonId);
      if (actorNames) {
        proxyByName = actorNames.displayName;
        proxyByNameNepali = actorNames.displayNameNepali;
        proxyByNameEnglish = actorNames.displayNameEnglish;
      }
    }
    const response: CalendarRosterResponseStatus = normalizeRosterResponse(row.response);
    const dto: CalendarRsvpProxyTargetDto = {
      personId: row.id,
      displayName: names.displayName,
      displayNameNepali: names.displayNameNepali,
      displayNameEnglish: names.displayNameEnglish,
      // Only claimed active accounts currently store avatar assets (PersonPhotoService).
      photoVersion: null,
      response,
      proxyBy: row.proxyBy ?? null,
      proxyByName,
      proxyByNameNepali,
      proxyByNameEnglish,
      answeredByMe,
      isCloseRelative: Boolean(row.isCloseRelative),
    };
    const list = byEvent.get(row.eventId) ?? [];
    list.push(dto);
    byEvent.set(row.eventId, list);
  }

  for (const [eventId, list] of byEvent.entries()) {
    list.sort((a, b) => {
      if (a.isCloseRelative !== b.isCloseRelative) return a.isCloseRelative ? -1 : 1;
      const byName = a.displayName.localeCompare(b.displayName, 'en', { sensitivity: 'base' });
      return byName !== 0 ? byName : a.personId.localeCompare(b.personId);
    });
    answerForByEvent.set(eventId, {
      items: list.slice(0, PROXY_TARGET_CAP),
      total: list.length,
    });
  }

  return { answerForByEvent, loadViewer, isVisible };
}

/** Shared projection for event-page and calendar-page proxy targets. */
export const proxyCandidatesSql = () => `SELECT DISTINCT ON (e.id, p.id)
         e.id AS "eventId",
         p.id,
         p.branch_id,
         p.living_status,
         p.birth_date_ad,
         p.birth_date_bs,
         p.birth_year_bs,
         p.is_minor_protected,
         p.is_archived,
         p.profile_visibility,
         p.claimed_user_id,
         i.rsvp_status AS "response",
         i.proxy_by AS "proxyBy",
         ${accountPersonSql('pu')} AS "proxyByPersonId",
         pp.id AS "pp_id",
         pp.branch_id AS "pp_branch_id",
         pp.living_status AS "pp_living_status",
         pp.birth_date_ad AS "pp_birth_date_ad",
         pp.birth_date_bs AS "pp_birth_date_bs",
         pp.birth_year_bs AS "pp_birth_year_bs",
         pp.is_minor_protected AS "pp_is_minor_protected",
         pp.is_archived AS "pp_is_archived",
         pp.profile_visibility AS "pp_profile_visibility",
         pp.claimed_user_id AS "pp_claimed_user_id",
         (${accountPersonSql('u')} IS NOT NULL AND ${accountPersonSql('u')} <> p.id AND ${proxyRelationshipSql('p.id', accountPersonSql('u'))}) AS "isCloseRelative"
       FROM calendar_events e
       JOIN user_accounts u ON u.id = $2
       JOIN event_invitations i ON i.event_id = e.id AND i.revoked_at IS NULL
       LEFT JOIN user_accounts iu ON iu.id = i.invited_user_id
       JOIN persons p ON p.id = COALESCE(i.invited_person_id, ${accountPersonSql('iu')})
       LEFT JOIN user_accounts pu ON pu.id = i.proxy_by
       LEFT JOIN persons pp ON pp.id = ${accountPersonSql('pu')}
       WHERE e.id = ANY($1::uuid[])
         AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
         AND p.is_archived = FALSE
         AND (${accountPersonSql('u')} IS NULL OR p.id <> ${accountPersonSql('u')})
         AND ${notDeceasedSql('p')}
         AND NOT ${activeAccountExistsSql('p')}
         AND ${canProxyForInviteeSql({
           eventAlias: 'e',
           actorIdParam: 'u.id',
           actorPersonParam: accountPersonSql('u'),
           personExpr: 'p.id',
         })}
       ORDER BY e.id, p.id, (i.invited_person_id = p.id) DESC, i.updated_at DESC`;

export const proxyViewerSql = () => `SELECT ${accountPersonSql('u')} AS person_id,
         ${selectedAccountRolesSql('u.id') ?? 'COALESCE(ARRAY(SELECT role FROM user_roles WHERE user_id=u.id), ARRAY[]::text[])'} AS roles,
         COALESCE(ARRAY(SELECT jsonb_build_object('role', role, 'branchId', branch_id) FROM user_roles WHERE user_id=u.id${selectedRoleSql('user_roles')}), ARRAY[]::jsonb[]) AS assignments
       FROM user_accounts u
       WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL`;

export async function proxyViewerOf(
  row: {person_id: string | null; roles: string[]; assignments: Array<{role: Role; branchId: string | null}>},
  userId: string, circles?: FamilyCirclesService, client?: PoolClient,
): Promise<ViewerContext> {
  const roles = row.roles as Role[];
  const roleAssignments = row.assignments.map((a) => ({
    role: a.role,
    branchId: a.branchId,
  }));
  const branchIds = roleAssignments
    .map((a) => a.branchId)
    .filter((b): b is string => Boolean(b));
  const base: ViewerContext = {
    userId,
    personId: row.person_id ?? undefined,
    roles,
    roleAssignments,
    branchId: branchIds[0],
    branchIds,
    isVerifiedMember: roles.some((r) => !['GUEST', 'REGISTERED_USER'].includes(r)),
  };
  return circles ? circles.withCircles(base, client) : base;
}
