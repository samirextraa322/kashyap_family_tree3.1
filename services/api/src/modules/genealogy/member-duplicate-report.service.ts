import { BadRequestException, Injectable, ForbiddenException, NotFoundException } from '@nestjs/common';
import { ErrorCode, MemberDuplicateReportDto, MemberDuplicateReportResultDto, Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { highestRole, type AuthenticatedUser } from '../auth';
import { GenealogyService } from './genealogy.service';
import { viewerOf } from './viewer-of';

export const DUPLICATE_NOTE_MAX = 300;

/**
 * LEFT-70: "these two may be the same person". It only puts the pair in the duplicates queue an administrator
 * already reads. It never changes or merges a Person; what happens next is decided there, in the usual way.
 */
@Injectable()
export class MemberDuplicateReportService {
  constructor(
    private readonly db: DatabaseService,
    private readonly genealogy: GenealogyService,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async report(user: AuthenticatedUser, body: MemberDuplicateReportDto): Promise<MemberDuplicateReportResultDto> {
    allowedFields(body, ['personAId', 'personBId', 'note']);
    const ids = [uuid(body.personAId, 'person ID').toLowerCase(), uuid(body.personBId, 'person ID').toLowerCase()].sort();
    const note = body.note === undefined || body.note === null || (typeof body.note === 'string' && !body.note.trim())
      ? null : textField(body.note, 'Note', DUPLICATE_NOTE_MAX);
    // Before any record is looked at, so the answer says nothing about either id.
    if (!user.personId && !user.roles.some((r) => r !== Role.GUEST && r !== Role.REGISTERED_USER)) {
      throw new ForbiddenException({ errorCode: 'FAMILY_MEMBERSHIP_REQUIRED', message: 'Only family members can report this' });
    }
    // The same answer for hidden, archived, another family's and no such person (GenealogyService.personNotFound).
    const notFound = () => new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Person not found' });
    if (ids[0] === ids[1]) {
      throw new BadRequestException({ errorCode: 'SAME_PERSON', message: 'Choose two different people' });
    }

    return this.db.transaction(async (client) => {
      // Held until the pair is written, so neither record is merged, archived or hidden in between.
      const records = (await client.query<{ id: string; family_id: string; branch_id: string | null }>(
        `SELECT p.id, p.family_id, p.branch_id FROM persons p
          WHERE p.id = ANY($1::uuid[]) AND p.is_archived = FALSE AND ${inFamilySql('$2::uuid', 'p.family_id')}
          ORDER BY p.id FOR SHARE OF p`, [ids, user.id])).rows;
      if (records.length !== 2 || records[0].family_id !== records[1].family_id) throw notFound();
      const behind = new Set((await branchHidden(client, user.id)).persons);
      const viewer = viewerOf(user)!;
      for (const id of ids) {
        if (behind.has(id) || !(await this.genealogy.canSeeContactRecord(id, viewer, client))) throw notFound();
      }

      const signals = {
        nameSimilarity: 0, matchingNames: [], sameBranch: records[0].branch_id === records[1].branch_id,
        sharedParentsCount: 0, reasons: ['Reported by a family member'],
      };
      const added = (await client.query<{ id: string }>(
        `INSERT INTO duplicate_candidates
           (person_a_id, person_b_id, confidence_score, detection_signals, status, reported_by, reported_at, report_note)
         VALUES ($1, $2, 0, $3, 'DETECTED', $4, CURRENT_TIMESTAMP, $5)
         ON CONFLICT (person_a_id, person_b_id) DO NOTHING RETURNING id`,
        [ids[0], ids[1], JSON.stringify(signals), user.id, note])).rows[0];
      let candidateId = added?.id;
      if (!candidateId) {
        const held = (await client.query<{ id: string; status: string; reported_at: Date | null }>(
          `SELECT id, status, reported_at FROM duplicate_candidates
            WHERE person_a_id = $1 AND person_b_id = $2 FOR UPDATE`, ids)).rows[0];
        // An administrator's answer stands; a member's word does not open it again.
        if (!['DETECTED', 'UNDER_REVIEW'].includes(held.status)) return { outcome: 'ALREADY_CHECKED' };
        if (held.reported_at) return { outcome: 'ALREADY_WAITING' };
        // Found by the system before; now also a member's word.
        await client.query(
          `UPDATE duplicate_candidates SET reported_by = $2, reported_at = CURRENT_TIMESTAMP, report_note = $3 WHERE id = $1`,
          [held.id, user.id, note]);
        candidateId = held.id;
      }
      await this.audit.recordAuditIntent({
        actorId: user.id,
        actorRole: highestRole(user.roles, Role.VERIFIED_MEMBER),
        action: 'GENEALOGY_MEMBER_REPORT_DUPLICATE',
        entityType: 'duplicate_candidate',
        entityId: candidateId,
        newValue: { personAId: ids[0], personBId: ids[1] },
      }, client);
      return { outcome: 'SENT' };
    });
  }
}
