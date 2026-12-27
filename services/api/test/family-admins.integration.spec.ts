import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { issuerCap } from '../src/modules/auth/access-invites/access-invite.policy';
import { ErrorCode, Role } from '@kashyap/contracts';
import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';

/**
 * Two families started through the app, B and C, beside the first family A with its Super Admin. Each power of a
 * family admin is tried in their own family and in another. Every name is made up; A's carry "Zal".
 */
describe('A family’s own admins', () => {
  let t: StartedFamilies;
  let owner: Who, admin: Who, member: Who, other: Who;
  let chief: Who;
  let B: string, branchB: string, C: string;
  const zal: Record<string, string> = {};
  const soon = () => new Date(Date.now() + 5 * 86_400_000).toISOString();
  const row = async (sql: string, params: unknown[]) => (await t.db.query(sql, params)).rows[0];

  beforeAll(async () => {
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-family-admins-key-32-bytes!';
    t = await startedFamilies('family_admins_test');
    // Family A, the first family, with its Super Admin.
    const c = await t.f.member('ZalChief Zalkul');
    await t.db.query('UPDATE user_roles SET role=$2, branch_id=NULL WHERE user_id=$1', [c.userId, Role.SUPER_ADMIN]);
    await t.db.query("INSERT INTO family_memberships (account_id, family_id, person_id, role) SELECT $1, family_id, id, 'OWNER' FROM persons WHERE id=$2", [c.userId, c.personId]);
    chief = { ...c, token: await t.f.token(c.userId) };
    zal.person = await t.f.person('ZalElder Zalkul');

    const b = await t.start('Bimala Madeup', 'Bemba family');
    owner = b.who; B = b.family; branchB = b.branch;
    member = await t.member(branchB, 'Mohan Madeup');
    admin = await t.member(branchB, 'Asmita Madeup');
    // Kin, so that they see each other; Asmita is nobody's close relative and may check the others.
    await t.parent(owner.personId, member.personId);
    await t.must(owner, 'post', `/families/${B}/admins`, { personId: admin.personId });
    const c2 = await t.start('Chitra Madeup', 'Other family');
    other = c2.who; C = c2.family;

    zal.event = (await t.must(chief, 'post', '/calendar/events', { title: 'ZalEvent', description: 'ZalDetails', location: 'ZalPlace', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: soon(), reminderOffsets: [] })).id;
    zal.post = (await t.must(chief, 'post', '/community/posts', { title: 'ZalPost', content: 'ZalContent', category: 'DISCUSSION' })).id;
    zal.notice = (await t.must(chief, 'post', '/notifications/broadcasts', { requestId: randomUUID(), title: 'ZalNotice', body: 'ZalBody', scope: 'ALL' })).id;
  }, 180000);
  afterAll(async () => { await t?.close(); });

  const addition = (from: Who, name: string) => t.must(from, 'post', '/change-requests',
    { type: 'ADD_CHILD', targetPersonId: from.personId, reason: 'Adding my child', proposedChanges: { primaryNameEnglish: name } });

  it('shows the owner everybody who can be made an admin or the next owner, kin or not, and nobody of another family', async () => {
    const listed = await t.must(owner, 'get', '/genealogy/search?page=1&limit=50');
    expect(listed.hasMore).toBe(false);
    const joined = listed.items.filter((p: { isClaimed: boolean }) => p.isClaimed).map((p: { id: string }) => p.id);
    expect(joined.sort()).toEqual([owner.personId, admin.personId, member.personId].sort());
    expect(JSON.stringify(listed)).not.toContain('Zal');
  });

  it('approves additions and corrections of their own family, and of no other', async () => {
    const asked = await addition(member, 'Kiran Madeup');
    expect(asked.status).toBe('PENDING');
    const approve = (who: Who) => t.call(who, 'post', `/change-requests/${asked.id}/review`, { status: 'APPROVED', notes: 'Checked by the family' });
    expect((await approve(other)).status).toBe(404);
    expect((await approve(chief)).status).toBe(404);
    expect((await approve(member)).status).toBe(403);
    const done = await approve(admin);
    expect([done.status, done.body.status ?? done.body]).toEqual([201, 'APPROVED']);
    expect(await row('SELECT p.family_id FROM parent_links l JOIN persons p ON p.id=l.child_id WHERE l.parent_id=$1', [member.personId])).toEqual({ family_id: B });
    // Their own request is never theirs to decide.
    const own = await addition(admin, 'Sabin Madeup');
    expect((await t.call(admin, 'post', `/change-requests/${own.id}/review`, { status: 'APPROVED', notes: 'Mine' })).status).toBe(403);
  });

  it('gives a “this is me” its two checks by two admins of that family', async () => {
    const target = await t.person(branchB, 'Niraj Madeup');
    const who = await t.newcomer('Niraj Madeup');
    const claim = (await row(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'PENDING_TIER1','That is me',TRUE) RETURNING id`, [target, who.userId])).id as string;
    const tier1 = (by: Who) => t.call(by, 'post', `/claims/${claim}/tier1-review`, { decision: 'VOUCHED', notes: 'I know them well' });
    const tier2 = (by: Who) => t.call(by, 'post', `/claims/${claim}/tier2-review`, { decision: 'APPROVED', notes: 'Agreed by the family' });
    expect((await tier1(other)).status).toBe(404);
    expect((await tier1(owner)).status).toBeLessThan(300);
    expect((await tier2(other)).status).toBe(404);
    expect((await tier2(chief)).status).toBe(404);
    expect((await tier2(member)).status).toBe(403);
    expect((await tier2(owner)).body.errorCode).toBe(ErrorCode.SEPARATION_OF_DUTIES_VIOLATION);
    expect((await tier2(admin)).status).toBeLessThan(300);
    expect(await row('SELECT person_id FROM user_accounts WHERE id=$1', [who.userId])).toEqual({ person_id: target });
  });

  it('a family admin has no final word on a claim of the first family', async () => {
    const target = await t.f.person('ZalClaimed Zalkul');
    const claim = (await row(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'PENDING_TIER2','ZalClaim',TRUE) RETURNING id`, [target, (await t.newcomer('ZalNew Zalkul')).userId])).id as string;
    for (const who of [owner, admin]) {
      expect((await t.call(who, 'post', `/claims/${claim}/tier2-review`, { decision: 'APPROVED', notes: 'Trying' })).status).toBe(404);
      expect((await t.call(who, 'get', `/claims/${claim}/disputes`)).status).toBe(404);
    }
  });

  it('decides disputes about claims of their own family', async () => {
    const target = await t.person(branchB, 'Disputed Madeup');
    const claimant = await t.newcomer('Disputer Madeup');
    const claim = (await row(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'DISPUTED','Mine',TRUE) RETURNING id`, [target, claimant.userId])).id as string;
    const dispute = (await row("INSERT INTO claim_disputes(claim_id,disputant_user_id,reason,status) VALUES($1,$2,'Not them','OPEN') RETURNING id", [claim, member.userId])).id as string;
    expect((await t.call(other, 'get', `/claims/${claim}/disputes`)).status).toBe(404);
    expect((await t.call(member, 'get', `/claims/${claim}/disputes`)).status).toBe(403);
    expect((await t.must(admin, 'get', `/claims/${claim}/disputes`))).toHaveLength(1);
    const resolve = (by: Who) => t.call(by, 'post', `/claims/disputes/${dispute}/resolve`, { decision: 'DISMISSED', notes: 'Looked at it' });
    expect((await resolve(other)).status).toBe(404);
    expect((await resolve(member)).status).toBe(403);
    expect((await resolve(admin)).status).toBeLessThan(300);
  });

  it('moderates posts for the whole family, and reports of them', async () => {
    const post = await t.must(member, 'post', '/community/posts', { title: 'Tea', content: 'Tea on Saturday', category: 'DISCUSSION' });
    expect((await row('SELECT status FROM community_posts WHERE id=$1', [post.id]))).toEqual({ status: 'PENDING' });
    const moderate = async (by: Who, decision = 'PUBLISHED') => t.call(by, 'post', `/community/posts/${post.id}/moderate`,
      { decision, notes: 'Family check', version: (await row('SELECT version FROM community_posts WHERE id=$1', [post.id])).version });
    const waiting = async (by: Who) => (await t.must(by, 'get', '/audit/attention')).items.find((i: { key: string }) => i.key === 'posts')?.count ?? 0;
    expect([await waiting(admin), await waiting(other)]).toEqual([1, 0]);
    expect((await moderate(other)).status).toBe(404);
    expect((await moderate(chief)).status).toBe(404);
    expect((await t.call(member, 'get', '/community/posts?queue=true')).status).toBe(403);
    expect((await t.must(other, 'get', '/community/posts?queue=true')).map((p: { id: string }) => p.id)).not.toContain(post.id);
    expect((await t.must(admin, 'get', '/community/posts?queue=true')).map((p: { id: string }) => p.id)).toContain(post.id);
    expect((await moderate(admin)).status).toBeLessThan(300);
    await t.must(owner, 'post', `/community/posts/${post.id}/flag`, { reason: 'Please look at this' });
    expect((await t.must(admin, 'get', `/community/posts/${post.id}/reports`)).reports.items).toHaveLength(1);
    expect((await moderate(owner, 'REJECTED')).status).toBe(403); // their own report
    expect((await moderate(admin, 'REJECTED')).status).toBeLessThan(300);
  });

  it('manages the family’s events and what is reported about them', async () => {
    const event = await t.must(member, 'post', '/calendar/events', { title: 'Picnic', description: 'By the river', location: 'Dharan', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: soon(), reminderOffsets: [] });
    const cancel = async (by: Who) => t.call(by, 'post', `/calendar/events/${event.id}/cancel`,
      { version: (await row('SELECT version FROM calendar_events WHERE id=$1', [event.id])).version, reason: 'Rain' });
    await t.must(owner, 'post', `/calendar/events/${event.id}/report`, { reason: 'This looks like spam' });
    const reports = async (by: Who) => (await t.must(by, 'get', '/calendar/content-reports')).items as { id: string; eventId: string }[];
    expect((await reports(other)).map((r) => r.eventId)).not.toContain(event.id);
    const found = (await reports(admin)).find((r) => r.eventId === event.id)!;
    expect(found).toBeDefined();
    const resolve = (by: Who) => t.call(by, 'post', `/calendar/content-reports/${found.id}/resolve`, { decision: 'DISMISSED' });
    expect((await resolve(other)).status).toBe(404);
    expect((await resolve(admin)).status).toBeLessThan(300);
    expect((await cancel(other)).status).toBe(404);
    expect((await cancel(chief)).status).toBe(404);
    expect((await cancel(admin)).status).toBeLessThan(300);
  });

  it('sends notices to their own family only', async () => {
    const send = (by: Who, extra: object = {}) => t.call(by, 'post', '/notifications/broadcasts', { requestId: randomUUID(), title: 'Gathering', body: 'At home', scope: 'ALL', ...extra });
    expect((await send(member)).status).toBe(403);
    expect((await send(admin, { familyId: C })).status).toBeGreaterThanOrEqual(400);
    const sent = await send(admin);
    expect(sent.status).toBeLessThan(300);
    const told = (await t.db.query('SELECT user_id FROM notification_broadcast_recipients WHERE broadcast_id=$1', [sent.body.id])).rows.map((r) => r.user_id);
    expect(told).toContain(member.userId);
    for (const outsider of [other.userId, chief.userId]) expect(told).not.toContain(outsider);
  });

  it('decides about reported chat messages of their own family only', async () => {
    const chat = (await t.must(member, 'post', '/chat/conversations', { type: 'DIRECT', personId: owner.personId })).id;
    const message = (await t.must(member, 'post', `/chat/conversations/${chat}/messages`, { content: 'Rude words', clientMessageId: randomUUID() })).id;
    const report = (await t.must(owner, 'post', `/chat/conversations/${chat}/messages/${message}/report`, { reason: 'Rude' })).id;
    for (const who of [other, chief]) {
      expect((await t.call(who, 'get', '/chat/reports')).body.map?.((r: { id: string }) => r.id) ?? []).not.toContain(report);
      expect((await t.call(who, 'post', `/chat/reports/${report}/resolve`, { decision: 'REMOVED', note: 'Gone' })).status).toBe(404);
    }
    expect((await t.call(member, 'get', '/chat/reports')).status).toBe(403);
    expect((await t.call(owner, 'post', `/chat/reports/${report}/resolve`, { decision: 'DISMISSED', note: 'Own report' })).status).toBe(403);
    expect((await t.must(admin, 'get', '/chat/reports')).map((r: { id: string }) => r.id)).toContain(report);
    expect((await t.call(admin, 'post', `/chat/reports/${report}/resolve`, { decision: 'REMOVED', note: 'Removed' })).status).toBeLessThan(300);
  });

  it('invites people into their own family, under the ordinary monthly limit', async () => {
    const made = await t.must(admin, 'post', '/auth/access-invites', { channel: 'sms', destination: '+9779841999002' });
    expect(await row('SELECT family_id FROM access_invites WHERE id=$1', [made.id])).toEqual({ family_id: B });
    const roles = [Role.VERIFIED_MEMBER, Role.BRANCH_ADMIN];
    expect(issuerCap({ roles, roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: branchB, familyId: B }] } as never)).not.toBeNull();
    expect(issuerCap({ roles, roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: branchB }] } as never)).toBeNull();
  });

  it('says who also has a task in the app itself, and not that running a family is one', async () => {
    expect((await t.must(owner, 'get', '/families/mine')).hasAppRole).toBeUndefined();
    expect((await t.must(chief, 'get', '/families/mine')).hasAppRole).toBe(true);
  });

  it('asks a family admin for no authenticator and no hourly sign-in', async () => {
    await t.db.query("UPDATE user_sessions SET authenticated_at = NOW() - INTERVAL '5 hours' WHERE user_id = ANY($1)", [[owner.userId, admin.userId]]);
    expect((await t.call(owner, 'get', '/families/mine')).status).toBe(200);
    expect((await t.call(admin, 'get', '/change-requests')).status).toBe(200);
  });

  it('gives a family’s admins nothing of another family and nothing app-wide', async () => {
    const appWide = ['/audit', '/audit/delivery', '/audit/integrity', '/admin/members', '/admin/removal-requests',
      '/analytics/daily', '/analytics/how-it-is-going', '/admin/retention/status', '/newcomers/empty-tree'];
    for (const who of [owner, admin]) {
      for (const url of appWide) {
        const res = await t.call(who, 'get', url);
        expect([url, [401, 403, 404].includes(res.status), res.text.includes('Cannot GET')]).toEqual([url, true, false]);
      }
      for (const url of [`/genealogy/people/${zal.person}`, `/calendar/events/${zal.event}`, `/community/posts/${zal.post}`, `/notifications/broadcasts/${zal.notice}`,
        `/families/${C}`]) expect([url, (await t.call(who, 'get', url)).status]).toEqual([url, 404]);
      for (const url of ['/genealogy/search?q=Zal', '/community/posts', '/community/posts?queue=true', '/calendar/events', '/calendar/content-reports',
        '/notifications/broadcasts', '/change-requests', '/claims', '/chat/reports', '/chat/conversations', '/auth/access-invites/mine', '/audit/dashboard', '/audit/attention',
        '/admin/missing-details', '/genealogy/branches', '/notifications']) {
        const res = await t.call(who, 'get', url);
        // A route that is not there would hold nothing whatever the rules were.
        expect([url, /Zal[A-Z]/.test(res.text), res.status < 500, res.text.includes('Cannot GET')]).toEqual([url, false, true, false]);
      }
    }
  });

  it('keeps the app’s main admins out of a family by default', async () => {
    for (const url of [`/families/${B}`, `/genealogy/people/${owner.personId}`]) expect((await t.call(chief, 'get', url)).status).toBe(404);
    expect((await t.must(chief, 'get', '/families/mine')).families.map((f: { familyId: string }) => f.familyId)).not.toContain(B);
    for (const url of ['/genealogy/search?q=Bimala', '/community/posts', '/community/posts?queue=true', '/calendar/events', '/notifications/broadcasts', '/change-requests', '/claims', '/audit', '/admin/members']) {
      const res = await t.call(chief, 'get', url);
      expect([url, /Bimala|Asmita|Mohan|Bemba/.test(res.text), res.status < 500]).toEqual([url, false, true]);
    }
  });

  it('lets only the owner choose admins, only of their own members, and tells the person', async () => {
    const add = (by: Who, family: string, personId: string) => t.call(by, 'post', `/families/${family}/admins`, { personId });
    expect((await add(admin, B, member.personId)).body.errorCode).toBe('FAMILY_OWNER_REQUIRED');
    expect((await add(other, B, member.personId)).status).toBe(404);
    expect((await add(owner, B, other.personId)).status).toBe(409);
    expect((await add(owner, B, await t.person(branchB, 'NoAccount Madeup'))).body.errorCode).toBe('NOT_A_MEMBER_ACCOUNT');
    const young = await t.member(branchB, 'Young Madeup', `${new Date().getFullYear() - 10}-01-01`);
    expect((await add(owner, B, young.personId)).body.errorCode).toBe('MINOR_NOT_ALLOWED');

    const second = await t.member(branchB, 'Second Madeup');
    expect((await t.call(second, 'get', '/change-requests?queue=true')).status).toBeGreaterThanOrEqual(200);
    expect((await add(owner, B, second.personId)).status).toBe(200);
    expect((await t.must(second, 'get', `/families/${B}`)).role).toBe('ADMIN');
    const told = await row("SELECT new_value FROM audit_outbox WHERE action='FAMILY_ADMIN_ADDED' AND actor_id=$1 ORDER BY created_at DESC LIMIT 1", [owner.userId]);
    expect(told.new_value.recipientIds).toEqual([second.userId]);
    expect((await t.call(admin, 'delete', `/families/${B}/admins/${second.personId}`)).status).toBe(403);
    expect((await t.call(admin, 'delete', `/families/${B}/admins/${owner.personId}`)).status).toBe(403);
    expect((await t.call(owner, 'delete', `/families/${B}/admins/${owner.personId}`)).body.errorCode).toBe('FAMILY_HAND_OVER_FIRST');
    expect((await t.call(owner, 'delete', `/families/${B}/admins/${second.personId}`)).status).toBe(200);
    expect((await t.call(second, 'post', '/notifications/broadcasts', { requestId: randomUUID(), title: 'x', body: 'y', scope: 'ALL' })).status).toBe(403);
    expect((await t.db.query('SELECT 1 FROM user_roles WHERE user_id=$1 AND family_grant', [second.userId])).rows).toHaveLength(0);
  });

  it('hands out only help inside the family, and takes nobody’s membership away', async () => {
    const helper = await t.member(branchB, 'Helper Madeup');
    const role = (by: Who, what: 'assign' | 'revoke', to: Who, name: Role, branchId = branchB) =>
      t.call(by, 'post', `/auth/roles/${what}`, { userId: to.userId, role: name, branchId });
    // A culture editor writes for the whole app.
    for (const name of [Role.CULTURAL_HISTORIAN, Role.VERIFIED_MEMBER, Role.BRANCH_ADMIN, Role.CENTRAL_ADMIN]) {
      expect([name, (await role(owner, 'assign', helper, name)).status]).toEqual([name, 403]);
    }
    // An admin cannot turn the owner into a stranger in their own family.
    expect((await role(admin, 'revoke', owner, Role.VERIFIED_MEMBER)).status).toBe(403);
    expect(await row('SELECT count(*)::int AS n FROM user_roles WHERE user_id=$1 AND role=$2', [owner.userId, Role.VERIFIED_MEMBER])).toEqual({ n: 1 });
    // Help on their own branch is theirs to give and take, and nobody else's.
    expect((await role(other, 'assign', helper, Role.BRANCH_VERIFIER)).status).toBeGreaterThanOrEqual(400);
    expect((await role(owner, 'assign', helper, Role.BRANCH_VERIFIER)).status).toBeLessThan(300);
    expect((await role(owner, 'revoke', helper, Role.BRANCH_VERIFIER)).status).toBeLessThan(300);
  });

  it('counts a reported event of the whole family for its admins, and for nobody else', async () => {
    const event = (await t.must(owner, 'post', '/calendar/events', { title: 'Madeup tea', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: soon(), reminderOffsets: [] })).id;
    await t.db.query("INSERT INTO content_reports (target_type, target_id, event_id, reporter_user_id, reason) VALUES ('EVENT', $1, $1, $2, 'A fictional reason')", [event, member.userId]);
    const count = async (who: Who) => (await t.must(who, 'get', '/audit/attention')).items.find((i: { key: string }) => i.key === 'reports')?.count;
    expect(await count(admin)).toBe(1);
    expect(await count(other)).toBe(0);
    expect(await count(chief)).toBe(0);
  });

  it('never leaves a family others are in without an owner', async () => {
    const families = await t.start('Deepa Madeup', 'Handover family');
    const heir = await t.member(families.branch, 'Heir Madeup');
    await t.must(families.who, 'post', `/families/${families.family}/admins`, { personId: heir.personId });
    // Undoing the owner's join, however it is done, is refused.
    const { endMembership } = await import('../src/database/repositories/families');
    await expect(endMembership(t.db, families.who.userId, families.who.personId)).rejects.toMatchObject({ response: { errorCode: 'FAMILY_HAND_OVER_FIRST' } });
    const handOver = (by: Who, personId: string) => t.call(by, 'post', `/families/${families.family}/owner`, { personId });
    expect((await handOver(heir, heir.personId)).status).toBe(403);
    expect((await handOver(owner, heir.personId)).status).toBe(404);
    const done = await handOver(families.who, heir.personId);
    expect([done.status, done.body.role]).toEqual([200, 'ADMIN']);
    expect((await handOver(families.who, heir.personId)).status).toBe(200); // sent twice
    expect((await t.db.query("SELECT account_id FROM family_memberships WHERE family_id=$1 AND role='OWNER'", [families.family])).rows).toEqual([{ account_id: heir.userId }]);

    // A deletion that falls due after somebody joined passes the family on.
    await t.db.query("UPDATE user_accounts SET deletion_requested_at = NOW() - INTERVAL '31 days', deletion_effective_at = NOW() - INTERVAL '1 day' WHERE id=$1", [heir.userId]);
    await t.f.moduleRef.get(AccountDeletionService, { strict: false }).runDue();
    expect((await t.db.query("SELECT account_id FROM family_memberships WHERE family_id=$1 AND role='OWNER'", [families.family])).rows).toEqual([{ account_id: families.who.userId }]);
    expect((await t.db.query('SELECT deleted_at IS NOT NULL AS gone FROM user_accounts WHERE id=$1', [heir.userId])).rows[0].gone).toBe(true);
  });

  it('undoing migration 153 takes back only the marked roles, and it can be put on again', async () => {
    const sql = (kind: string) => readFileSync(join(__dirname, `../../../database/migrations/153_start_family${kind}.sql`), 'utf8');
    const undone = new Error('put everything back');
    await expect(t.db.transaction(async (client) => {
      const count = async (where: string) => Number((await client.query(`SELECT count(*) AS n FROM ${where}`)).rows[0].n);
      const all = await count('user_roles'), marked = await count('user_roles WHERE family_grant');
      const members = await count("family_memberships WHERE role IN ('OWNER','ADMIN')");
      expect(marked).toBeGreaterThan(0);
      await client.query(sql('.down'));
      expect(await count('user_roles')).toBe(all - marked);
      expect(await count("family_memberships WHERE role IN ('OWNER','ADMIN')")).toBe(members);
      await client.query(sql(''));
      expect(await count('user_roles WHERE family_grant')).toBe(0);
      throw undone;
    })).rejects.toBe(undone);
  });
});
