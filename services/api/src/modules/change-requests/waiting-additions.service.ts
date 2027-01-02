import { selectedContentFamilySql } from '../../common/family/request-place';
import { requestFamilySql } from '../../database/repositories/families';
import { notFormerCodeFamilySql } from '../../database/repositories/family-code-waiting';
import { BadRequestException, ConflictException, HttpException, Injectable, Logger, NotFoundException, Inject, forwardRef } from '@nestjs/common';
import type { PoolClient } from 'pg';
import {
  AdditionConfirmStatus, ConfirmAdditionsResultDto, ErrorCode, MyWaitingAdditionDto, SubmitChangeRequestDto,
} from '@kashyap/contracts';
import { memberNames } from '../../common/names/member-names';
import { allowedFields, isUuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { additionReviewers } from '../../database/repositories/addition-reviewers';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { LinkService } from '../genealogy';
import type { ChangeRequestRecord } from './change-requests.service';
import { FamilyAddService, OPEN_ADDITION_LIMIT, toProposal } from './family-add.service';
import { EXISTING_RELATIVE_KEYS, validateProposal } from './proposal-validation';

const NEW_PERSON_TYPES = ['ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'];
/** Everything not decided yet, so it still counts as waiting. */
const WAITING = ['PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'CONFLICT_DETECTED', 'ON_HOLD'];
const NAMED_RELATIVES = 3;

/**
 * FILL-TREE: a member's own additions while they wait. They are shown to the member who asked and to nobody
 * else, and another relative can be hung on one. Nothing here writes to the tree: that is only ever done by
 * a confirmation or an admin, with every check made then.
 */
@Injectable()
export class WaitingAdditionsService {
  private readonly logger = new Logger(WaitingAdditionsService.name);

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    @Inject(forwardRef(() => LinkService))
    private readonly links: LinkService,
    private readonly familyAdd: FamilyAddService,
  ) {}

  /** Keeps a relative of somebody who is still waiting. Nobody is asked until that first person is in the tree. */
  async addOnto(userId: string, dto: SubmitChangeRequestDto): Promise<ChangeRequestRecord> {
    const firstId = dto.waitsForRequestId;
    if (!isUuid(firstId) || dto.targetPersonId || dto.evidenceAssetIds?.length || !NEW_PERSON_TYPES.includes(dto.type)) {
      throw new BadRequestException('Choose one waiting person and how the new person is related');
    }
    // The first one stands in for the person the shape check asks for; the first is not a person yet.
    const changes = validateProposal(dto.type, firstId, dto.proposedChanges);
    if (EXISTING_RELATIVE_KEYS.some((key) => changes[key])) {
      throw new BadRequestException('Someone already in the family tree cannot be added to a waiting person');
    }
    const clientRequestId = dto.clientRequestId ? dto.clientRequestId.toLowerCase() : null;
    const replayExisting = async (client: PoolClient) => {
      if (!clientRequestId) return null;
      return (await client.query<ChangeRequestRecord>(
        `SELECT * FROM genealogy_change_requests r WHERE requester_user_id = $1 AND client_request_id = $2${selectedContentFamilySql(requestFamilySql('r'))}`,
        [userId, clientRequestId],
      )).rows[0] ?? null;
    };
    try {
      return await this.db.transaction(async (client) => {
        if (clientRequestId) await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [clientRequestId]);
        const replayed = await replayExisting(client);
        if (replayed) return replayed;
        return this.addOntoInside(client, userId, dto, changes, { firstId, clientRequestId });
      });
    } catch (error: unknown) {
      if (clientRequestId && (error as { code?: string })?.code === '23505') {
        const replayed = await this.db.transaction(replayExisting);
        if (replayed) return replayed;
      }
      throw error;
    }
  }

  /** The part of addOnto that stores it, in the caller's transaction, after the shape checks. */
  async addOntoInside(
    client: PoolClient,
    userId: string,
    dto: SubmitChangeRequestDto,
    changes: Record<string, unknown>,
    options: { firstId: string; clientRequestId: string | null; familySendingId?: string },
  ): Promise<ChangeRequestRecord> {
    const { firstId, clientRequestId } = options;
    if (changes.secondParentPersonId != null) throw new BadRequestException('The first parent must already be in the tree');
    await this.familyAdd.assertUnderLimit(client, userId);
    const first = await this.lockChain(client, firstId, userId);
    await this.familyAdd.assertNotWaiting(client, userId, dto.type, undefined, changes, first.id);
    const row = (await client.query<ChangeRequestRecord>(
      `INSERT INTO genealogy_change_requests (
         requester_user_id, request_type, status, base_version, version, proposed_changes, reason, resubmission_count, waits_for_id, client_request_id, family_sending_id
       ) VALUES ($1, $2, 'ON_HOLD', 0, 1, $3, $4, 0, $5, $6, $7) RETURNING *`,
      [userId, dto.type, JSON.stringify(changes), dto.reason, first.id, clientRequestId, options.familySendingId ?? null],
    )).rows[0];
    await client.query(
      `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
       VALUES ('CHANGE_REQUEST', $1, 'SUBMITTED', 'ON_HOLD', $2, 'Waits for another addition by the same member')`,
      [row.id, userId],
    );
    await this.audit.recordAuditIntent(
      {
        action: 'FAMILY_ADD_ON_HOLD', entityType: 'CHANGE_REQUEST', entityId: row.id, actorId: userId, actorRole: 'MEMBER',
        oldValue: null, newValue: { type: dto.type, waitsFor: first.id },
      },
      client,
    );
    return row;
  }

  /**
   * Locks what the new one hangs on, from the top down, the way a refusal closes them. A refusal in another
   * transaction is then seen here, or sees the new row; none is left waiting for nobody.
   */
  private async lockChain(client: PoolClient, firstId: string, userId: string): Promise<ChangeRequestRecord> {
    const chain = (await client.query<{ id: string }>(
      `WITH RECURSIVE up AS (
         SELECT id, waits_for_id, status, 0 AS depth FROM genealogy_change_requests r WHERE id = $1 AND requester_user_id = $2${selectedContentFamilySql(requestFamilySql('r'))}
         UNION ALL
         SELECT r.id, r.waits_for_id, r.status, up.depth + 1 FROM genealogy_change_requests r
           JOIN up ON r.id = up.waits_for_id AND up.status = 'ON_HOLD' AND up.depth < ${OPEN_ADDITION_LIMIT})
       SELECT id FROM up ORDER BY depth DESC`,
      [firstId, userId],
    )).rows;
    let first: ChangeRequestRecord | undefined;
    for (const { id } of chain) {
      first = (await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR SHARE', [id])).rows[0];
    }
    // Somebody else's addition is answered like one that does not exist.
    if (!first || !NEW_PERSON_TYPES.includes(first.request_type)) {
      throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'Waiting person not found' });
    }
    if (first.status === 'APPROVED') {
      throw new ConflictException({
        errorCode: 'WAITING_PERSON_ADDED', message: 'That person is in the family tree now. Add the relative there.',
      });
    }
    if (!WAITING.includes(first.status)) {
      throw new ConflictException({ errorCode: 'WAITING_PERSON_CLOSED', message: 'That person is not waiting any more.' });
    }
    return first;
  }

  /** The caller's own additions that are not in the tree yet. There is no way to ask for anybody else's. */
  async mine(userId: string): Promise<MyWaitingAdditionDto[]> {
    return this.db.transaction(async (client) => {
      const rows = (await client.query<ChangeRequestRecord>(
        `SELECT r.* FROM genealogy_change_requests r
          WHERE requester_user_id = $1${selectedContentFamilySql(requestFamilySql('r'))} AND ${notFormerCodeFamilySql('$1::uuid', requestFamilySql('r'))} AND request_type = ANY($2::text[]) AND status = ANY($3::text[])
          ORDER BY created_at, id LIMIT 100`,
        [userId, NEW_PERSON_TYPES, WAITING],
      )).rows.filter((row) => !EXISTING_RELATIVE_KEYS.some((key) => row.proposed_changes?.[key]));
      const targets = [...new Set(rows.map((row) => row.target_person_id).filter((id): id is string => !!id))];
      const seen = await this.links.visiblePeople(client, userId, targets);
      const askable = new Map<string, MyWaitingAdditionDto['canConfirm']>();
      const items: MyWaitingAdditionDto[] = [];
      for (const row of rows) {
        const changes = row.proposed_changes ?? {};
        const held = row.status === 'ON_HOLD';
        const relative = !held && row.status === 'PENDING' && row.relative_state === 'OPEN' &&
          new Date(row.relative_expires_at ?? 0) > new Date();
        let canConfirm: MyWaitingAdditionDto['canConfirm'] = [];
        if (relative) {
          // The same relatives can confirm everyone added in the same way to the same person.
          const key = `${row.request_type === 'ADD_PARENT'}:${row.target_person_id}`;
          canConfirm = askable.get(key) ?? await this.familyAdd.visibleConfirmers(client, toProposal(row), NAMED_RELATIVES);
          askable.set(key, canConfirm);
        }
        // Sent before relatives could say yes, or never sent to one: the same rule as for a new one.
        const canAsk = !held && row.status === 'PENDING' && !row.relative_state
          ? await this.familyAdd.visibleNames(client, await this.familyAdd.couldAsk(client, toProposal(row)), userId, NAMED_RELATIVES)
          : [];
        const reminded = canConfirm.length || canAsk.length ? await this.familyAdd.remindAfter(client, row.id) : new Map<string, string>();
        const withRemind = (list: MyWaitingAdditionDto['canConfirm']) => list.map((who) =>
          reminded.has(who.personId) ? { ...who, remindAfter: reminded.get(who.personId) } : who);
        items.push({
          id: row.id,
          type: row.request_type,
          personId: row.target_person_id && seen.has(row.target_person_id) ? row.target_person_id : null,
          waitsForRequestId: held ? row.waits_for_id ?? null : null,
          name: {
            ...(changes.primaryNameNepali ? { ne: changes.primaryNameNepali } : {}),
            ...(changes.primaryNameEnglish ? { en: changes.primaryNameEnglish } : {}),
          },
          gender: changes.gender ?? 'UNKNOWN',
          livingStatus: changes.livingStatus ?? 'UNKNOWN',
          waitingFor: held ? 'FIRST' : relative ? 'RELATIVE' : 'ADMIN',
          // After "Not right": say so, and name who decides now. Never who said it.
          ...(row.status === 'PENDING' && row.relative_state === 'OBJECTED'
            ? { saidNotRight: true, admins: await this.admins(client, row.id, userId) }
            : {}),
          canConfirm: withRemind(canConfirm),
          ...(canAsk.length ? { canAsk: withRemind(canAsk) } : {}),
        });
      }
      return items;
    });
  }

  /** The family admins who can decide it now, those of them whose name the sender may see. */
  private async admins(client: PoolClient, requestId: string, userId: string) {
    const accounts = await additionReviewers(client, requestId);
    const names = await memberNames(this.db, accounts, userId, client);
    return [...names.values()].slice(0, NAMED_RELATIVES).map((name) => ({
      name: { ...(name.nepali ? { ne: name.nepali } : {}), ...(name.english ? { en: name.english } : {}) },
    }));
  }

  /** One yes for several additions. Each is its own confirmation with all its checks, kept even if the next one fails. */
  async confirmMany(userId: string, body: unknown): Promise<ConfirmAdditionsResultDto> {
    allowedFields(body, ['ids']);
    const ids = (body as { ids?: unknown }).ids;
    if (!Array.isArray(ids) || !ids.length || ids.length > OPEN_ADDITION_LIMIT || !ids.every((id) => isUuid(id))) {
      throw new BadRequestException(`Choose 1 to ${OPEN_ADDITION_LIMIT} additions`);
    }
    const results: ConfirmAdditionsResultDto['results'] = [];
    for (const id of new Set(ids.map((value: string) => value.toLowerCase()))) {
      results.push({ id, status: await this.confirmOne(id, userId) });
    }
    return { results };
  }

  private async confirmOne(id: string, userId: string): Promise<AdditionConfirmStatus> {
    try {
      return (await this.familyAdd.confirm(id, userId)).status;
    } catch (error) {
      // Not theirs to confirm, unknown, taken back or already refused: all one answer, as for a single one.
      if (error instanceof NotFoundException) return 'NOT_WAITING';
      this.logger.warn(`One of several additions was not confirmed (${error instanceof HttpException ? error.getStatus() : 'error'})`);
      return 'FAILED';
    }
  }
}
