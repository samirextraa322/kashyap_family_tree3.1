import { endRequestsWithoutPlace } from '../../database/repositories/family-code-ended';
import { ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { AloneDecisionDto } from '@kashyap/contracts';
import { endSessions } from '../../database/repositories/end-sessions';
import { uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { anyPrivateBranch, branchHidden, requestBranch, seesRequest } from '../../database/repositories/branch-wall';
import { ALONE_UNDO_DAYS, holdFamilyAdmins, runsFamily } from '../../database/repositories/second-person';
import type { AuthenticatedUser } from '../auth';
import { ClaimsService } from './claims.service';

interface DecisionRow {
  id: string;
  family_id: string;
  claim_id: string;
  account_id: string;
  person_id: string;
  decided_by: string | null;
  decided_at: Date;
  unplaced_id: string | null;
  unplaced_status: string | null;
  created_persons: Array<{ id: string; version: number }>;
  undone_at: Date | null;
}

const OPEN = `undone_at IS NULL AND decided_at > CURRENT_TIMESTAMP - INTERVAL '${ALONE_UNDO_DAYS} days'`;

/**
 * What a single admin decided without a second person, and taking it back within 7 days. Any admin of the family
 * may: the account loses the place as after an upheld dispute, and is waiting or without a family again.
 */
@Injectable()
export class AloneDecisionsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly claims: ClaimsService,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async list(actor: AuthenticatedUser, rawFamilyId: unknown): Promise<AloneDecisionDto[]> {
    const familyId = uuid(rawFamilyId, 'family').toLowerCase();
    return this.db.transaction(async (client) => {
      const rows = (await client.query<DecisionRow & { name_ne: string | null; name_en: string | null }>(
        `SELECT d.*,
                (SELECT n.full_name FROM person_names n WHERE n.person_id = d.person_id AND n.language = 'ne'
                  ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_ne,
                (SELECT n.full_name FROM person_names n WHERE n.person_id = d.person_id AND n.language = 'en'
                  ORDER BY n.is_primary DESC, n.id LIMIT 1) AS name_en
           FROM sole_admin_decisions d
           JOIN profile_claims c ON c.id = d.claim_id AND c.status = 'APPROVED'
          WHERE d.family_id = $1 AND ${OPEN}
          ORDER BY d.decided_at DESC, d.id LIMIT 100`,
        [familyId],
      )).rows;
      const runs = await runsFamily(client, actor.id, familyId);
      const found: AloneDecisionDto[] = [];
      for (const row of rows) {
        if (!(await this.mayUndo(client, actor, row, runs))) continue;
        const behind = await branchHidden(client, actor.id);
        const named = async (id: string | null) =>
          (!id || behind.accounts.includes(id) ? null : (await this.claims.accountName(id, client)) ?? null);
        found.push({
          id: row.id,
          personId: row.person_id,
          personName: { ...(row.name_ne ? { ne: row.name_ne } : {}), ...(row.name_en ? { en: row.name_en } : {}) },
          accountName: await named(row.account_id),
          decidedByName: await named(row.decided_by),
          decidedAt: row.decided_at.toISOString(),
          undoUntil: new Date(row.decided_at.getTime() + ALONE_UNDO_DAYS * 86_400_000).toISOString(),
        });
      }
      if (!runs && !found.length) {
        throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED', message: 'Only a family admin can do this' });
      }
      return found;
    });
  }

  /** An admin of the family who may see the person, or an admin of the private branch it is inside. */
  private async mayUndo(client: PoolClient, actor: AuthenticatedUser, row: DecisionRow, runs: boolean): Promise<boolean> {
    if (actor.id === row.account_id) return false;
    const request = (await anyPrivateBranch(client)) ? await requestBranch(client, 'claim', row.claim_id) : null;
    if (request && !(await seesRequest(client, actor.id, request))) return false;
    if ((await branchHidden(client, actor.id)).persons.includes(row.person_id)) return false;
    return runs || !!request?.admins.includes(actor.id);
  }

  async undo(actor: AuthenticatedUser, rawId: string): Promise<{ id: string; undone: true }> {
    const id = uuid(rawId, 'decision').toLowerCase();
    const missing = () => new NotFoundException({ errorCode: 'DECISION_NOT_FOUND', message: 'Not found' });
    return this.db.transaction(async (client) => {
      const seen = (await client.query<DecisionRow>('SELECT * FROM sole_admin_decisions WHERE id = $1', [id])).rows[0];
      if (!seen) throw missing();
      // The tree before the family's row: merging two records takes them in this order.
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      await holdFamilyAdmins(client, seen.family_id);
      const claim = (await client.query('SELECT * FROM profile_claims WHERE id = $1 FOR UPDATE', [seen.claim_id])).rows[0];
      const row = (await client.query<DecisionRow & { open: boolean }>(
        `SELECT *, (${OPEN}) AS open FROM sole_admin_decisions WHERE id = $1 FOR UPDATE`, [id])).rows[0];
      // Asked before the claim is changed: somebody who may not is answered as if there were nothing.
      if (!claim || !row || !(await this.mayUndo(client, actor, row, await runsFamily(client, actor.id, row.family_id)))) throw missing();
      if (!row.open || claim.status !== 'APPROVED') {
        throw new ConflictException({
          errorCode: 'UNDO_NOT_POSSIBLE',
          message: 'This can no longer be undone.',
          messageNepali: 'यो अब फिर्ता लिन मिल्दैन।',
        });
      }
      // Read before the account is taken off, which itself changes the record.
      const untouched = await this.untouched(client, row);

      await this.claims.undoApprovedJoin(client, claim, actor.id, 'Undone: it was decided without a second admin');
      await this.removeMadeRecords(client, untouched, actor.id);
      await client.query(
        "UPDATE distant_relative_joins SET status = 'UNDONE' WHERE claim_id = $1 AND status = 'JOINED'", [row.claim_id]);
      if (row.unplaced_id) {
        await client.query(
          `UPDATE unplaced_memberships u SET status = $2, placed_person_id = NULL, placed_by = NULL, ended_at = NULL, updated_at = CURRENT_TIMESTAMP
            WHERE u.id = $1 AND u.status = 'PLACED' AND NOT EXISTS (SELECT 1 FROM unplaced_memberships o
                    WHERE o.account_id = u.account_id AND o.status IN ('WAITING', 'MIT_FRIEND'))`,
          [row.unplaced_id, row.unplaced_status ?? 'WAITING']);
      }
      const codeRequests = (await client.query<{ id: string; code_id: string; change_request_id: string | null }>(
        `UPDATE family_code_join_requests SET status = 'WAITING', placed_person_id = NULL, placed_by_other_place = FALSE,
          decided_by = NULL, decided_at = NULL, decision_reason = NULL, undo_until = NULL, ended_at = NULL,
          first_approval_by = NULL, first_approval_at = NULL, first_approval_key = NULL, first_approval_target_person_id = NULL, first_approval_relative_person_id = NULL, first_approval_details = NULL, updated_at = CURRENT_TIMESTAMP
          WHERE claim_id = $1 AND status = 'APPROVED' RETURNING id, code_id, change_request_id`, [row.claim_id],
      )).rows;
      for (const request of codeRequests) {
        // Approval closes this use; undo restores the same waiting request's entry.
        // Revoked/expired codes still fail the live-code checks.
        await client.query(
          'UPDATE family_code_uses SET ended_at = NULL, account_person_id = NULL WHERE code_id = $1 AND account_id = $2',
          [request.code_id, row.account_id]);
        if (request.change_request_id) await client.query(
          "UPDATE genealogy_change_requests SET status = 'REJECTED', review_notes = 'Placement undone', updated_at = NOW() WHERE id = $1",
          [request.change_request_id]);
        await endSessions(client, row.account_id);
        await this.audit.recordAuditIntent({
          action: 'FAMILY_CODE_JOIN_UNDONE', entityType: 'FAMILY_CODE_JOIN', entityId: request.id, actorId: actor.id,
          actorRole: 'ADMIN', oldValue: { status: 'APPROVED' }, newValue: { status: 'WAITING', recipientIds: [row.account_id] },
        }, client);
      }
      await client.query('UPDATE sole_admin_decisions SET undone_at = CURRENT_TIMESTAMP, undone_by = $2 WHERE id = $1', [id, actor.id]);
      await this.audit.recordAuditIntent({
        action: 'SOLE_ADMIN_DECISION_UNDONE', entityType: 'PROFILE_CLAIM', entityId: row.claim_id, actorId: actor.id,
        actorRole: 'MEMBER', oldValue: { status: 'APPROVED' }, newValue: { status: 'SUPERSEDED', targetPersonId: row.person_id },
      }, client);
      return { id, undone: true as const };
    });
  }

  /**
   * Of the records this decision made, those nothing else was attached to since, the farthest first. It stops at the
   * first one in use: the records before it are how that one hangs in the tree.
   */
  private async untouched(client: PoolClient, row: DecisionRow): Promise<string[]> {
    const free: string[] = [];
    for (const made of [...row.created_persons].reverse()) {
      const used = (await client.query(
        `SELECT 1 FROM persons p, (SELECT decided_at AS at FROM sole_admin_decisions WHERE id = $3) d WHERE p.id = $1 AND (
              p.version <> $2 OR p.is_archived
           OR EXISTS (SELECT 1 FROM parent_links l WHERE (l.parent_id = p.id OR l.child_id = p.id) AND l.created_at > d.at)
           OR EXISTS (SELECT 1 FROM spouse_links s WHERE (s.person_id = p.id OR s.spouse_id = p.id) AND s.created_at > d.at)
           OR EXISTS (SELECT 1 FROM genealogy_change_requests r WHERE r.created_at > d.at
                        AND (r.target_person_id = p.id OR r.proposed_changes::text LIKE '%' || p.id::text || '%'))
           OR EXISTS (SELECT 1 FROM profile_claims c WHERE c.target_person_id = p.id AND c.id <> $4)
           OR EXISTS (SELECT 1 FROM event_invitations e WHERE e.invited_person_id = p.id)
           OR EXISTS (SELECT 1 FROM person_memorials m WHERE m.person_id = p.id)
           OR EXISTS (SELECT 1 FROM person_guardians g WHERE g.minor_person_id = p.id)
           OR EXISTS (SELECT 1 FROM elder_question_answers a WHERE a.elder_person_id = p.id AND a.created_at > d.at
                        AND a.elder_user_id <> $5))`,
        [made.id, made.version, row.id, row.claim_id, row.account_id],
      )).rows.length;
      if (used) break;
      free.push(made.id);
    }
    return free;
  }

  private async removeMadeRecords(client: PoolClient, ids: string[], actorId: string): Promise<void> {
    for (const id of ids) {
      await client.query('DELETE FROM parent_links WHERE parent_id = $1 OR child_id = $1', [id]);
      await client.query('DELETE FROM spouse_links WHERE person_id = $1 OR spouse_id = $1', [id]);
      await client.query(
        `UPDATE persons SET is_archived = TRUE, archive_reason = 'sole_admin_decision_undone', updated_by = $2,
                version = version + 1, updated_at = NOW() WHERE id = $1 AND is_archived = FALSE`,
        [id, actorId],
      );
    }
    await endRequestsWithoutPlace(client, ids);
  }
}
