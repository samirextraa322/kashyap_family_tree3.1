import { accountPersonSql } from '../../common/family/request-place';
import { BadRequestException, ForbiddenException, HttpException, Injectable } from '@nestjs/common';
import { createHash } from 'crypto';
import type { PoolClient } from 'pg';
import {
  ChangeRequestStatus, ChangeRequestType, FAMILY_SENDING_LIMIT, FamilyApprovalResultDto, FamilySendingPersonDto,
  FamilySendingResultDto, SubmitChangeRequestDto,
} from '@kashyap/contracts';
import { allowedFields, isUuid, uuid } from '../../common/validation/request-fields';
import type { AuthenticatedUser } from '../auth';
import { DatabaseService } from '../../database/database.service';
import { ChangeRequestsService, type ChangeRequestRecord } from './change-requests.service';
import { FamilyAddService } from './family-add.service';
import { validateProposal } from './proposal-validation';
import { WaitingAdditionsService } from './waiting-additions.service';

/**
 * FAMILY-TONIGHT: the close family in one sending. It adds no way into the tree. Each person is stored by the
 * same code as a single addition (submitInside, addOntoInside, reviewInside); this only keeps the order and
 * makes the sending one transaction.
 */

type ResultRow = FamilySendingResultDto['people'][number];
type Changes = Record<string, unknown>;

const TYPES = {
  PARENT: ChangeRequestType.ADD_PARENT,
  SPOUSE: ChangeRequestType.ADD_SPOUSE,
  CHILD: ChangeRequestType.ADD_CHILD,
} as const;
const EXISTING_KEY = { PARENT: 'parentPersonId', SPOUSE: 'spousePersonId' } as const;
const FACTS = [
  'primaryNameNepali', 'primaryNameEnglish', 'gender', 'livingStatus', 'birthDateBs', 'birthYearBs', 'birthDateAd', 'secondParentPersonId',
] as const;
const ROW_FIELDS = ['key', 'relation', 'of', 'existingPersonId', 'notTheSame', ...FACTS];
/** Stands for "the person this hangs on" while only the shape of a row is checked. */
const SOMEBODY = '00000000-0000-4000-8000-000000000000';
/** Read by an admin, in English like the portal. */
const REASON = 'Added with close family.';
const SAID_DIFFERENT = ' The sender saw a similar person and says this is somebody else.';

/** The same row of the same sending always gets the same number, so a second sending finds the first. */
function rowRequestId(sendingId: string, key: string): string {
  const hex = createHash('sha256').update(`${sendingId}:${key}`).digest('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

/** The same refusal, saying which row of the page it is about. */
function atRow(key: string, error: unknown): unknown {
  if (!(error instanceof HttpException)) return error;
  const body = error.getResponse();
  return new HttpException(
    { ...(typeof body === 'object' ? body : { message: body }), rowKey: key }, error.getStatus(),
  );
}

interface Row {
  input: FamilySendingPersonDto;
  type: ChangeRequestType;
  changes: Changes;
}

/** Shape checks for every row before anything is stored; the rows come back parents first. */
function readRows(people: unknown): Row[] {
  if (!Array.isArray(people) || !people.length) throw new BadRequestException('Write at least one person');
  if (people.length > FAMILY_SENDING_LIMIT) {
    throw new BadRequestException({
      errorCode: 'FAMILY_SENDING_TOO_MANY', message: `At most ${FAMILY_SENDING_LIMIT} people can be sent at once`,
    });
  }
  const keys = new Set<string>();
  const written = new Set<string>();
  const rows = people.map((value: unknown) => {
    allowedFields(value, ROW_FIELDS);
    const input = value as FamilySendingPersonDto;
    if (typeof input.key !== 'string' || !/^[\w-]{1,40}$/.test(input.key) || keys.has(input.key)) {
      throw new BadRequestException('Each row needs its own key');
    }
    keys.add(input.key);
    try {
      return readRow(input, written);
    } catch (error) {
      throw atRow(input.key, error);
    }
  });
  const byKey = new Map(rows.map((row) => [row.input.key, row]));
  for (const { input } of rows) {
    const first = input.of?.key === undefined ? undefined : byKey.get(input.of.key);
    if (input.of?.key !== undefined && (!first || first.input.relation !== 'PARENT' || first.input.of)) {
      throw atRow(input.key, new BadRequestException({
        errorCode: 'FAMILY_SENDING_PARENT_FIRST', message: 'Write the parent first, then their parent',
      }));
    }
  }
  return [...rows.filter((row) => row.input.of?.key === undefined), ...rows.filter((row) => row.input.of?.key !== undefined)];
}

function readRow(input: FamilySendingPersonDto, written: Set<string>): Row {
  if (!Object.prototype.hasOwnProperty.call(TYPES, input.relation)) throw new BadRequestException('Unknown relation');
  const type = TYPES[input.relation];
  if (input.of !== undefined) {
    allowedFields(input.of, ['key', 'personId', 'requestId']);
    const given = Object.values(input.of);
    if (input.relation !== 'PARENT' || given.length !== 1 ||
        (input.of.key === undefined && !isUuid(input.of.personId ?? input.of.requestId))) {
      throw new BadRequestException('Only a parent can be added above somebody else');
    }
  }
  const facts: Changes = {};
  for (const key of FACTS) {
    let value: unknown = input[key];
    if (typeof value === 'string') value = value.trim().replace(/\s+/g, ' ');
    if (value !== undefined && value !== null && value !== '') facts[key] = value;
  }
  let changes = facts;
  if (input.existingPersonId !== undefined) {
    // As on the single form: a child who is already there is not put under somebody over their head,
    // and nobody who already exists can hang on a waiting person.
    if (input.relation === 'CHILD' || input.of?.key !== undefined || input.of?.requestId !== undefined ||
        Object.keys(facts).length) {
      throw new BadRequestException('Someone already in the family tree cannot be chosen here');
    }
    changes = { [EXISTING_KEY[input.relation as 'PARENT' | 'SPOUSE']]: input.existingPersonId };
  }
  validateProposal(type, SOMEBODY, changes);
  if (input.existingPersonId === undefined) {
    const same = JSON.stringify([type, input.of ?? null,
      String(changes.primaryNameNepali ?? '').toLowerCase(), String(changes.primaryNameEnglish ?? '').toLowerCase()]);
    if (written.has(same)) {
      throw new BadRequestException({ errorCode: 'FAMILY_SENDING_SAME_TWICE', message: 'The same name is written twice' });
    }
    written.add(same);
  }
  return { input, type, changes };
}

@Injectable()
export class FamilySendingService {
  constructor(
    private readonly db: DatabaseService,
    private readonly requests: ChangeRequestsService,
    private readonly waiting: WaitingAdditionsService,
    private readonly familyAdd: FamilyAddService,
  ) {}

  /** All or nothing for wrong input. A possible duplicate, or a row already sent, stops only that row. */
  async send(userId: string, body: unknown): Promise<FamilySendingResultDto> {
    allowedFields(body, ['sendingId', 'people']);
    const sendingId = uuid((body as { sendingId?: unknown }).sendingId, 'sendingId').toLowerCase();
    const rows = readRows((body as { people?: unknown }).people);

    return this.db.transaction(async (client) => {
      // A founder who is alone adds to the tree at once. The tree is then held before the member's own lock, in
      // the order a single addition takes them.
      if (await this.familyAdd.foundingAlone(client, userId)) {
        await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      }
      // Before anything is read, so the same sending arriving twice at once waits and then finds itself.
      await this.familyAdd.lockRequester(client, userId);
      const account = (await client.query(`SELECT ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account WHERE id = $1`, [userId])).rows[0];
      if (!account?.person_id) {
        throw new ForbiddenException({
          errorCode: 'REQUESTER_NOT_LINKED', message: 'Join the family tree before adding a relative',
        });
      }
      const done = new Map<string, ResultRow>();
      for (const row of rows) {
        try {
          done.set(row.input.key, await this.sendOne(client, userId, account.person_id, sendingId, row, done));
        } catch (error) {
          throw atRow(row.input.key, error);
        }
      }
      return { sendingId, people: [...done.values()] };
    });
  }

  private async sendOne(
    client: PoolClient, userId: string, ownPersonId: string, sendingId: string, row: Row, done: Map<string, ResultRow>,
  ): Promise<ResultRow> {
    const { input, type, changes } = row;
    const key = input.key;
    const clientRequestId = rowRequestId(sendingId, key);
    const sent = (await client.query<ChangeRequestRecord>(
      'SELECT * FROM genealogy_change_requests WHERE requester_user_id = $1 AND client_request_id = $2',
      [userId, clientRequestId],
    )).rows[0];
    if (sent) {
      // A row changed after an answer that never arrived: say it went as it was, not as it reads now.
      const same = (['primaryNameNepali', 'primaryNameEnglish'] as const)
        .every((field) => (sent.proposed_changes?.[field] ?? '') === (changes[field] ?? ''));
      return { key, status: same ? 'SENT' : 'ALREADY_WAITING', requestId: sent.id, ...storedRoute(sent) };
    }

    let waitsFor = input.of?.requestId;
    if (input.of?.key !== undefined) {
      waitsFor = done.get(input.of.key)?.requestId;
      if (!waitsFor) return { key, status: 'NEEDS_PARENT' };
    }
    const target = waitsFor ? undefined : input.of?.personId ?? ownPersonId;

    if (input.existingPersonId) {
      // Choosing somebody is only for people the member can see; anybody else is answered like nobody.
      if (!(await this.familyAdd.canSee(client, userId, input.existingPersonId))) {
        throw new BadRequestException({ errorCode: 'PERSON_NOT_FOUND', message: 'That person was not found' });
      }
    } else {
      const waiting = await this.familyAdd.findWaiting(client, userId, type, target, changes, waitsFor);
      if (waiting) return { key, status: 'ALREADY_WAITING', requestId: waiting };
      if (!input.notTheSame) {
        const candidates = await this.candidates(client, userId, type, target, ownPersonId, changes);
        if (candidates.length) return { key, status: 'DUPLICATE', candidates };
      }
    }

    const dto: SubmitChangeRequestDto = {
      type,
      targetPersonId: target,
      waitsForRequestId: waitsFor,
      proposedChanges: changes,
      reason: input.notTheSame ? REASON + SAID_DIFFERENT : REASON,
    };
    if (waitsFor) {
      try {
        const held = await this.waiting.addOntoInside(client, userId, dto, changes,
          { firstId: waitsFor, clientRequestId, familySendingId: sendingId });
        return { key, status: 'SENT', requestId: held.id, confirmation: 'FIRST' };
      } catch (error) {
        // The parent of an earlier sending was decided meanwhile. Only this row is left out.
        if (input.of?.key !== undefined && error instanceof HttpException && error.getStatus() === 409 &&
            /^WAITING_PERSON_/.test(String((error.getResponse() as { errorCode?: string }).errorCode))) {
          return { key, status: 'NEEDS_PARENT' };
        }
        throw error;
      }
    }
    const made = await this.requests.submitInside(client, userId, dto, changes,
      { clientRequestId, familySendingId: sendingId });
    return {
      key,
      status: 'SENT',
      requestId: made.id,
      confirmation: made.confirmation,
      ...(made.confirmationReason ? { confirmationReason: made.confirmationReason } : {}),
      // A founder who is alone: it is in the tree already, and nobody is waited for.
      ...(made.status === ChangeRequestStatus.APPROVED ? { added: true } : {}),
    };
  }

  private async candidates(
    client: PoolClient, userId: string, type: string, target: string | undefined, ownPersonId: string, changes: Changes,
  ): Promise<NonNullable<ResultRow['candidates']>> {
    const similar = (await this.familyAdd.visibleSimilar(client, {
      id: SOMEBODY, type, requesterUserId: userId, targetPersonId: target ?? null, changes,
    })).filter((id) => id !== ownPersonId).slice(0, 3);
    const found = [];
    for (const personId of similar) {
      // A living person's year of birth follows their own privacy choice, which is not asked here: leave it out.
      const born = (await client.query<{ birth_year_bs: number | null }>(
        "SELECT birth_year_bs FROM persons WHERE id = $1 AND living_status = 'DECEASED'", [personId])).rows[0];
      found.push({ personId, name: await this.familyAdd.names(client, personId), birthYearBs: born?.birth_year_bs ?? null });
    }
    return found;
  }

  /**
   * Approves every listed request of one sending, or none. Each one is the ordinary review by this admin, so
   * whatever stops a single approval stops the lot. A dry run does the same and takes it all back.
   */
  async approveAll(reviewer: AuthenticatedUser, body: unknown): Promise<FamilyApprovalResultDto> {
    allowedFields(body, ['requesterUserId', 'sendingId', 'ids', 'dryRun', 'reviewNotes']);
    const { requesterUserId, sendingId, ids, dryRun, reviewNotes } = body as Record<string, unknown>;
    if (!isUuid(requesterUserId) || !isUuid(sendingId) || !Array.isArray(ids) || !ids.length ||
        ids.length > FAMILY_SENDING_LIMIT || !ids.every((id) => isUuid(id)) || new Set(ids).size !== ids.length ||
        (reviewNotes !== undefined && typeof reviewNotes !== 'string')) {
      throw new BadRequestException('Choose the requests of one family sending');
    }
    const takeBack = new Error('take it all back');
    const requests: FamilyApprovalResultDto['requests'] = [];
    try {
      await this.db.transaction(async (client) => {
        // The same first lock as a single review, taken before any row.
        await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
        const own = await client.query(
          `SELECT id FROM genealogy_change_requests
            WHERE id = ANY($1::uuid[]) AND requester_user_id = $2 AND family_sending_id = $3 AND request_type LIKE 'ADD%'
            ORDER BY array_position($1::uuid[], id)`,
          [ids, requesterUserId, sendingId],
        );
        if (own.rowCount !== ids.length) throw new BadRequestException('Choose the requests of one family sending');
        for (const { id } of own.rows as { id: string }[]) {
          requests.push(await this.approveOne(client, id, reviewer, String(reviewNotes ?? '')));
        }
        if (dryRun || requests.some((item) => !item.approvable)) throw takeBack;
      });
    } catch (error) {
      if (error !== takeBack) throw error;
      return { approved: false, approvable: requests.every((item) => item.approvable), requests };
    }
    return { approved: true, approvable: true, requests };
  }

  private async approveOne(client: PoolClient, id: string, reviewer: AuthenticatedUser, reviewNotes: string) {
    await client.query('SAVEPOINT family_approval');
    let reason: string | undefined;
    try {
      const outcome = await this.requests.reviewInside(client, id, reviewer, {
        status: ChangeRequestStatus.APPROVED, reviewNotes,
      });
      if (outcome.status === 'CONFLICT_DETECTED') reason = 'The person changed after this was sent. Open it by itself.';
    } catch (error) {
      if (!(error instanceof HttpException)) throw error;
      reason = error.message;
    }
    await client.query(`${reason ? 'ROLLBACK TO' : 'RELEASE'} SAVEPOINT family_approval`);
    return { id, approvable: !reason, ...(reason ? { reason } : {}) };
  }
}

/** What a request that was stored earlier is waiting for now, as the single route would say it. */
function storedRoute(row: ChangeRequestRecord): Pick<ResultRow, 'confirmation' | 'added'> {
  if (row.status === ChangeRequestStatus.APPROVED) return { added: true };
  if (row.status === ChangeRequestStatus.ON_HOLD) return { confirmation: 'FIRST' };
  if (row.status !== ChangeRequestStatus.PENDING) return {};
  const open = row.relative_state === 'OPEN' && new Date(row.relative_expires_at ?? 0) > new Date();
  return { confirmation: open ? 'RELATIVE' : 'ADMIN' };
}
