import { accountPersonSql, familySqlScopeEnabled } from '../../common/family/request-place';
import type { QueryResultRow } from 'pg';
import type { CloseRelation } from '@kashyap/contracts';
import { CLOSE_RELATIVES_SQL } from '../../database/repositories/close-relatives-sql';

interface Runner {
  query<T extends QueryResultRow>(sql: string, params?: unknown[]): Promise<{ rows: T[] }>;
}

export interface CloseRelative {
  personId: string;
  /** What that person is to the one asked about. */
  relation: CloseRelation;
}

export async function closeRelatives(runner: Runner, personId: string, only?: string): Promise<CloseRelative[]> {
  const { rows } = await runner.query<{ person_id: string; relation: CloseRelation; place: number }>(
    CLOSE_RELATIVES_SQL, [personId, only ?? null]);
  return rows.sort((a, b) => a.place - b.place || a.person_id.localeCompare(b.person_id))
    .map((row) => ({ personId: row.person_id, relation: row.relation }));
}

/** What `otherId` is to `personId`, or null when they are not close relatives. */
export async function closeRelationTo(runner: Runner, personId: string, otherId: string): Promise<CloseRelation | null> {
  return (await closeRelatives(runner, personId, otherId))[0]?.relation ?? null;
}

/** Quiet: one line in the app for the other parents, children, spouse, brothers and sisters of someone who joined. No phone notification. */
export async function tellCloseFamily(tx: Runner, outboxId: string, personId: string, except: readonly string[]): Promise<void> {
  // Someone who keeps their page to themselves is not announced to their brothers and sisters.
  const hidden = (await tx.query<{ profile_visibility: string }>('SELECT profile_visibility FROM persons WHERE id = $1', [personId])).rows[0]?.profile_visibility === 'PRIVATE';
  const near = (await closeRelatives(tx, personId)).filter((relative) => !hidden || relative.relation !== 'SIBLING').map((relative) => relative.personId);
  await tx.query(
    `INSERT INTO notification_inbox (outbox_id, recipient_user_id, category, action, message, destination${familySqlScopeEnabled() ? ",family_id" : ""})
     SELECT $1, u.id, 'WORKFLOW', 'RELATIVE_JOINED', $4, '/link-requests'${familySqlScopeEnabled() ? ',(SELECT family_id FROM audit_outbox WHERE id=$1)' : ''}
       FROM persons p JOIN user_accounts u ON u.id = p.claimed_user_id AND ${accountPersonSql('u')} = p.id
       LEFT JOIN notification_preferences np ON np.user_id = u.id
      WHERE p.id = ANY($2::uuid[]) AND u.id <> ALL($3::uuid[]) AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
        AND COALESCE(np.in_app_enabled, TRUE) AND COALESCE(np.workflow_enabled, TRUE)
     ON CONFLICT (outbox_id, recipient_user_id) DO NOTHING`,
    [outboxId, near, except, 'तपाईंको परिवारका एक जना एपमा जोडिनुभयो। (Someone in your family joined the app.)']);
}
