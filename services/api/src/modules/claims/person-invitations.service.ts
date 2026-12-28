import { familySqlScopeEnabled, setRequestPlace } from '../../common/family/request-place';
import { captureJoinProfile, applyJoinProfile } from '../../database/repositories/join-profile';
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException, Optional } from '@nestjs/common';
import { createHash, createHmac, randomBytes, timingSafeEqual } from 'crypto';
import { AnalyticsEventName, IssuePersonInvitationDto, PersonInvitationReceiptDto, Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { canReviewEvidenceContext } from '../../media/evidence-access.policy';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { getJwtSecret } from '../auth/auth.constants';
import { normalizeEmail } from '../auth/email/email-auth.service';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { AnalyticsService, daysSince } from '../analytics';
import { assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson, profileStartedAt } from './person-join';
import { branchHidden } from '../../database/repositories/branch-wall';

const hash = (value: string) => createHash('sha256').update(value).digest('hex');

@Injectable()
export class PersonInvitationsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    @Optional() private readonly analytics?: AnalyticsService,
  ) {}

  private recipientHash(channel: string, value: string): string {
    return createHmac('sha256', getJwtSecret()).update(`person-invitation:${channel}:${value}`).digest('hex');
  }
  private normalizeRecipient(channel: unknown, value: unknown): string {
    if (typeof value !== 'string') throw new BadRequestException('Enter a verified recipient destination');
    if (channel === 'EMAIL') return normalizeEmail(value);
    if (channel === 'PHONE' && /^\+[1-9]\d{6,14}$/.test(value)) return value;
    throw new BadRequestException('Use EMAIL or PHONE with an international phone number');
  }
  private async actor(tx: any, id: string): Promise<AuthenticatedUser> {
    const account = (await tx.query('SELECT id,is_active,is_suspended,deleted_at FROM user_accounts WHERE id=$1 FOR SHARE', [id])).rows[0];
    if (!account?.is_active || account.is_suspended || account.deleted_at) throw new ForbiddenException('Active issuer required');
    const roles = (await tx.query('SELECT role,branch_id FROM user_roles WHERE user_id=$1 FOR SHARE', [id])).rows;
    return { id, phoneNumber: '', sessionId: '', roles: roles.map((r: any) => r.role), branchIds: roles.map((r: any) => r.branch_id).filter(Boolean),
      roleAssignments: roles.map((r: any) => ({ role: r.role, branchId: r.branch_id })) };
  }
  private async authority(tx: any, id: string, person: any, recipientId: string): Promise<void> {
    const actor = await this.actor(tx, id);
    // A code made while a branch was open must not let anybody in once its issuer is kept out (branch-wall.ts).
    if ((await branchHidden(tx, id)).persons.includes(person.id) || !await canReviewEvidenceContext(tx, { kind: 'CLAIM', target_person_id: person.id, requester_user_id: recipientId, branch_id: person.branch_id }, actor)) {
      throw new ForbiddenException('An independent authorized reviewer for this branch is required');
    }
  }
  private async verifiedDestination(tx: any, user: any, channel: string): Promise<string | undefined> {
    if (channel === 'PHONE') return user.is_phone_verified && user.phone_number ? user.phone_number : undefined;
    return (await tx.query('SELECT email FROM account_email_identities WHERE user_id=$1 AND verified_at IS NOT NULL FOR SHARE', [user.id])).rows[0]?.email;
  }
  private receipt(row: any, token?: string): PersonInvitationReceiptDto {
    return { id: row.id, expiresAt: new Date(row.expires_at).toISOString(), status: row.consumed_at ? 'REDEEMED' : row.revoked_at ? 'REVOKED' : new Date(row.expires_at).getTime() <= Date.now() ? 'EXPIRED' : 'PENDING',
      alreadyIssued: !token, ...(token ? { token } : {}), tokenRecovery: token ? 'RETURNED_ONCE' : 'REVOKE_AND_REISSUE' };
  }
  private transaction<T>(run: (tx: any) => Promise<T>): Promise<T> {
    return identityTransaction(this.db, run);
  }

  async issue(requester: AuthenticatedUser, body: IssuePersonInvitationDto): Promise<PersonInvitationReceiptDto> {
    allowedFields(body, ['creationKey', 'personId', 'recipient', 'expiresInHours', 'reason']);
    const key = uuid(body.creationKey, 'creation key'), personId = uuid(body.personId, 'Person');
    allowedFields(body.recipient, ['channel', 'value']);
    const destination = this.normalizeRecipient(body.recipient.channel, body.recipient.value);
    const channel = body.recipient.channel;
    const reason = textField(body.reason, 'Reason', 1000);
    const hours = body.expiresInHours ?? 24;
    if (!Number.isInteger(hours) || hours < 1 || hours > 168) throw new BadRequestException('Expiry must be 1–168 hours');
    const recipientHash = this.recipientHash(channel, destination);
    const payloadHash = hash(JSON.stringify({ personId, channel, recipientHash, hours, reason }));
    const token = randomBytes(32).toString('base64url');
    const receipt = await this.transaction(async tx => {
      // Serialize issuance retries for one issuer without exposing bearer material.
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('person-invitation:'||$1::text))", [requester.id]);
      const person = (await tx.query('SELECT * FROM persons WHERE id=$1 FOR UPDATE', [personId])).rows[0];
      if (!person) throw new NotFoundException('Person unavailable');
      // Resolve a known recipient account only for independence, not auto-matching.
      const recipient = channel === 'EMAIL'
        ? (await tx.query('SELECT user_id AS id FROM account_email_identities WHERE email=$1', [destination])).rows[0]
        : (await tx.query('SELECT id FROM user_accounts WHERE phone_number=$1', [destination])).rows[0];
      await this.authority(tx, requester.id, person, recipient?.id || '');
      const existing = (await tx.query('SELECT * FROM person_link_invitations WHERE issuer_user_id=$1 AND creation_key=$2', [requester.id, key])).rows[0];
      if (existing) {
        if (existing.payload_hash !== payloadHash) throw new ConflictException('Creation key already used for another invitation');
        return this.receipt(existing);
      }
      assertPersonAvailable(person);
      await assertNoOpenClaim(tx, personId, recipient?.id);
      const row = (await tx.query(`INSERT INTO person_link_invitations(target_person_id,issuer_user_id,recipient_channel,recipient_hash,token_hash,creation_key,payload_hash,reason,expires_at)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,CURRENT_TIMESTAMP+($9::int * INTERVAL '1 hour')) RETURNING *`,
        [personId, requester.id, channel, recipientHash, hash(token), key, payloadHash, reason, hours])).rows[0];
      await this.audit.recordAuditIntent({ action: 'PERSON_LINK_INVITATION_ISSUED', entityType: 'PERSON_LINK_INVITATION', entityId: row.id, actorId: requester.id,
        newValue: { personId, channel, expiresAt: row.expires_at } }, tx);
      return this.receipt(row, token);
    });
    if (!receipt.alreadyIssued) {
      this.analytics?.record(AnalyticsEventName.LINK_PATH_STARTED, requester.id, { path: 'invitation' });
    }
    return receipt;
  }

  async redeem(requester: AuthenticatedUser, body: unknown) {
    allowedFields(body, ['token', ...(familySqlScopeEnabled() ? ['joinProfile'] : [])]);
    const token = (body as any).token;
    if (typeof token !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(token)) throw new BadRequestException('Invalid invitation token');
    const outcome = await this.transaction(async tx => {
      const invitation = (await tx.query('SELECT * FROM person_link_invitations WHERE token_hash=$1 FOR UPDATE', [hash(token)])).rows[0];
      if (!invitation) throw new NotFoundException('Invitation unavailable');
      const { user, person } = await lockAccountAndPerson(tx, requester.id, invitation.target_person_id);
      if (familySqlScopeEnabled() && person) setRequestPlace({accountId:requester.id,familyId:person.family_id,personId:null});
      if (!user?.is_active || user.is_suspended || user.deleted_at) throw new ForbiddenException('Active account required');
      const destination = await this.verifiedDestination(tx, user, invitation.recipient_channel);
      if (!destination || !timingSafeEqual(Buffer.from(this.recipientHash(invitation.recipient_channel, destination), 'hex'), Buffer.from(invitation.recipient_hash, 'hex'))) {
        throw new ForbiddenException('Invitation is unavailable for this verified account');
      }
      if (invitation.consumed_at) {
        if (invitation.consumed_by === user.id && user.person_id === person?.id && person?.claimed_user_id === user.id && !person.is_archived && person.is_claimed) {
          return { response: { status: 'LINKED' as const, personId: person.id, alreadyRedeemed: true }, daysSinceProfile: 0 };
        }
        throw new ConflictException('Invitation has already been used');
      }
      if (invitation.revoked_at || new Date(invitation.expires_at).getTime() <= Date.now()) throw new ConflictException('Invitation has expired or been revoked');
      assertPersonAvailable(person);
      assertAccountCanJoin(user);
      await this.authority(tx, invitation.issuer_user_id, person, user.id);
      await assertNoOpenClaim(tx, person.id, user.id);
      const profile = await captureJoinProfile(tx, user.id, (body as { joinProfile?: unknown }).joinProfile);
      await joinAccountToPerson(tx, this.users, user.id, person, invitation.issuer_user_id);
      await applyJoinProfile(tx, person.id, profile);
      await tx.query('UPDATE person_link_invitations SET consumed_at=CURRENT_TIMESTAMP,consumed_by=$1 WHERE id=$2', [user.id, invitation.id]);
      // The record of the join, so a wrong one can be disputed and undone like any other.
      await tx.query(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_by, reviewed_at)
         VALUES ($1, $2, 'APPROVED', 'verifier', 'Invited by an administrator', TRUE, $3, CURRENT_TIMESTAMP)`,
        [person.id, user.id, invitation.issuer_user_id]);
      await this.audit.recordAuditIntent({ action: 'PERSON_LINK_INVITATION_REDEEMED', entityType: 'PERSON_LINK_INVITATION', entityId: invitation.id, actorId: user.id,
        newValue: { personId: person.id, issuerId: invitation.issuer_user_id, role: Role.VERIFIED_MEMBER, branchId: person.branch_id } }, tx);
      const daysSinceProfile = daysSince(await profileStartedAt(tx, user));
      return { response: { status: 'LINKED' as const, personId: person.id, alreadyRedeemed: false }, daysSinceProfile };
    });
    if (!outcome.response.alreadyRedeemed) {
      this.analytics?.record(AnalyticsEventName.LINK_COMPLETED, requester.id, {
        path: 'invitation',
        days_since_profile: outcome.daysSinceProfile,
      });
    }
    return outcome.response;
  }

  async revoke(requester: AuthenticatedUser, invitationId: string, body: unknown) {
    const id = uuid(invitationId, 'invitation');
    allowedFields(body, ['reason']);
    const reason = textField((body as any).reason, 'Reason', 1000);
    return this.transaction(async tx => {
      const invitation = (await tx.query('SELECT * FROM person_link_invitations WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!invitation) throw new NotFoundException('Invitation unavailable');
      const person = (await tx.query('SELECT * FROM persons WHERE id=$1 FOR SHARE', [invitation.target_person_id])).rows[0];
      await this.authority(tx, requester.id, person, invitation.consumed_by || '');
      if (invitation.consumed_at) throw new ConflictException('A consumed invitation requires governed identity review');
      if (!invitation.revoked_at) {
        await tx.query('UPDATE person_link_invitations SET revoked_at=CURRENT_TIMESTAMP,revoked_by=$1,revocation_reason=$2 WHERE id=$3', [requester.id, reason, id]);
        await this.audit.recordAuditIntent({ action: 'PERSON_LINK_INVITATION_REVOKED', entityType: 'PERSON_LINK_INVITATION', entityId: id, actorId: requester.id,
          newValue: { revoked: true } }, tx);
      }
      return { id, revoked: true };
    });
  }

  /** Says only whether one of the caller's own verified destinations has an unused code. Never whom it is for. */
  async waitingForMe(requester: AuthenticatedUser): Promise<{ waiting: boolean }> {
    return this.transaction(async tx => {
      const user = (await tx.query('SELECT id,phone_number,is_phone_verified,person_id FROM user_accounts WHERE id=$1 FOR SHARE', [requester.id])).rows[0];
      if (!user || (!familySqlScopeEnabled() && user.person_id)) return { waiting: false };
      for (const channel of ['PHONE', 'EMAIL']) {
        const destination = await this.verifiedDestination(tx, user, channel);
        if (!destination) continue;
        const found = await tx.query(`SELECT 1 FROM person_link_invitations WHERE recipient_channel=$1 AND recipient_hash=$2
          AND revoked_at IS NULL AND consumed_at IS NULL AND expires_at>CURRENT_TIMESTAMP LIMIT 1`, [channel, this.recipientHash(channel, destination)]);
        if (found.rowCount) return { waiting: true };
      }
      return { waiting: false };
    });
  }

  async listPending(requester: AuthenticatedUser, target: string): Promise<PersonInvitationReceiptDto[]> {
    const id = uuid(target, 'Person');
    return this.transaction(async tx => {
      const person = (await tx.query('SELECT id,branch_id FROM persons WHERE id=$1 FOR SHARE', [id])).rows[0];
      if (!person) throw new NotFoundException('Person unavailable');
      await this.authority(tx, requester.id, person, '');
      const result = await tx.query(`SELECT id,expires_at FROM person_link_invitations
        WHERE target_person_id=$1 AND issuer_user_id=$2 AND revoked_at IS NULL AND consumed_at IS NULL
          AND expires_at>CURRENT_TIMESTAMP ORDER BY created_at DESC,id LIMIT 50`, [id, requester.id]);
      return result.rows.map((row: { id: string; expires_at: Date }) => this.receipt(row));
    });
  }
}
