import { BadRequestException, ConflictException, ForbiddenException, HttpException, HttpStatus, Inject, Injectable, NotFoundException, Optional } from '@nestjs/common';
import { createHash, randomBytes, randomInt, randomUUID } from 'crypto';
import type { PoolClient } from 'pg';
import {
  AnalyticsEventName, AuthSessionDto, QrJoinAccountDto, QrJoinCodeDto, QrJoinFinishDto, QrJoinPreviewDto, QrJoinRequestDto, QrJoinStatusDto, Role,
} from '@kashyap/contracts';
import { isProtectedOrUnder } from '../../common/privacy/known-minor';
import { familySqlScopeEnabled, setRequestPlace } from '../../common/family/request-place';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import type { ClaimRecord } from '../../database/repositories/claim.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { UserAccountRecord, UserRepository } from '../../database/repositories/user.repository';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { AnalyticsService } from '../analytics';
import { AuthenticatedUser, member, SessionIssuer } from '../auth';
import { nptDayWindow, tellCloseFamily } from '../genealogy';
import { MinorPolicyService, minorNotAllowed } from '../profile';
import { ClaimsService } from './claims.service';
import {
  assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, identityTransaction, JoiningAccount, JoiningPerson,
  lockAccountAndPerson,
} from './person-join';
import {
  QR_CODE_SECONDS, QR_CODES_PER_INVITER_PER_DAY, QR_CODES_PER_PERSON_PER_DAY, QR_JOINS_PER_INVITER_PER_DAY, QR_MINIMUM_AGE, QR_UNDO_SECONDS,
} from './qr-join.policy';
import { maskedContact, TOKEN_PATTERN } from './relative-invitations.policy';
import { RelativeInvitationsService } from './relative-invitations.service';

interface CodeRow {
  id: string;
  target_person_id: string;
  inviter_user_id: string;
  inviter_person_id: string;
  inviter_session_id: string;
  status: 'OPEN' | 'WAITING' | 'MATCHED' | 'USED' | 'CANCELLED' | 'REPLACED' | 'REFUSED' | 'UNDONE';
  expired: boolean;
  seconds_left: number;
  match_number: string | null;
  requested_by: string | null;
  of_age: boolean;
  used_by: string | null;
  new_account: boolean;
  claim_id: string | null;
  seconds_since_used: number | null;
}

export interface QrSignInFrom {
  ip: string;
  userAgent: string;
}

/** The database's clock alone says when a code is over. */
const CODE = `SELECT *, expires_at <= CURRENT_TIMESTAMP AS expired,
  GREATEST(0, FLOOR(EXTRACT(EPOCH FROM expires_at - CURRENT_TIMESTAMP)))::int AS seconds_left,
  EXTRACT(EPOCH FROM CURRENT_TIMESTAMP - used_at)::float8 AS seconds_since_used FROM qr_join_codes`;

const hash = (token: string) => createHash('sha256').update(token).digest('hex');

/** One answer for a code that is unknown, used, over, taken back or no longer allowed. It says nothing about which. */
const unavailable = () => new NotFoundException({ errorCode: 'QR_CODE_UNAVAILABLE', message: 'This code does not work any more. Ask your relative to show a new one.' });
const conflict = (errorCode: string, message: string) => new ConflictException({ errorCode, message });
const tooMany = () => new HttpException({ statusCode: HttpStatus.TOO_MANY_REQUESTS, errorCode: 'QR_CODE_DAILY_LIMIT', message: 'Too many codes today. Try again tomorrow.' }, HttpStatus.TOO_MANY_REQUESTS);

/**
 * QR-JOIN: the person sitting next to a close relative scans that relative's phone. A scan only asks: both
 * phones show the same four digits, and the inviter says "yes, it matches" before an account, a join or a sign-in
 * exists. So a photo of the code, used from somewhere else, shows a number nobody in the room has. Who may invite
 * whom, and the join itself, are the invitation's own rules, asked again at the scan, at the yes and at the join.
 *
 * There is deliberately no way to show a code for somebody who has already joined: a new phone signed in that
 * way would hand one member's messages to whoever holds the other phone.
 */
@Injectable()
export class QrJoinService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    private readonly graph: GenealogyLinkRepository,
    private readonly invitations: RelativeInvitationsService,
    private readonly claims: ClaimsService,
    private readonly sessions: SessionIssuer,
    private readonly minorPolicy: MinorPolicyService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
    @Optional() private readonly analytics?: AnalyticsService,
  ) {}

  /** A new code for one close relative who may be invited today. An older one on this member's screen ends. */
  async show(actor: AuthenticatedUser, body: unknown): Promise<QrJoinCodeDto> {
    member(actor);
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'Person').toLowerCase();
    const token = randomBytes(32).toString('base64url');
    const id = await identityTransaction(this.db, async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('qr-join:' || $1, 0))", [actor.id]);
      const { inviterPersonId } = await this.invitations.assertMayInvite(tx, actor.id, personId);
      const person = await this.lockPerson(tx, personId);
      if (person?.is_claimed || person?.claimed_user_id) throw conflict('RELATIVE_INVITE_ALREADY_JOINED', 'This person has already joined');
      if (!person || !this.mayJoinByCode(person) || (await this.invitations.hasOpenClaim(tx, personId))) {
        throw conflict('RELATIVE_INVITE_NOT_POSSIBLE', 'This person cannot be invited now. Ask an administrator.');
      }
      const { start } = nptDayWindow();
      const today = (await tx.query<{ mine: number; theirs: number }>(
        `SELECT count(*) FILTER (WHERE inviter_user_id = $1)::int AS mine, count(*) FILTER (WHERE target_person_id = $2)::int AS theirs
           FROM qr_join_codes WHERE created_at >= $3 AND (inviter_user_id = $1 OR target_person_id = $2)`, [actor.id, personId, start])).rows[0];
      if (today.mine >= QR_CODES_PER_INVITER_PER_DAY || today.theirs >= QR_CODES_PER_PERSON_PER_DAY) throw tooMany();
      await tx.query("UPDATE qr_join_codes SET status = 'REPLACED' WHERE inviter_user_id = $1 AND status IN ('OPEN', 'WAITING', 'MATCHED')", [actor.id]);
      const row = (await tx.query<{ id: string }>(
        `INSERT INTO qr_join_codes (target_person_id, inviter_user_id, inviter_person_id, inviter_session_id, token_hash, expires_at)
         VALUES ($1, $2, $3, $4, $5, CURRENT_TIMESTAMP + make_interval(secs => $6)) RETURNING id`,
        [personId, actor.id, inviterPersonId, actor.sessionId, hash(token), QR_CODE_SECONDS])).rows[0];
      await this.audit.recordAuditIntent({ action: 'QR_JOIN_SHOWN', entityType: 'QR_JOIN_CODE', entityId: row.id, actorId: actor.id,
        newValue: { personId } }, tx);
      return row.id;
    });
    // The app's own scheme, the secret after '#'. No web address, and nothing the phone opens from elsewhere.
    return { id, link: `kashyapfamily://qr#${token}`, expiresInSeconds: QR_CODE_SECONDS };
  }

  /** What the inviter's phone shows while the code is on screen. */
  async status(actor: AuthenticatedUser, codeId: string): Promise<QrJoinStatusDto> {
    return this.statusOf(await this.own(this.db, uuid(codeId, 'code'), actor.id));
  }

  private async statusOf(row: CodeRow): Promise<QrJoinStatusDto> {
    if (row.status === 'UNDONE' || row.status === 'REFUSED') return { status: row.status };
    if (row.status === 'CANCELLED' || row.status === 'REPLACED') return { status: 'CLOSED' };
    if (row.status === 'USED') {
      return { status: 'JOINED', joined: { account: row.new_account ? null : await this.account(row.used_by!),
        undoSecondsLeft: Math.max(0, Math.floor(QR_UNDO_SECONDS - (row.seconds_since_used ?? 0))) } };
    }
    if (row.expired) return { status: 'EXPIRED' };
    if (row.status !== 'WAITING') return { status: row.status };
    return { status: 'WAITING', waiting: { matchNumber: row.match_number!, secondsLeft: row.seconds_left,
      account: row.requested_by ? await this.account(row.requested_by) : null } };
  }

  private async account(accountId: string): Promise<QrJoinAccountDto> {
    const found = (await this.db.query<{ name: string | null; email: string | null; phone: string | null }>(
      `SELECT NULLIF(BTRIM(a.unlinked_profile->'personalProfile'->>'fullName'), '') AS name, a.phone_number AS phone,
              (SELECT e.email FROM account_email_identities e WHERE e.user_id = a.id LIMIT 1) AS email
         FROM user_accounts a WHERE a.id = $1`, [accountId])).rows[0];
    return { name: found?.name ?? null, contact: maskedContact(found?.email, found?.phone) };
  }

  /**
   * The inviter looked at both phones. Yes: the phone that asked, and no other, may now join. No: it is over,
   * and nothing was made. The number is sent back, so a yes can only be for what was on this screen.
   */
  async answer(actor: AuthenticatedUser, codeId: string, body: unknown): Promise<QrJoinStatusDto> {
    member(actor);
    const id = uuid(codeId, 'code');
    allowedFields(body, ['matches', 'matchNumber']);
    const { matches, matchNumber } = body as { matches?: unknown; matchNumber?: unknown };
    if (typeof matches !== 'boolean' || typeof matchNumber !== 'string') throw new BadRequestException('Say whether the numbers match');
    const row = await identityTransaction(this.db, async (tx) => {
      // The tree before any row, as every change of the tree takes them.
      if (matches) await this.graph.acquireGraphMutationLock(tx);
      const seen = await this.own(tx, id, actor.id, true);
      if (seen.status !== 'WAITING' || seen.expired) return seen;
      if (seen.match_number !== matchNumber) throw conflict('QR_JOIN_CHANGED', 'The number has changed. Look at both phones again.');
      if (matches) {
        const person = (await tx.query<JoiningPerson>('SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1', [seen.target_person_id])).rows[0];
        try {
          await this.assertStillAllowed(tx, seen, person);
        } catch (error) {
          if (error instanceof NotFoundException || error instanceof ForbiddenException) throw conflict('RELATIVE_INVITE_NOT_POSSIBLE', 'This person cannot be invited now. Ask an administrator.');
          throw error;
        }
      }
      await tx.query("UPDATE qr_join_codes SET status = $2, matched_at = CASE WHEN $2 = 'MATCHED' THEN CURRENT_TIMESTAMP END WHERE id = $1", [id, matches ? 'MATCHED' : 'REFUSED']);
      await this.audit.recordAuditIntent({ action: matches ? 'QR_JOIN_MATCHED' : 'QR_JOIN_REFUSED', entityType: 'QR_JOIN_CODE', entityId: id, actorId: actor.id }, tx);
      return this.own(tx, id, actor.id);
    });
    return this.statusOf(row);
  }

  /**
   * The page was left. Says what is true now: a code already used stays used, and one the inviter said yes to
   * goes on, so the phone in the room still gets in.
   */
  async cancel(actor: AuthenticatedUser, codeId: string): Promise<QrJoinStatusDto> {
    const id = uuid(codeId, 'code');
    const row = await identityTransaction(this.db, async (tx) => {
      await this.own(tx, id, actor.id, true);
      await tx.query("UPDATE qr_join_codes SET status = 'CANCELLED' WHERE id = $1 AND status IN ('OPEN', 'WAITING')", [id]);
      return this.own(tx, id, actor.id);
    });
    return this.statusOf(row);
  }

  /** "This is wrong, undo": the inviter's own, for a few minutes, and it ends the sign-in the code made. */
  async undo(actor: AuthenticatedUser, codeId: string): Promise<{ undone: true }> {
    const id = uuid(codeId, 'code');
    return identityTransaction(this.db, async (tx) => {
      const seen = await this.own(tx, id, actor.id);
      if (!seen.claim_id) throw conflict('QR_JOIN_NOT_JOINED', 'Nobody joined with this code');
      // The order of a dispute decision: dispute, claim, account and person, then the code.
      const disputed = (await tx.query("SELECT id FROM claim_disputes WHERE claim_id = $1 AND status IN ('OPEN', 'UNDER_REVIEW') FOR UPDATE", [seen.claim_id])).rows.length;
      const claim = (await tx.query<ClaimRecord>('SELECT * FROM profile_claims WHERE id = $1 FOR UPDATE', [seen.claim_id])).rows[0];
      const row = await this.own(tx, id, actor.id);
      if (row.status === 'UNDONE') return { undone: true as const };
      if (row.status !== 'USED' || (row.seconds_since_used ?? Infinity) > QR_UNDO_SECONDS) {
        throw conflict('QR_JOIN_UNDO_OVER', 'The time to undo this is over. Ask an administrator.');
      }
      if (disputed || claim.status !== 'APPROVED') throw conflict('QR_JOIN_UNDER_REVIEW', 'An administrator is already looking at this');
      await this.claims.undoApprovedJoin(tx, claim, actor.id, 'Join by QR code undone by the relative who showed it');
      await this.audit.recordAuditIntent({ action: 'QR_JOIN_UNDONE', entityType: 'QR_JOIN_CODE', entityId: id, actorId: actor.id,
        newValue: { claimId: claim.id, accountId: row.used_by, sessionsEnded: row.new_account } }, tx);
      return { undone: true as const };
    });
  }

  /** A signed-out phone that read a code: who invites, and whose place. Changes nothing. */
  async preview(body: unknown): Promise<QrJoinPreviewDto> {
    const token = this.token(body, ['token']);
    return this.db.transaction(async (tx) => this.previewOf(tx, await this.usable(tx, token)));
  }

  async previewForMember(actor: AuthenticatedUser, body: unknown): Promise<QrJoinPreviewDto> {
    const token = this.token(body, ['token']);
    return this.db.transaction(async (tx) => {
      await this.assertOwnAccountMayJoin(tx, actor);
      return this.previewOf(tx, await this.usable(tx, token));
    });
  }

  /** "Yes, this is me" on a signed-out phone. It only asks: no account, no sign-in. The first phone to ask is the only one. */
  async ask(body: unknown): Promise<QrJoinRequestDto> {
    const token = this.token(body, ['token', 'ofAge']);
    return identityTransaction(this.db, async (tx) => this.waitFor(tx, await this.lockOpenCode(tx, token), (body as { ofAge?: unknown }).ofAge === true, null));
  }

  /** The same from somebody already signed in without a place. */
  async askAsMember(actor: AuthenticatedUser, body: unknown): Promise<QrJoinRequestDto> {
    const token = this.token(body, ['token', 'ofAge']);
    return identityTransaction(this.db, async (tx) => {
      await this.assertOwnAccountMayJoin(tx, actor);
      assertAccountCanJoin((await tx.query<JoiningAccount>('SELECT * FROM user_accounts WHERE id = $1', [actor.id])).rows[0]);
      return this.waitFor(tx, await this.lockOpenCode(tx, token), (body as { ofAge?: unknown }).ofAge === true, actor.id);
    });
  }

  private async waitFor(tx: PoolClient, row: CodeRow, ofAge: boolean, accountId: string | null): Promise<QrJoinRequestDto> {
    const person = (await tx.query<JoiningPerson>('SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1', [row.target_person_id])).rows[0];
    await this.neutral(() => this.assertStillAllowed(tx, row, person));
    if (this.minimumAge(person) !== null && !ofAge) {
      throw new BadRequestException({ errorCode: 'QR_JOIN_AGE_NEEDED', message: `You must be at least ${QR_MINIMUM_AGE}` });
    }
    const requestToken = randomBytes(32).toString('base64url');
    const matchNumber = String(randomInt(1000, 10000));
    await tx.query(
      `UPDATE qr_join_codes SET status = 'WAITING', request_hash = $2, match_number = $3, requested_at = CURRENT_TIMESTAMP, requested_by = $4, of_age = $5 WHERE id = $1`,
      [row.id, hash(requestToken), matchNumber, accountId, ofAge]);
    await this.audit.recordAuditIntent({ action: 'QR_JOIN_ASKED', entityType: 'QR_JOIN_CODE', entityId: row.id, actorId: accountId,
      newValue: { personId: row.target_person_id } }, tx);
    return { requestToken, matchNumber, expiresInSeconds: row.seconds_left };
  }

  /** The phone that asked looks whether the inviter said yes. Then, and only then: account, join and sign-in, or nothing at all. */
  async finish(body: unknown, from: QrSignInFrom): Promise<QrJoinFinishDto> {
    const token = this.token(body, ['requestToken', 'deviceInfo'], 'requestToken');
    const device = this.device((body as { deviceInfo?: unknown }).deviceInfo);
    const outcome = await identityTransaction(this.db, async (tx) => {
      const row = await this.askedBeforeJoin(tx, token, null);
      if (row.status === 'WAITING') return { left: row.seconds_left };
      const person = await this.neutral(async () => {
        const found = await this.lockPerson(tx, row.target_person_id);
        await this.assertStillAllowed(tx, row, found);
        this.assertAgeStillClear(row, found!);
        return found!;
      });
      // Same token as every sign-in. No phone number, no email: the relative beside them vouched.
      const accountId = (await tx.query<{ id: string }>(
        `INSERT INTO user_accounts (phone_number, created_by_qr_at, min_age_attested_at)
         VALUES (NULL, CURRENT_TIMESTAMP, CASE WHEN $1 THEN CURRENT_TIMESTAMP END) RETURNING id`, [row.of_age])).rows[0].id;
      await this.users.assignRole(accountId, Role.REGISTERED_USER, null, null, tx);
      await this.join(tx, row, accountId, person, true);
      const user = (await this.users.findById(accountId, tx)) as UserAccountRecord;
      const session = await this.sessions.createVerifiedSession(
        user, { otpSessionId: row.id, code: '', deviceInfo: device }, from.ip, from.userAgent, randomUUID(), tx);
      // The session's answer was built before the join was written to the row read above.
      return { accountId, session: { ...session, user: { ...session.user, personId: person.id, isClaimed: true } } as AuthSessionDto };
    });
    if (outcome.left !== undefined) return { status: 'WAITING', secondsLeft: outcome.left };
    this.analytics?.record(AnalyticsEventName.LINK_COMPLETED, outcome.accountId, { path: 'invitation', days_since_profile: 0 });
    return { status: 'JOINED', session: outcome.session };
  }

  /** The same for somebody already signed in without a place: their own account is joined. */
  async finishAsMember(actor: AuthenticatedUser, body: unknown): Promise<QrJoinFinishDto> {
    const token = this.token(body, ['requestToken'], 'requestToken');
    const left = await identityTransaction(this.db, async (tx) => {
      const row = await this.askedBeforeJoin(tx, token, actor.id);
      if (row.status === 'WAITING') return row.seconds_left;
      const { user, person } = await this.neutral(async () => {
        const found = await lockAccountAndPerson(tx, actor.id, row.target_person_id);
        await this.assertStillAllowed(tx, row, found.person);
        this.assertAgeStillClear(row, found.person!);
        return { user: found.user as JoiningAccount, person: found.person! };
      });
      // Looked at again under the lock; these say what is wrong with the member's own account.
      await this.assertOwnAccountMayJoin(tx, actor);
      assertAccountCanJoin(user);
      await this.neutral(() => assertNoOpenClaim(tx, person.id, user.id));
      await this.join(tx, row, user.id, person, false);
      if (row.of_age) {
        await tx.query('UPDATE user_accounts SET min_age_attested_at = COALESCE(min_age_attested_at, CURRENT_TIMESTAMP) WHERE id = $1', [user.id]);
      }
      return null;
    });
    if (left !== null) return { status: 'WAITING', secondsLeft: left };
    this.analytics?.record(AnalyticsEventName.LINK_COMPLETED, actor.id, { path: 'invitation', days_since_profile: 0 });
    return { status: 'JOINED' };
  }

  /** The phone that asked stopped waiting. Only a waiting request is cancelled; a yes or join stays as it is. */
  async stop(body: unknown): Promise<{ stopped: boolean }> {
    return this.stopRequest(this.token(body, ['requestToken'], 'requestToken'), null);
  }

  async stopAsMember(actor: AuthenticatedUser, body: unknown): Promise<{ stopped: boolean }> {
    return this.stopRequest(this.token(body, ['requestToken'], 'requestToken'), actor.id);
  }

  private async stopRequest(requestToken: string, accountId: string | null): Promise<{ stopped: boolean }> {
    return identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<CodeRow>(`${CODE} WHERE request_hash = $1 FOR UPDATE`, [hash(requestToken)])).rows[0];
      if (!row || row.requested_by !== accountId) throw unavailable();
      if (row.status === 'MATCHED' || row.status === 'USED') return { stopped: false };
      if (row.status === 'WAITING') {
        await tx.query("UPDATE qr_join_codes SET status = 'CANCELLED', match_number = NULL WHERE id = $1", [row.id]);
        await this.audit.recordAuditIntent({ action: 'QR_JOIN_STOPPED', entityType: 'QR_JOIN_CODE', entityId: row.id, actorId: accountId }, tx);
      }
      return { stopped: true };
    });
  }

  /** The request only this phone knows the secret of. Refused, over, or replaced: all answered alike. */
  private async asked(tx: PoolClient, requestToken: string, accountId: string | null): Promise<CodeRow> {
    const row = (await tx.query<CodeRow>(`${CODE} WHERE request_hash = $1 FOR UPDATE`, [hash(requestToken)])).rows[0];
    if (!row || row.expired || row.requested_by !== accountId || !['WAITING', 'MATCHED'].includes(row.status)) throw unavailable();
    return this.inItsFamily(tx, row);
  }

  /**
   * The request of a phone that may now be joined, with the tree held before any row. Only once the inviter has
   * said yes: the waiting phone asks again and again, and must not hold the tree each time.
   */
  private async askedBeforeJoin(tx: PoolClient, requestToken: string, accountId: string | null): Promise<CodeRow> {
    const matched = (await tx.query("SELECT 1 FROM qr_join_codes WHERE request_hash = $1 AND status = 'MATCHED'", [hash(requestToken)])).rows.length > 0;
    if (matched) await this.graph.acquireGraphMutationLock(tx);
    const row = await this.asked(tx, requestToken, accountId);
    // The yes came between the two looks: the phone hears it the next time it asks.
    return row.status === 'MATCHED' && !matched ? { ...row, status: 'WAITING' } : row;
  }

  private async join(tx: PoolClient, row: CodeRow, accountId: string, person: JoiningPerson, newAccount: boolean): Promise<void> {
    const claimId = await this.invitations.joinInvited(tx, accountId, person, row.inviter_user_id, 'Scanned a QR code beside a close relative, who checked the number');
    await tx.query(
      `UPDATE qr_join_codes SET status = 'USED', used_by = $2, used_at = CURRENT_TIMESTAMP, claim_id = $3, new_account = $4, match_number = NULL WHERE id = $1`,
      [row.id, accountId, claimId, newAccount]);
    const joined = await this.audit.recordAuditIntent({ action: 'QR_JOIN_ACCEPTED', entityType: 'QR_JOIN_CODE', entityId: row.id, actorId: accountId,
      newValue: { personId: person.id, inviterId: row.inviter_user_id, claimId, newAccount, role: Role.VERIFIED_MEMBER, branchId: person.branch_id } }, tx);
    await tellCloseFamily(tx, joined.id, person.id, [accountId]);
  }

  /** Every rule of an invitation, asked again at the moment the code is used. */
  private async assertStillAllowed(tx: PoolClient, row: CodeRow, person: JoiningPerson | undefined): Promise<void> {
    // Family links change under this lock, so the right to invite cannot be lost between the check and the join.
    await this.graph.acquireGraphMutationLock(tx);
    const { inviterPersonId } = await this.invitations.assertMayInvite(tx, row.inviter_user_id, row.target_person_id);
    if (inviterPersonId !== row.inviter_person_id) throw unavailable();
    // Signed out, or that phone removed: the yes on its screen no longer stands.
    const live = await tx.query(
      'SELECT 1 FROM user_sessions WHERE id = $1 AND user_id = $2 AND owner_revoked_at IS NULL AND session_family_id IN (SELECT session_family_id FROM user_sessions WHERE user_id = $2 AND revoked_at IS NULL AND expires_at > CURRENT_TIMESTAMP)',
      [row.inviter_session_id, row.inviter_user_id]);
    if (!live.rows.length) throw unavailable();
    assertPersonAvailable(person);
    if (!this.mayJoinByCode(person)) throw unavailable();
    await assertNoOpenClaim(tx, person.id);
    const { start } = nptDayWindow();
    const joins = (await tx.query<{ count: number }>(
      'SELECT count(*)::int AS count FROM qr_join_codes WHERE inviter_user_id = $1 AND used_at >= $2', [row.inviter_user_id, start])).rows[0].count;
    if (joins >= QR_JOINS_PER_INVITER_PER_DAY) throw unavailable();
  }

  /** Whatever refuses the code, the phone that scanned it hears the same thing. */
  private async neutral<T>(run: () => Promise<T>): Promise<T> {
    try {
      return await run();
    } catch (error) {
      if (error instanceof ForbiddenException || error instanceof NotFoundException || error instanceof ConflictException) throw unavailable();
      throw error;
    }
  }

  /** One use: the row stays locked until the join commits, so a second phone finds it used. */
  private async lockCode(tx: PoolClient, token: string): Promise<CodeRow> {
    const row = (await tx.query<CodeRow>(`${CODE} WHERE token_hash = $1 FOR UPDATE`, [hash(token)])).rows[0];
    if (!row || row.status !== 'OPEN' || row.expired) throw unavailable();
    return this.inItsFamily(tx, row);
  }

  /**
   * A phone that scanned a code chooses no family: with several on, everything it does is done in the family of the
   * person the code names, as the inviter.
   */
  private async inItsFamily(tx: PoolClient, row: CodeRow): Promise<CodeRow> {
    if (!familySqlScopeEnabled()) return row;
    const familyId = (await tx.query<{ family_id: string }>('SELECT family_id FROM persons WHERE id = $1', [row.target_person_id])).rows[0]?.family_id;
    if (familyId) setRequestPlace({ accountId: row.inviter_user_id, familyId, personId: row.inviter_person_id });
    return row;
  }

  /** The same, to ask with it: the tree first. A code that is no longer open never holds the tree. */
  private async lockOpenCode(tx: PoolClient, token: string): Promise<CodeRow> {
    const open = await tx.query("SELECT 1 FROM qr_join_codes WHERE token_hash = $1 AND status = 'OPEN'", [hash(token)]);
    if (open.rows.length) await this.graph.acquireGraphMutationLock(tx);
    return this.lockCode(tx, token);
  }

  /** An open code whose inviter may still invite this person. */
  private async usable(tx: PoolClient, token: string): Promise<CodeRow> {
    const row = (await tx.query<CodeRow>(`${CODE} WHERE token_hash = $1`, [hash(token)])).rows[0];
    if (!row || row.status !== 'OPEN' || row.expired) throw unavailable();
    await this.inItsFamily(tx, row);
    await this.neutral(async () => this.assertStillAllowed(tx, row,
      (await tx.query<JoiningPerson>('SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1', [row.target_person_id])).rows[0]));
    return row;
  }

  private async previewOf(tx: PoolClient, row: CodeRow): Promise<QrJoinPreviewDto> {
    const person = (await tx.query<JoiningPerson>('SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1', [row.target_person_id])).rows[0];
    return {
      person: await this.invitations.names(tx, row.target_person_id),
      inviter: await this.invitations.names(tx, row.inviter_person_id),
      minimumAge: this.minimumAge(person),
    };
  }

  /**
   * Said before the code is looked at, so it tells nothing about the code. No account that helps run the app
   * is joined this way, and nobody who already has a place.
   */
  private async assertOwnAccountMayJoin(tx: PoolClient, actor: AuthenticatedUser): Promise<void> {
    const account = (await tx.query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null; verified: boolean; elevated: boolean }>(
      `SELECT u.person_id, u.is_active, u.is_suspended, u.deleted_at,
              (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified,
              EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER', 'VERIFIED_MEMBER')) AS elevated
         FROM user_accounts u WHERE u.id = $1`, [actor.id])).rows[0];
    if (!account?.is_active || account.is_suspended || account.deleted_at) throw new ForbiddenException('Active account required');
    if (account.person_id) throw conflict('ALREADY_IN_FAMILY', 'You have already joined the family');
    if (account.elevated) throw new ForbiddenException({ errorCode: 'QR_JOIN_ACCOUNT_NOT_ALLOWED', message: 'This account cannot join by a code' });
    if (!account.verified) throw new ForbiddenException('Verify your email or phone first');
    if (await this.minorPolicy.isKnownMinor(actor.id, tx)) throw minorNotAllowed();
  }

  /** An adult or somebody whose age the record does not say. Anyone who may be under 18 by the record joins another way. */
  private mayJoinByCode(person: JoiningPerson): boolean {
    return this.invitations.mayBeInvited(person) && !isProtectedOrUnder({ ...person, birth_date_ad: person.birth_date_ad_text }, QR_MINIMUM_AGE);
  }

  /** Always asked, whatever birth date is recorded on the place. */
  private minimumAge(_person: JoiningPerson): number {
    return QR_MINIMUM_AGE;
  }

  /** The record may have lost its birth date since the scan: then the question was never answered. */
  private assertAgeStillClear(row: CodeRow, person: JoiningPerson): void {
    if (this.minimumAge(person) !== null && !row.of_age) throw unavailable();
  }

  private device(raw: unknown): { platform: 'android'; deviceId: string; appVersion: string } {
    if (raw === undefined) return { platform: 'android', deviceId: '', appVersion: '' };
    allowedFields(raw, ['platform', 'deviceId', 'appVersion']);
    const { deviceId, appVersion } = raw as { deviceId?: unknown; appVersion?: unknown };
    return {
      platform: 'android',
      deviceId: deviceId === undefined ? '' : textField(deviceId, 'Device', 100),
      appVersion: appVersion === undefined ? '' : textField(appVersion, 'Version', 100),
    };
  }

  private token(body: unknown, fields: string[], field = 'token'): string {
    allowedFields(body, fields);
    const token = (body as Record<string, unknown>)[field];
    if (typeof token !== 'string' || !TOKEN_PATTERN.test(token)) throw unavailable();
    return token;
  }

  /** Somebody else's code is answered like one that does not exist. */
  private async own(runner: Pick<DatabaseService, 'query'> | PoolClient, id: string, inviterId: string, lock = false): Promise<CodeRow> {
    const row = (await (runner as PoolClient).query<CodeRow>(`${CODE} WHERE id = $1 AND inviter_user_id = $2${lock ? ' FOR UPDATE' : ''}`, [id, inviterId])).rows[0];
    if (!row) throw new NotFoundException({ errorCode: 'QR_CODE_NOT_FOUND', message: 'Code not found' });
    return row;
  }

  private async lockPerson(tx: PoolClient, personId: string): Promise<JoiningPerson | undefined> {
    return (await tx.query<JoiningPerson>('SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1 FOR UPDATE', [personId])).rows[0];
  }
}
