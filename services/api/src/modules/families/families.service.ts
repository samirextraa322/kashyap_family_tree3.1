import { familyCommonAncestorEnabled } from '../../common/family/common-ancestor';
import { resetApprovalsOfFamily, TREE_LOCK_SQL } from '../../database/repositories/family-joins';
import { tellRequestsEnded } from '../../database/repositories/family-code-ended';
import { ownPlaceNameSql, placeAssignmentsSql, placeVersionSql } from '../../common/family/place-summary';
import { familyPictureUrl } from '../../common/family/family-picture';
import { SEVERAL_OWNER_DEFAULTS } from '../../common/family/several-owner-defaults';
import { runFamilyRequest, setRequestPlace, requestPlace, familySqlScopeEnabled } from '../../common/family/request-place';
import { endMembership, forgetBranchPlaces } from '../../database/repositories/families';
import { onTrialSql } from '../../database/repositories/qr-trial';
import { familyCodeAdminSql } from '../../database/repositories/family-code-sharing';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';
import {
  BadRequestException, ConflictException, ForbiddenException, HttpException, Injectable, NotFoundException,
} from '@nestjs/common';
import { randomBytes } from 'crypto';
import type { PoolClient } from 'pg';
import {
  FamilyDetailDto, FamilyRole, FamilyStartRefusal, FamilySummaryDto, MyFamiliesDto, Role,
} from '@kashyap/contracts';
import { branchHidden, looksAfterPrivateBranch } from '../../database/repositories/branch-wall';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { allowSeveralFamiliesInTx, FIRST_FAMILY_ID, rethrowSeveralFamiliesGuardError, startMembership, syncFamilyAdminRoles } from '../../database/repositories/families';
import { isMinor, loadAccountBirthDate, readPersonalProfile, todayInNepal } from '../profile';

/** A person is one record of one account today, so these only stop starting again after leaving. */
export const FAMILIES_PER_ACCOUNT = 3;
export const HOURS_BETWEEN_STARTS = 24;
export const ADMINS_PER_FAMILY = 10;
export const FAMILY_NAME_LENGTH = 60;
export const PLACE_LENGTH = 80;

export const FAMILY_ADMIN_ADDED = 'FAMILY_ADMIN_ADDED';
export const FAMILY_ADMIN_REMOVED = 'FAMILY_ADMIN_REMOVED';
export const FAMILY_OWNER_CHANGED = 'FAMILY_OWNER_CHANGED';

const OPEN_CLAIMS = ['PENDING_TIER1', 'PENDING_TIER2', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'DISPUTED'];

const REFUSALS: Record<FamilyStartRefusal, [status: number, en: string, ne: string]> = {
  ACCOUNT_NOT_VERIFIED: [403, 'Confirm your email or phone number first.', 'पहिले आफ्नो इमेल वा फोन नम्बर पुष्टि गर्नुहोस्।'],
  PROFILE_REQUIRED: [409, 'Fill in your own details first.', 'पहिले आफ्नो विवरण भर्नुहोस्।'],
  MINOR_NOT_ALLOWED: [403, 'This action is available from age 18.', 'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।'],
  ADULT_AGE_NOT_KNOWN: [403, 'Your birth date is needed to start a family.', 'परिवार सुरु गर्न तपाईंको जन्म मिति चाहिन्छ।'],
  ALREADY_IN_A_FAMILY: [409, 'You already have a place in a family. Starting a second one is not possible yet.', 'तपाईं पहिले नै एउटा परिवारमा हुनुहुन्छ। दोस्रो परिवार सुरु गर्न अहिले मिल्दैन।'],
  JOIN_ALREADY_ASKED: [409, 'You asked to join a family. Take that back first, or wait for the answer.', 'तपाईंले परिवारमा जोडिन अनुरोध गर्नुभएको छ। पहिले त्यो फिर्ता लिनुहोस् वा जवाफ पर्खनुहोस्।'],
  FAMILY_LIMIT_REACHED: [429, 'You cannot start more families.', 'तपाईं अरू परिवार सुरु गर्न सक्नुहुन्न।'],
  FAMILY_TOO_SOON: [429, 'You started a family today. Try again tomorrow.', 'तपाईंले आज परिवार सुरु गर्नुभयो। भोलि फेरि प्रयास गर्नुहोस्।'],
};

const refusal = (code: FamilyStartRefusal) => {
  const [status, message, messageNepali] = REFUSALS[code];
  return new HttpException({ statusCode: status, code, errorCode: code, message, messageNepali }, status);
};

const notFound = () => new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });

/**
 * A name of a family or a place: any script, plain punctuation, at least one letter. Nothing about who the family
 * is may be asked or checked, so only the characters and the length are.
 */
export function plainName(value: unknown, field: string, length: number): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new BadRequestException({ errorCode: 'NAME_INVALID', field, message: 'Enter text' });
  const text = value.normalize('NFC').replace(/\s+/g, ' ').trim();
  if (!text) return null;
  if ([...text].length > length) {
    throw new BadRequestException({ errorCode: 'NAME_TOO_LONG', field, message: `Keep it under ${length} letters.`, messageNepali: `${length} अक्षरभन्दा छोटो राख्नुहोस्।` });
  }
  if (!/^(?:[\p{L}\p{M}\p{N} .,'’()\-&/।]|\u200C|\u200D)+$/u.test(text) || !/\p{L}/u.test(text)) {
    throw new BadRequestException({ errorCode: 'NAME_INVALID', field, message: 'Use letters, numbers and simple marks only.', messageNepali: 'अक्षर, अंक र साधारण चिह्न मात्र प्रयोग गर्नुहोस्।' });
  }
  return text;
}

interface Membership { family_id: string; role: FamilyRole; person_id: string | null }

@Injectable()
export class FamiliesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
  ) {}

  /** One transaction: the family, its first branch, the starter's own record, and the starter as its owner. */
  async start(accountId: string, body: unknown): Promise<FamilyDetailDto> {
    allowedFields(body, ['clientRequestId', 'nameNepali', 'nameEnglish', 'originPlace']);
    const input = body as Record<string, unknown>;
    const requestId = uuid(input.clientRequestId, 'clientRequestId').toLowerCase();
    let nameNepali = plainName(input.nameNepali, 'nameNepali', FAMILY_NAME_LENGTH);
    let nameEnglish = plainName(input.nameEnglish, 'nameEnglish', FAMILY_NAME_LENGTH);
    const originPlace = plainName(input.originPlace, 'originPlace', PLACE_LENGTH);
    // Skipped: the words of the screen itself. A surname is never made up.
    if (!nameNepali && !nameEnglish) [nameNepali, nameEnglish] = ['मेरो परिवार', 'My Family'];

    const familyId = await this.db.transaction(async (tx) => {
      // Two taps take turns here, and the second finds the first one's family.
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('family-start:' || $1))", [accountId]);
      const made = (await tx.query('SELECT id FROM families WHERE created_by = $1 AND client_request_id = $2', [accountId, requestId])).rows[0];
      if (made) return made.id as string;

      // The account row is held, so joining a family cannot happen at the same moment.
      await tx.query('SELECT 1 FROM user_accounts WHERE id = $1 FOR UPDATE', [accountId]);
      if ((await tx.query(liveFamilyCodeWaitingSql(), [accountId])).rows.length) {
        throw new ConflictException({ errorCode: 'WITHDRAW_FAMILY_CODE_REQUEST_FIRST', message: 'Withdraw your waiting family-code request before starting a family.' });
      }
      const refused = await this.refusalFor(tx, accountId);
      if (refused) throw refusal(refused);

      const account = (await tx.query('SELECT unlinked_profile FROM user_accounts WHERE id = $1', [accountId])).rows[0];
      const profile = readPersonalProfile((typeof account.unlinked_profile === 'string' ? JSON.parse(account.unlinked_profile) : account.unlinked_profile)?.personalProfile)!;

      const id = (await tx.query(
        'INSERT INTO families (name_nepali, name_english, origin_place, created_by, client_request_id) VALUES ($1, $2, $3, $4, $5) RETURNING id',
        [nameNepali, nameEnglish, originPlace, accountId, requestId],
      )).rows[0].id as string;
      const branchId = (await tx.query(
        'INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ($1, $2, $3, $4) RETURNING id',
        [`FAM-${randomBytes(8).toString('hex')}`, nameNepali ?? nameEnglish, nameEnglish ?? nameNepali, id],
      )).rows[0].id as string;

      // Exactly what the starter said about themself; each date stays in the calendar it was typed in.
      await allowSeveralFamiliesInTx(tx);
      const { calendar, value } = profile.birthDate;
      let personId: string;
      try {
        personId = (await tx.query(
          `INSERT INTO persons (gender, living_status, branch_id, family_id, version, birth_date_ad, birth_date_bs, birth_year_bs,
             created_via, birth_source, is_claimed, claimed_user_id)
           VALUES ($1, 'LIVING', $2, $3, 1, $4, $5, $6, 'proposal', 'self_reported', TRUE, $7) RETURNING id`,
          [profile.gender ?? 'UNKNOWN', branchId, id, calendar === 'AD' ? value : null, calendar === 'BS' ? value : null,
            calendar === 'BS' ? Number(value.slice(0, 4)) : null, accountId],
        )).rows[0].id as string;
      } catch (error) {
        rethrowSeveralFamiliesGuardError(error);
      }
      const [first, ...rest] = profile.fullName.trim().split(/\s+/);
      await tx.query(
        `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
         VALUES ($1, $2, $3, $4, $5, TRUE)`,
        [personId, profile.nameLanguage, first, rest.join(' '), profile.fullName],
      );

      await tx.query(familySqlScopeEnabled()
        ? 'UPDATE user_accounts SET person_id = CASE WHEN legacy_family_id IS NULL THEN COALESCE(person_id,$2) ELSE person_id END, updated_at = NOW() WHERE id = $1'
        : 'UPDATE user_accounts SET person_id = $2, updated_at = NOW() WHERE id = $1', [accountId, personId]);
      await startMembership(tx, accountId, personId);
      await this.users.assignRole(accountId, Role.VERIFIED_MEMBER, branchId, null, tx);
      await this.setRole(tx, id, accountId, 'OWNER');
      // No names here: the audit trail is read by the app's own admins, who do not look inside a family.
      await this.audit.recordAuditIntent({
        action: 'FAMILY_STARTED', entityType: 'FAMILY', entityId: id, actorId: accountId, actorRole: 'MEMBER',
        oldValue: null, newValue: { personId },
      }, tx);
      return id;
    });
    if (familySqlScopeEnabled()) return runFamilyRequest(() => {
      setRequestPlace({accountId,familyId,personId:null});
      return this.one(accountId,familyId);
    });
    return this.one(accountId, familyId);
  }

  async mine(accountId: string): Promise<MyFamiliesDto> {
    return this.db.reading(async (tx) => {
      const families = await this.summaries(tx, accountId, null, true);
      const { refused, hasAppRole } = await this.startStatus(tx, accountId);
      return {
        families, canStartFamily: !refused, ...(refused ? { cannotStartReason: refused } : {}),
        ...(hasAppRole ? { hasAppRole: true } : {}),
      };
    });
  }

  /** For members only; anybody else gets the answer for a family that does not exist. */
  async one(accountId: string, familyId: string): Promise<FamilyDetailDto> {
    const id = uuid(familyId, 'family');
    return this.db.transaction(async (tx) => {
      const summary = (await this.summaries(tx, accountId, id))[0];
      if (!summary) throw notFound();
      const admins = (await tx.query(
        `SELECT m.person_id, CASE WHEN m.role = 'OWNER' THEN 'OWNER' ELSE 'ADMIN' END AS role,
                (SELECT full_name FROM person_names n WHERE n.person_id = m.person_id AND n.language = 'ne' ORDER BY is_primary DESC LIMIT 1) AS ne,
                (SELECT full_name FROM person_names n WHERE n.person_id = m.person_id AND n.language = 'en' ORDER BY is_primary DESC LIMIT 1) AS en
           FROM family_memberships m
          WHERE m.family_id = $1 AND m.status = 'ACTIVE' AND m.person_id IS NOT NULL
            AND (m.role IN ('OWNER', 'ADMIN') OR ($1 = '${FIRST_FAMILY_ID}'::uuid AND EXISTS (
              SELECT 1 FROM user_roles r WHERE r.user_id = m.account_id AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN'))))
          ORDER BY m.role DESC, m.created_at, m.person_id`,
        [id],
      )).rows;
      const codeSharers: NonNullable<FamilyDetailDto['codeSharers']> = [];
      if (!summary.mayShareCode) {
        const candidates = (await tx.query<{ id: string; ne: string | null; en: string | null }>(
          `SELECT u.id,
                  (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne' ORDER BY is_primary DESC LIMIT 1) AS ne,
                  (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en' ORDER BY is_primary DESC LIMIT 1) AS en
             FROM user_accounts u JOIN persons p ON p.id = u.person_id
             JOIN family_memberships m ON m.account_id = u.id AND m.family_id = $1 AND m.status = 'ACTIVE'
            WHERE p.family_id = $1 AND NOT p.is_archived AND p.living_status = 'LIVING' AND NOT p.is_minor_protected
              AND (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (
                SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL))
              AND ${familyCodeAdminSql('u.id', '$1')} AND NOT (${onTrialSql('u.id')})
            ORDER BY m.created_at, u.id`, [id],
        )).rows;
        for (const candidate of candidates) {
          const { birthDate } = await loadAccountBirthDate(tx, candidate.id);
          if (isMinor(birthDate, todayInNepal()) !== true) codeSharers.push({ nameNepali: candidate.ne, nameEnglish: candidate.en });
        }
      }
      const mineToRun = id !== FIRST_FAMILY_ID;
      return {
        ...summary,
        ...(!summary.mayShareCode ? { codeSharers } : {}),
        admins: admins.map((a) => ({ personId: a.person_id, nameNepali: a.ne, nameEnglish: a.en, role: a.role })),
        canManageAdmins: mineToRun && summary.role === 'OWNER',
        canEdit: (mineToRun || familySqlScopeEnabled()) && summary.role !== 'MEMBER',
        // Asked without the branch wall: somebody hidden from the owner is still a member.
        additionsCountAtOnce: mineToRun && summary.role === 'OWNER' &&
          (await tx.query("SELECT count(*)::int AS n FROM family_memberships WHERE family_id = $1 AND status = 'ACTIVE'", [id])).rows[0].n === 1,
      };
    });
  }

  async update(accountId: string, familyId: string, body: unknown): Promise<FamilyDetailDto> {
    allowedFields(body, ['nameNepali', 'nameEnglish', 'originPlace', 'codeSharing']);
    const input = body as Record<string, unknown>;
    const id = uuid(familyId, 'family');
    await this.db.transaction(async (tx) => {
      const sharingOnly = Object.keys(input).length === 1 && input.codeSharing !== undefined;
      if (input.codeSharing !== undefined && input.codeSharing !== 'EVERYBODY' && input.codeSharing !== 'ADMINS') {
        throw new BadRequestException({ errorCode: 'INVALID_CODE_SHARING', message: 'Choose Everybody or Only admins' });
      }
      await tx.query('SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [id]);
      if (id === FIRST_FAMILY_ID && sharingOnly) {
        if (!(await this.summaries(tx, accountId, id)).length) throw notFound();
        const allowed = (await tx.query<{ ok: boolean }>(
          `SELECT EXISTS (SELECT 1 FROM user_accounts u JOIN user_roles r ON r.user_id = u.id
            WHERE u.id = $1 AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
              AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')) AS ok`, [accountId],
        )).rows[0]?.ok;
        if (!allowed) throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED' });
      } else {
        const me = id === FIRST_FAMILY_ID && familySqlScopeEnabled() && input.codeSharing === undefined
          ? (await tx.query<Membership>("SELECT family_id,role,person_id FROM family_memberships WHERE account_id=$1 AND family_id=$2 AND status='ACTIVE' FOR UPDATE", [accountId,id])).rows[0]
          : await this.runner(tx, accountId, id);
        if (!me) throw notFound();
        if (me.role === 'MEMBER') throw new ForbiddenException({ errorCode: 'FAMILY_ADMIN_REQUIRED', message: 'A family admin can change this' });
      }
      if (input.codeSharing !== undefined) {
        const before = (await tx.query<{ code_sharing: string }>('SELECT code_sharing FROM families WHERE id = $1', [id])).rows[0];
        if (before.code_sharing !== input.codeSharing) {
          await tx.query('UPDATE families SET code_sharing = $2, updated_at = NOW() WHERE id = $1', [id, input.codeSharing]);
          await this.audit.recordAuditIntent({ action: 'FAMILY_CODE_SHARING_CHANGED', entityType: 'FAMILY', entityId: id,
            actorId: accountId, oldValue: { codeSharing: before.code_sharing }, newValue: { codeSharing: input.codeSharing } }, tx);
        }
      }
      if (sharingOnly) return;
      const now = (await tx.query('SELECT name_nepali, name_english, origin_place FROM families WHERE id = $1', [id])).rows[0];
      const next = (key: string, field: string, length: number, before: string | null) =>
        input[key] === undefined ? before : plainName(input[key], field, length);
      const ne = next('nameNepali', 'nameNepali', FAMILY_NAME_LENGTH, now.name_nepali);
      const en = next('nameEnglish', 'nameEnglish', FAMILY_NAME_LENGTH, now.name_english);
      if (!ne && !en) throw new BadRequestException({ errorCode: 'NAME_REQUIRED', message: 'A family needs a name' });
      await tx.query('UPDATE families SET name_nepali = $2, name_english = $3, origin_place = $4, updated_at = NOW() WHERE id = $1',
        [id, ne, en, next('originPlace', 'originPlace', PLACE_LENGTH, now.origin_place)]);
      await this.audit.recordAuditIntent({
        action: 'FAMILY_RENAMED', entityType: 'FAMILY', entityId: id, actorId: accountId, actorRole: 'MEMBER', oldValue: null, newValue: {},
      }, tx);
    });
    return this.one(accountId, id);
  }

  async addAdmin(accountId: string, familyId: string, body: unknown): Promise<FamilyDetailDto> {
    const personId = this.personOf(body);
    const id = uuid(familyId, 'family');
    await this.db.transaction(async (tx) => {
      await this.owner(tx, accountId, id);
      const target = await this.memberAt(tx, id, personId);
      if (target.role !== 'MEMBER') return;
      const admins = (await tx.query("SELECT count(*)::int AS n FROM family_memberships WHERE family_id = $1 AND role = 'ADMIN' AND status = 'ACTIVE'", [id])).rows[0];
      if (admins.n >= ADMINS_PER_FAMILY) throw new ConflictException({ errorCode: 'TOO_MANY_ADMINS', message: 'This family has enough admins' });
      await this.setRole(tx, id, target.account_id, 'ADMIN');
      await this.tell(tx, FAMILY_ADMIN_ADDED, id, accountId, [target.account_id]);
    });
    return this.one(accountId, id);
  }

  /** The owner removes an admin; an admin may also step down. */
  async removeAdmin(accountId: string, familyId: string, personId: string): Promise<FamilyDetailDto> {
    const id = uuid(familyId, 'family');
    const person = uuid(personId, 'person');
    await this.db.transaction(async (tx) => {
      const me = await this.runner(tx, accountId, id);
      const self = me.person_id === person;
      if (me.role !== 'OWNER' && !self) throw new ForbiddenException({ errorCode: 'FAMILY_OWNER_REQUIRED', message: 'Only the family owner can do this' });
      const target = await this.memberAt(tx, id, person, { anyStanding: true });
      if (target.role === 'OWNER') {
        throw new ConflictException({ errorCode: 'FAMILY_HAND_OVER_FIRST', message: 'Make somebody else the owner first.' });
      }
      if (target.role !== 'ADMIN') return;
      await this.setRole(tx, id, target.account_id, 'MEMBER');
      const owner = (await tx.query("SELECT account_id FROM family_memberships WHERE family_id = $1 AND role = 'OWNER' AND status = 'ACTIVE'", [id])).rows[0];
      await this.tell(tx, FAMILY_ADMIN_REMOVED, id, accountId, [self ? owner?.account_id : target.account_id].filter(Boolean));
    });
    return this.one(accountId, id);
  }

  /** The owner stays on as an admin. */
  async handOver(accountId: string, familyId: string, body: unknown): Promise<FamilyDetailDto> {
    const personId = this.personOf(body);
    const id = uuid(familyId, 'family');
    await this.db.transaction(async (tx) => {
      const joins = familyCommonAncestorEnabled();
      // The tree lock before any row lock: a join waiting on the old owner's yes is changed below.
      if (joins) await tx.query(TREE_LOCK_SQL);
      const me = await this.runner(tx, accountId, id);
      const target = await this.memberAt(tx, id, personId);
      // Sent twice: it is already theirs, and the sender stepped down to admin.
      if (target.role === 'OWNER' && me.role !== 'MEMBER') return;
      if (me.role !== 'OWNER') throw new ForbiddenException({ errorCode: 'FAMILY_OWNER_REQUIRED', message: 'Only the family owner can do this' });
      // First down, then up: a family has one owner at every moment.
      await this.setRole(tx, id, accountId, 'ADMIN');
      await this.setRole(tx, id, target.account_id, 'OWNER');
      if (joins) await resetApprovalsOfFamily(tx, id, accountId);
      await this.tell(tx, FAMILY_OWNER_CHANGED, id, accountId, [target.account_id]);
    });
    return this.one(accountId, id);
  }

  /** Ends exactly this place; account sessions and family content remain. */
  async leave(accountId: string, familyId: string, targetAccountId = accountId): Promise<{ success: true }> {
    if (!familySqlScopeEnabled()) throw new NotFoundException();
    const id = uuid(familyId, 'family'), target = uuid(targetAccountId, 'member');
    await this.db.transaction(async tx => {
      // Same family roster lock as handover; then account, membership and person.
      await tx.query('SELECT 1 FROM families WHERE id=$1 FOR UPDATE', [id]);
      if (target !== accountId) await this.owner(tx, accountId, id);
      await tx.query('SELECT 1 FROM user_accounts WHERE id=$1 FOR UPDATE', [target]);
      const member = (await tx.query<{ person_id: string | null; role: string }>(
        "SELECT person_id,role FROM family_memberships WHERE account_id=$1 AND family_id=$2 AND status='ACTIVE' FOR UPDATE", [target,id])).rows[0];
      const waiting = (await tx.query("SELECT id FROM family_code_join_requests WHERE account_id=$1 AND family_id=$2 AND status='WAITING' FOR UPDATE", [target,id])).rows;
      if (!member && !waiting.length) throw notFound();
      if (SEVERAL_OWNER_DEFAULTS.ownerMustHandOverBeforeLeaving && member?.role === 'OWNER') throw new ConflictException({ errorCode: 'FAMILY_HAND_OVER_FIRST', message: 'Make somebody else the owner first.' });
      if (member?.person_id) {
        await tx.query('SELECT 1 FROM persons WHERE id=$1 FOR UPDATE', [member.person_id]);
        // Released/off writers have no source snapshot. Preserve the local person
        // while this membership still exists; never rewrite an existing source.
        for (const [table, actor] of [['community_posts', 'author_user_id'], ['calendar_events', 'host_user_id']]) {
          await tx.query(`UPDATE ${table} SET source_actor=jsonb_build_object('familyId',$2::uuid,'personId',$3::uuid)
            WHERE ${actor}=$1 AND family_id=$2 AND source_actor IS NULL`, [target,id,member.person_id]);
        }
        await endMembership(tx,target,member.person_id);
        await tx.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false,version=version+1,updated_at=NOW() WHERE id=$1 AND claimed_user_id=$2', [member.person_id,target]);
        await tx.query('UPDATE user_accounts SET person_id=NULL,updated_at=NOW() WHERE id=$1 AND person_id=$2', [target,member.person_id]);
      } else if (member) {
        await tx.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,role='MEMBER',ended_at=NOW(),updated_at=NOW() WHERE account_id=$1 AND family_id=$2", [target,id]);
        await syncFamilyAdminRoles(tx,target,id);
        await forgetBranchPlaces(tx,target,id);
      }
      await tx.query('DELETE FROM user_roles r USING branches b WHERE r.user_id=$1 AND r.branch_id=b.id AND b.family_id=$2', [target,id]);
      const removed = (await tx.query<{ id: string }>("UPDATE family_code_join_requests SET status='WITHDRAWN',ended_at=NOW(),updated_at=NOW() WHERE account_id=$1 AND family_id=$2 AND status='WAITING' RETURNING id", [target,id])).rows;
      // Taken out by the owner, the applicant did not end it themself.
      if (target !== accountId) await tellRequestsEnded(tx, removed.map((r) => r.id));
      await tx.query('UPDATE family_code_uses SET ended_at=COALESCE(ended_at,NOW()) WHERE account_id=$1 AND code_id IN (SELECT c.id FROM family_codes c JOIN persons p ON p.id=c.issuer_person_id WHERE p.family_id=$2)', [target,id]);
      await tx.query("UPDATE relative_invitations SET status='WITHDRAWN',decided_at=NOW(),decided_by=$1 WHERE opened_by=$1 AND status='WAITING' AND target_person_id IN (SELECT id FROM persons WHERE family_id=$2)", [target,id]);
      await tx.query("UPDATE profile_claims SET status='WITHDRAWN',updated_at=NOW(),version=version+1 WHERE claimant_user_id=$1 AND status=ANY($3::text[]) AND target_person_id IN (SELECT id FROM persons WHERE family_id=$2)", [target,id,OPEN_CLAIMS]);
    });
    return { success: true };
  }

  private personOf(body: unknown): string {
    allowedFields(body, ['personId']);
    return uuid((body as { personId?: unknown }).personId, 'personId').toLowerCase();
  }

  /** Why the account may not start a family now, or null. */
  private async refusalFor(tx: PoolClient, accountId: string): Promise<FamilyStartRefusal | null> {
    return (await this.startStatus(tx, accountId)).refused;
  }

  private async startStatus(tx: PoolClient, accountId: string): Promise<{refused: FamilyStartRefusal | null; hasAppRole: boolean}> {
    const account = (await tx.query(
      `SELECT u.person_id, u.unlinked_profile,
              EXISTS (SELECT 1 FROM user_roles WHERE user_id=u.id AND NOT family_grant AND role::text NOT IN ('VERIFIED_MEMBER','REGISTERED_USER','GUEST')) AS has_app_role,
              (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e
                 WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified,
              EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.status = 'ACTIVE') AS member,
              EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER')) AS has_role,
              EXISTS (SELECT 1 FROM profile_claims c WHERE c.claimant_user_id = u.id AND c.status = ANY($2::text[])) AS claiming,
              EXISTS (SELECT 1 FROM genealogy_change_requests q WHERE q.requester_user_id = u.id AND q.request_type = 'ADD_ME'
                        AND q.status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED')) AS asking,
              (SELECT count(*)::int FROM families f WHERE f.created_by = u.id) AS started,
              EXISTS (SELECT 1 FROM families f WHERE f.created_by = u.id AND f.created_at > NOW() - make_interval(hours => $3)) AS just_started
         FROM user_accounts u WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL`,
      [accountId, OPEN_CLAIMS, HOURS_BETWEEN_STARTS],
    )).rows[0];
    const answer = (refused: FamilyStartRefusal | null) => ({refused, hasAppRole: account?.has_app_role === true});
    if (!account?.verified) return answer('ACCOUNT_NOT_VERIFIED');
    if (!familySqlScopeEnabled() && (account.person_id || account.member || account.has_role)) return answer('ALREADY_IN_A_FAMILY');
    const stored = typeof account.unlinked_profile === 'string' ? JSON.parse(account.unlinked_profile) : account.unlinked_profile;
    if (!readPersonalProfile(stored?.personalProfile)) return answer('PROFILE_REQUIRED');
    // Whoever runs a family sees and decides for others, so only somebody known to be an adult does.
    const minor = isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal());
    if (minor === true) return answer('MINOR_NOT_ALLOWED');
    if (minor === null) return answer('ADULT_AGE_NOT_KNOWN');
    if (account.claiming || account.asking) return answer('JOIN_ALREADY_ASKED');
    if (account.started >= FAMILIES_PER_ACCOUNT) return answer('FAMILY_LIMIT_REACHED');
    if (account.just_started) return answer('FAMILY_TOO_SOON');
    return answer(null);
  }

  private async summaries(tx: PoolClient, accountId: string, familyId: string | null = null, directory = false): Promise<FamilySummaryDto[]> {
    if (familySqlScopeEnabled() && !familyId) {
      const places = (await tx.query<{family_id:string}>("SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE' ORDER BY created_at,family_id", [accountId])).rows;
      const rows: FamilySummaryDto[] = [];
      for (const place of places) rows.push(...await runFamilyRequest(() => {
        setRequestPlace({accountId,familyId:place.family_id,personId:null});
        return this.summaries(tx,accountId,place.family_id,directory);
      }));
      return rows;
    }
    if (familySqlScopeEnabled() && familyId && requestPlace()?.familyId !== familyId) return runFamilyRequest(() => {
      setRequestPlace({accountId,familyId,personId:null});
      return this.summaries(tx,accountId,familyId,directory);
    });
    // The numbers leave out whom a private branch hides from the caller (branch-wall.ts).
    const behind = await branchHidden(tx, accountId);
    const rows = (await tx.query(
      `SELECT f.picture_asset_id, ${familySqlScopeEnabled() ? `${placeVersionSql()} AS place_version, ${ownPlaceNameSql()} AS own_name, ${ownPlaceNameSql('m','en')} AS own_name_en, ${ownPlaceNameSql('m','ne')} AS own_name_ne, ${placeAssignmentsSql()} AS assignments,` : ''} f.code_sharing, ${familyCodeAdminSql('$1', 'f.id')} AS sharing_admin,
              EXISTS (SELECT 1 FROM user_roles sr WHERE sr.user_id = $1 AND sr.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')) AS main_admin, f.id, f.name_nepali, f.name_english, f.origin_place, f.created_at, m.role, m.person_id,
              COALESCE(m.person_id = u.person_id, FALSE) AS active,
              (SELECT count(*)::int FROM family_memberships o WHERE o.family_id = f.id AND o.status = 'ACTIVE' AND NOT (o.account_id = ANY($3::uuid[]))) AS members,
              (SELECT count(*)::int FROM persons p WHERE p.family_id = f.id AND p.is_archived = FALSE AND NOT (p.id = ANY($4::uuid[]))) AS people
         FROM family_memberships m JOIN families f ON f.id = m.family_id JOIN user_accounts u ON u.id = m.account_id
        WHERE m.account_id = $1 AND m.status = 'ACTIVE' AND f.status = 'ACTIVE' AND ($2::uuid IS NULL OR f.id = $2::uuid)
        ORDER BY active DESC, f.created_at, f.id`,
      [accountId, familyId, behind.accounts, behind.persons],
    )).rows;
    const reviews = new Set<string>();
    for (const r of rows) {
      if (r.role === 'MEMBER' && await looksAfterPrivateBranch(tx, accountId, r.id)) reviews.add(r.id);
    }
    return rows.map((r) => ({
      ...(reviews.has(r.id) ? { reviewsRequests: true } : {}),
      codeSharing: r.code_sharing, mayShareCode: r.code_sharing === 'EVERYBODY' || r.sharing_admin,
      canEditCodeSharing: r.id === FIRST_FAMILY_ID ? r.main_admin : r.role !== 'MEMBER',
      ...(directory ? {pictureUrl:familyPictureUrl(r.id,r.picture_asset_id)} : {}),
      ...(directory && familySqlScopeEnabled() ? {placeVersion:r.place_version, ownName:r.own_name, ownNameEnglish:r.own_name_en, ownNameNepali:r.own_name_ne, placeRole: !r.person_id ? 'WAITING' as const : r.role !== 'MEMBER' ? r.role : r.assignments.some((a:{role:string})=>a.role==='BRANCH_ADMIN') ? 'BRANCH_ADMIN' as const : 'MEMBER' as const, visiblePeopleCount:null, rights: { owner:r.role==='OWNER', admin:r.role==='ADMIN', assignments:r.assignments }} : {}),
      familyId: r.id, nameNepali: r.name_nepali, nameEnglish: r.name_english, originPlace: r.origin_place, role: r.role,
      isActive: r.active, personId: r.person_id, memberCount: r.members, peopleCount: r.people, createdAt: new Date(r.created_at).toISOString(),
    }));
  }

  /**
   * The caller's membership of a family that is run by its own admins, with the family's row held so that changes
   * of who runs it take turns. The first family is run by the app-wide roles, as before.
   */
  private async runner(tx: PoolClient, accountId: string, familyId: string): Promise<Membership> {
    await tx.query('SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [familyId]);
    const me = (await tx.query<Membership>(
      "SELECT family_id, role, person_id FROM family_memberships WHERE account_id = $1 AND family_id = $2 AND status = 'ACTIVE' FOR UPDATE",
      [accountId, familyId],
    )).rows[0];
    if (!me) throw notFound();
    if (familyId === FIRST_FAMILY_ID) {
      throw new ConflictException({ errorCode: 'FIRST_FAMILY_MANAGED_ELSEWHERE', message: 'This family is run by the app’s main admins' });
    }
    return me;
  }

  private async owner(tx: PoolClient, accountId: string, familyId: string): Promise<void> {
    if ((await this.runner(tx, accountId, familyId)).role !== 'OWNER') {
      throw new ForbiddenException({ errorCode: 'FAMILY_OWNER_REQUIRED', message: 'Only the family owner can do this' });
    }
  }

  /** The member who is that person here. A new admin or owner must be an adult with a working account. */
  private async memberAt(tx: PoolClient, familyId: string, personId: string, options: { anyStanding?: boolean } = {}) {
    const found = (await tx.query<{ account_id: string; role: FamilyRole; usable: boolean; living: boolean; minor: boolean }>(
      `SELECT m.account_id, m.role, (u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL) AS usable,
              p.living_status = 'LIVING' AND p.is_archived = FALSE AS living, p.is_minor_protected AS minor
         FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id JOIN persons p ON p.id = m.person_id
        WHERE m.family_id = $1 AND m.person_id = $2 AND m.status = 'ACTIVE' FOR UPDATE OF m`,
      [familyId, personId],
    )).rows[0];
    if (!found || (!options.anyStanding && (!found.usable || !found.living))) {
      throw new ConflictException({ errorCode: 'NOT_A_MEMBER_ACCOUNT', message: 'This person has not joined with their own account.' });
    }
    if (!options.anyStanding && found.role === 'MEMBER' &&
        (found.minor || isMinor((await loadAccountBirthDate(tx, found.account_id)).birthDate, todayInNepal()) !== false)) {
      throw refusal('MINOR_NOT_ALLOWED');
    }
    return found;
  }

  private async setRole(tx: PoolClient, familyId: string, accountId: string, role: FamilyRole): Promise<void> {
    await tx.query('UPDATE family_memberships SET role = $3, updated_at = NOW() WHERE family_id = $1 AND account_id = $2', [familyId, accountId, role]);
    await syncFamilyAdminRoles(tx, accountId, familyId);
  }

  private async tell(tx: PoolClient, action: string, familyId: string, actorId: string, recipientIds: string[]): Promise<void> {
    await this.audit.recordAuditIntent({
      action, entityType: 'FAMILY', entityId: familyId, actorId, actorRole: 'MEMBER', oldValue: null, newValue: { recipientIds },
    }, tx);
  }
}
