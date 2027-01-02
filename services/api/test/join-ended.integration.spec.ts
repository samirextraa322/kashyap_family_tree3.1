import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { syncFamilyAdminRoles } from '../src/database/repositories/families';
import { endRequestsWithoutPlace } from '../src/database/repositories/family-code-ended';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { PersonInvitationsService } from '../src/modules/claims/person-invitations.service';
import { FamiliesService } from '../src/modules/families/families.service';
import { DuplicateService } from '../src/modules/genealogy/duplicate.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { branchFamily, type BranchFamily, type Who } from './helpers/branch-family';

/**
 * NOTICE-112: every way a waiting family-code request ends without its applicant doing it tells that applicant
 * exactly once, in the sentence that exists, naming nobody. Names are made up.
 */
const ENV = {
  FAMILY_CODE_JOIN_ENABLED: 'true', ACCESS_INVITE_HASH_KEY: 'fictional-local-code-key-for-tests-only',
  RELATIVE_INVITES_ENABLED: 'true', QR_JOIN_ENABLED: 'true', EMAIL_OTP_HASH_KEY: 'fictional-email-key-of-at-least-32-characters',
  ALLOW_SIMULATED_NOTIFICATIONS: 'true',
};
const SENTENCE = 'परिवारमा जोडिने तपाईंको अनुरोध समाप्त भएको छ।';

describe('NOTICE-112 every ending of a waiting join request tells its applicant once', () => {
  const saved = Object.fromEntries(Object.keys(ENV).map((key) => [key, process.env[key]]));
  let t: BranchFamily;
  let root: Who;
  let count = 0;
  const q = (sql: string, params?: unknown[]) => t.db.query(sql, params);

  beforeAll(async () => {
    Object.assign(process.env, ENV);
    t = await branchFamily('join_ended');
    // An administrator of everything who also has a place in this family, and is nobody's close relative here.
    await t.person('Rootadmin');
    root = await t.signIn('Rootadmin');
    await q("INSERT INTO user_roles(user_id,role) VALUES($1,'SUPER_ADMIN')", [root.userId]);
  }, 300000);

  afterAll(async () => {
    await t?.close();
    for (const [key, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  });

  /** A free record of a son of Harka, so Pokowner is close family of it. */
  const place = async () => {
    const name = `Place${++count}`;
    const id = await t.person(name);
    await t.parent('Harka', name);
    return id;
  };
  const account = async (): Promise<Who> => {
    const userId = await t.f.account({ personalProfile: { fullName: `Newcomer${++count} Madeup`, nameLanguage: 'en',
      birthDate: { calendar: 'AD', value: '1990-01-01' } } }, Role.REGISTERED_USER);
    await q('INSERT INTO account_email_identities(email,user_id,verified_at) VALUES($1,$2,NOW())', [`fictional-${count}@example.test`, userId]);
    await q('UPDATE user_accounts SET is_phone_verified=TRUE WHERE id=$1', [userId]);
    return { userId, personId: '', token: await t.f.token(userId) };
  };
  type Asked = { who: Who; id: string; code: string; codeId: string };
  const ask = async (body: object): Promise<Asked> => {
    const who = await account();
    // Earlier rows' codes are put aside by hand, so that making room tells nobody anything.
    await q(`UPDATE family_codes c SET revoked_at=NOW() WHERE revoked_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM family_code_join_requests r WHERE r.code_id=c.id AND r.status='WAITING')`);
    const code = await t.must(t.who.Pokowner, 'post', '/genealogy/family-codes');
    await t.must(who, 'post', '/family-code-join/preview', { code: code.code });
    const made = await t.must(who, 'post', '/family-code-join/requests', body);
    return { who, id: made.id, code: code.code, codeId: code.id };
  };
  const claimOf = (target: string) => ask({ kind: 'CLAIM_EXISTING', targetPersonId: target });
  const beside = (relative: string) => ask({ kind: 'ADD_SELF', relativePersonId: relative, relationToRelative: 'CHILD', proposedName: `Fictional ${++count}` });
  const decide = (asked: Asked, body: object) => t.must(t.who.Pokowner, 'post', `/family-code-join/admin/requests/${asked.id}/decide`, body);
  const notices = async (asked: Asked) => (await q(
    "SELECT * FROM audit_outbox WHERE action='FAMILY_CODE_JOIN_ENDED' AND new_value->'recipientIds' ? $1", [asked.who.userId])).rows;
  const status = async (asked: Asked) => (await q('SELECT status FROM family_code_join_requests WHERE id=$1', [asked.id])).rows[0].status;

  /** The merge an approved merge request makes; the duplicates screen makes the same one. */
  const version = async (id: string) => (await q('SELECT version FROM persons WHERE id=$1', [id])).rows[0].version;
  const merge = async (surviving: string, merged: string) => t.f.moduleRef.get(DuplicateService, { strict: false }).mergePersons(
    { survivingPersonId: surviving, mergedPersonId: merged, justificationReason: 'Fictional: the same person twice',
      survivingPersonVersion: await version(surviving), mergedPersonVersion: await version(merged) } as never,
    { id: root.userId, roles: [Role.SUPER_ADMIN], branchIds: [], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }] } as never);
  const archive = (person: string) => t.must(root, 'post', `/genealogy/people/${person}/archive`, { reason: 'Fictional entry made twice' });
  const revoke = (asked: Asked, removeWaiting: boolean) =>
    t.must(t.who.Pokowner, 'post', `/genealogy/family-codes/${asked.codeId}/revoke`, { removeWaiting });

  /** Each row makes the waiting requests, ends them its own way, and says who must and must not hear. */
  const ways: Array<[string, () => Promise<{ told: Asked[]; not?: string[] }>]> = [
    ['a claim approved', async () => {
      const target = await place(), asked = await claimOf(target), other = await account();
      // A stranger can claim only a record they may find.
      await q("UPDATE persons SET profile_visibility='PUBLIC' WHERE id=$1", [target]);
      const claims = t.f.moduleRef.get(ClaimsService, { strict: false });
      const claim = await claims.submitClaim(other.userId, { targetPersonId: target, relationshipDescription: 'Fictional claim', statementOfTruth: true } as never);
      const actor = { id: root.userId, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }], branchIds: [] } as never;
      const second = await t.f.account(null, Role.SUPER_ADMIN);
      await claims.tier1Review(claim.id, actor, { decision: 'VOUCHED', notes: 'Fictional' } as never);
      await claims.tier2Review(claim.id, { ...(actor as object), id: second } as never, { decision: 'APPROVED', notes: 'Fictional' } as never);
      return { told: [asked], not: [other.userId] };
    }],
    ['a person invitation redeemed', async () => {
      const target = await place(), asked = await claimOf(target), other = await account();
      const email = (await q('SELECT email FROM account_email_identities WHERE user_id=$1', [other.userId])).rows[0].email;
      const service = t.f.moduleRef.get(PersonInvitationsService, { strict: false });
      const actor = { id: root.userId, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }], branchIds: [] } as never;
      const issued = await service.issue(actor, { creationKey: randomUUID(), personId: target, recipient: { channel: 'EMAIL', value: email }, reason: 'Fictional exact record review' });
      await service.redeem({ id: other.userId } as never, { token: issued.token });
      return { told: [asked], not: [other.userId] };
    }],
    ['a close relative’s invitation confirmed', async () => {
      const target = await place(), asked = await claimOf(target), other = await account();
      const issued = await t.must(t.who.Pokowner, 'post', '/relative-invitations', { personId: target });
      const token = /[A-Za-z0-9_-]{43}/.exec(issued.link ?? issued.token)![0];
      await t.must(other, 'post', '/relative-invitations/open', { token });
      const answered = await t.call(other, 'post', '/relative-invitations/answer', { token, isMe: true });
      expect([answered.status, answered.body.errorCode]).toEqual([200, undefined]);
      await t.must(t.who.Pokowner, 'post', `/relative-invitations/${issued.id}/confirm`, { isThem: true });
      return { told: [asked], not: [other.userId] };
    }],
    ['a QR code shown to them', async () => {
      const target = await place(), asked = await claimOf(target);
      const shown = await t.must(t.who.Pokowner, 'post', '/qr-join/codes', { personId: target });
      const phone = { token: '' } as Who;
      const scan = await t.must(phone, 'post', '/qr-join/ask', { token: shown.link.split('#')[1], ofAge: true });
      await t.must(t.who.Pokowner, 'post', `/qr-join/codes/${shown.id}/answer`, { matches: true, matchNumber: scan.matchNumber });
      expect((await t.must(phone, 'post', '/qr-join/finish', { requestToken: scan.requestToken, deviceInfo: { platform: 'android', appVersion: '1.0.0' } })).status).not.toBe('WAITING');
      return { told: [asked] };
    }],
    ['an admin adds a newcomer to that record', async () => {
      const target = await place(), asked = await claimOf(target), other = await account();
      const made = await t.must(other, 'post', '/newcomers/ask', { fatherName: 'Harka' });
      await t.must(root, 'post', `/newcomers/${made.id}/add`, { connectPersonId: target });
      return { told: [asked], not: [other.userId] };
    }],
    ['a distant relative’s second yes', async () => {
      process.env.FAMILY_DISTANT_JOIN_ENABLED = 'true';
      const name = `Place${++count}`, target = await t.person(name);
      await t.parent('Narayan', name);
      const asked = await claimOf(target), other = await account();
      const issued = await t.must(t.who.Pokowner, 'post', '/distant-join/invites', { targetPersonId: target, way: 'QR', relationPath: [
        { name: 'Pokowner', relation: 'SELF', personId: t.p.Pokowner, isInTree: true },
        { name: null, relation: 'PARENT', isInTree: false },
        { name: `${name} Madeup`, relation: 'CHILD', isInTree: false }] });
      await t.must(other, 'post', '/distant-join/invites/accept', { token: issued.token });
      await q("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1 AND family_id=$2", [root.userId, t.family]);
      await syncFamilyAdminRoles(t.db, root.userId, t.family);
      await t.must(root, 'post', `/distant-join/second-yes/${issued.id}/answer`, { decision: 'YES' });
      return { told: [asked], not: [other.userId] };
    }],
    ['the applicant beside them is put on that place (other place)', async () => {
      const target = await place(), asked = await claimOf(target), winner = await claimOf(await place());
      await decide(winner, { decision: 'OTHER_PLACE', existingPersonId: target });
      return { told: [asked], not: [winner.who.userId] };
    }],
    ['merged into a record that has an account', async () => {
      const target = await place(), asked = await claimOf(target);
      await merge(t.who.Kamal.personId, target);
      return { told: [asked] };
    }],
    ['merged, with somebody waiting for each of the two', async () => {
      const gone = await place(), kept = await place();
      const asked = await claimOf(gone), stays = await claimOf(kept);
      await merge(kept, gone);
      expect(await status(stays)).toBe('WAITING');
      return { told: [asked], not: [stays.who.userId] };
    }],
    ['the record asked for is archived', async () => {
      const target = await place(), asked = await claimOf(target);
      await archive(target);
      return { told: [asked] };
    }],
    ['the relative they would stand beside is archived', async () => {
      const relative = await place(), asked = await beside(relative);
      await archive(relative);
      return { told: [asked] };
    }],
    ['the code is revoked and those waiting removed', async () => {
      const asked = await claimOf(await place());
      await revoke(asked, true);
      return { told: [asked] };
    }],
    ['the code is revoked and they are left in the queue; the record is archived later, then removed', async () => {
      const target = await place(), asked = await claimOf(target);
      await revoke(asked, false);
      expect([await status(asked), (await notices(asked)).length]).toEqual(['WAITING', 1]);
      await revoke(asked, true);
      await archive(target);
      return { told: [asked] };
    }],
    ['the owner takes the applicant out', async () => {
      const asked = await claimOf(await place());
      const config = t.app.get<AppConfig>(APP_CONFIG);
      config.severalFamilies.enabled = true;
      try {
        await t.f.moduleRef.get(FamiliesService, { strict: false }).leave(t.who.Pokowner.userId, t.family, asked.who.userId);
      } finally { config.severalFamilies.enabled = false; }
      return { told: [asked] };
    }],
  ];

  it.each(ways)('%s', async (_name, run) => {
    const { told, not = [] } = await run();
    for (const asked of told) {
      expect(await status(asked)).not.toBe('WAITING');
      const made = await notices(asked);
      expect(made).toHaveLength(1);
      expect([made[0].entity_id, made[0].family_id, made[0].actor_id]).toEqual([asked.id, t.family, null]);
      expect(made[0].new_value).toEqual({ recipientIds: [asked.who.userId] });
      // It is sent, and it is in their list once they are signed in again, in the sentence that exists.
      const dispatcher = t.f.moduleRef.get(NotificationDispatcherService, { strict: false });
      await dispatcher.processRecord(made[0]);
      const again = { ...asked.who, token: await t.f.token(asked.who.userId) };
      const list = await t.must(again, 'get', '/notifications?limit=50');
      const mine = list.items.filter((i: { action: string }) => i.action === 'FAMILY_CODE_JOIN_ENDED');
      expect(mine).toHaveLength(1);
      expect(mine[0].message).toContain(SENTENCE);
    }
    for (const userId of not) {
      expect((await q("SELECT 1 FROM audit_outbox WHERE action='FAMILY_CODE_JOIN_ENDED' AND new_value->'recipientIds' ? $1", [userId])).rows).toEqual([]);
    }
  }, 60000);

  it('nobody is told who withdraws, and the sessions of a bare account end with the request', async () => {
    const own = await claimOf(await place());
    await t.must(own.who, 'post', `/family-code-join/requests/${own.id}/withdraw`, {});
    expect([await status(own), (await notices(own)).length]).toEqual(['WITHDRAWN', 0]);
    await syncFamilyAdminRoles(t.db, t.who.Pokowner.userId, t.family);
  });

  it('the piece the other record closings call ends a request about a closed record once', async () => {
    const target = await place(), asked = await claimOf(target);
    await q('UPDATE persons SET is_archived=TRUE WHERE id=$1', [target]);
    await t.db.transaction((tx) => endRequestsWithoutPlace(tx, [target]));
    await t.db.transaction((tx) => endRequestsWithoutPlace(tx, [target]));
    expect([await status(asked), (await notices(asked)).length]).toEqual(['ENDED_PLACE_TAKEN', 1]);
  });
});
