import * as request from 'supertest';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { ErrorCode, Role } from '@kashyap/contracts';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { AccountRateLimiterService } from '../src/redis/redis.module';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/** LEFT-70: a member says two records may be the same person. Every name is made up. */
describe('LEFT-70 member duplicate report', () => {
  let f: FamilyFixture;
  let me: { userId: string; personId: string };
  let token: string;
  let adminToken: string;
  let superToken: string;

  const call = (who: string, method: 'get' | 'post' | 'patch', url: string, body?: object, family?: string) => {
    const req = request(f.app.getHttpServer())[method](url).set('Authorization', `Bearer ${who}`);
    if (family) req.set('x-family-id', family);
    return req.send(body);
  };
  const report = (a: string, b: string, extra: object = {}, who = token, family?: string) =>
    call(who, 'post', '/genealogy/duplicates/reports', { personAId: a, personBId: b, ...extra }, family);
  const person = (name: string, visibility = 'PUBLIC', birth = '1980-01-01') =>
    f.person(`${name} Fictional`, { visibility, birth });
  const rows = async (a: string, b: string) => (await f.db.query(
    'SELECT * FROM duplicate_candidates WHERE LEAST(person_a_id,person_b_id)=LEAST($1::uuid,$2::uuid) AND GREATEST(person_a_id,person_b_id)=GREATEST($1::uuid,$2::uuid)',
    [a, b])).rows;
  const audits = async (id: string) => Number((await f.db.query(
    "SELECT count(*) FROM audit_outbox WHERE action='GENEALOGY_MEMBER_REPORT_DUPLICATE' AND entity_id=$1", [id])).rows[0].count);
  const staff = async (role: Role) => {
    const id = await f.account(null, Role.REGISTERED_USER);
    await f.db.query('DELETE FROM user_roles WHERE user_id=$1', [id]);
    await f.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [id, role, null]);
    return f.token(id);
  };
  /** What the person page itself answers for somebody this account may not see. */
  const pageRefusal = async (id: string) => {
    const res = await call(token, 'get', `/genealogy/people/${id}`).expect(404);
    return { errorCode: res.body.errorCode, message: res.body.message };
  };
  const expectHidden = async (hidden: string, seen: string) => {
    const usual = await pageRefusal(hidden);
    for (const [a, b] of [[hidden, seen], [seen, hidden]]) {
      const res = await report(a, b).expect(404);
      expect({ errorCode: res.body.errorCode, message: res.body.message }).toEqual(usual);
    }
    expect(await rows(hidden, seen)).toHaveLength(0);
  };

  beforeAll(async () => {
    f = await familyFixture('member_duplicate_report');
    me = await f.member('Reporter Fictional');
    token = await f.token(me.userId);
    adminToken = await staff(Role.CENTRAL_ADMIN);
    superToken = await staff(Role.SUPER_ADMIN);
  }, 180000);
  afterAll(async () => { await f?.close(); });

  it('puts the pair in the queue the admin already reads, changes neither record, and writes one audit entry', async () => {
    const a = await person('Queue One'), b = await person('Queue Two');
    const before = (await f.db.query('SELECT * FROM persons WHERE id=ANY($1::uuid[]) ORDER BY id', [[a, b]])).rows;
    const res = await report(a, b, { note: '  Same grandfather  ' }).expect(200);
    expect(res.body).toEqual({ outcome: 'SENT' });
    const [row] = await rows(a, b);
    expect(row).toMatchObject({ status: 'DETECTED', reported_by: me.userId, report_note: 'Same grandfather' });
    expect(await audits(row.id)).toBe(1);
    const queue = await call(adminToken, 'get', '/genealogy/duplicates/candidates').expect(200);
    const item = queue.body.items.find((i: { id: string }) => i.id === row.id);
    expect(item.memberReport).toEqual({ at: expect.any(String), note: 'Same grandfather' });
    expect((await f.db.query('SELECT * FROM persons WHERE id=ANY($1::uuid[]) ORDER BY id', [[a, b]])).rows).toEqual(before);
    // The admin's usual answer closes it, and a member cannot open it again.
    await call(adminToken, 'patch', `/genealogy/duplicates/candidates/${row.id}`, { status: 'NOT_A_DUPLICATE', notes: 'Fictional' }).expect(200);
    expect((await report(b, a, { note: 'Again' }).expect(200)).body).toEqual({ outcome: 'ALREADY_CHECKED' });
    expect((await rows(a, b))[0]).toMatchObject({ status: 'NOT_A_DUPLICATE', report_note: 'Same grandfather' });
  });

  it('keeps one open report for a pair told twice, in either order', async () => {
    const a = await person('Twice One'), b = await person('Twice Two');
    expect((await report(a, b).expect(200)).body).toEqual({ outcome: 'SENT' });
    expect((await report(b, a, { note: 'Later words' }).expect(200)).body).toEqual({ outcome: 'ALREADY_WAITING' });
    const held = await rows(a, b);
    expect(held).toHaveLength(1);
    expect(held[0].report_note).toBeNull();
    expect(await audits(held[0].id)).toBe(1);
  });

  it('keeps one report when two arrive at the same moment', async () => {
    const a = await person('Race One'), b = await person('Race Two');
    const other = await f.member('Second Reporter');
    const otherToken = await f.token(other.userId);
    const results = await Promise.all([report(a, b), report(b, a, {}, otherToken)]);
    expect(results.map((r) => r.status)).toEqual([200, 200]);
    expect(results.map((r) => r.body.outcome).sort()).toEqual(['ALREADY_WAITING', 'SENT']);
    const held = await rows(a, b);
    expect(held).toHaveLength(1);
    expect(await audits(held[0].id)).toBe(1);
  });

  it('adds the member’s word to a pair the system had already found', async () => {
    const [a, b] = [await person('Found One'), await person('Found Two')].sort();
    await f.db.query(`INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals)
      VALUES($1,$2,0.9,'{"nameSimilarity":0.9}')`, [a, b]);
    expect((await report(a, b, { note: 'Yes' }).expect(200)).body).toEqual({ outcome: 'SENT' });
    const [row] = await rows(a, b);
    expect(Number(row.confidence_score)).toBe(0.9);
    expect(row.reported_by).toBe(me.userId);
  });

  it('answers a hidden person like the person page does', async () => {
    await expectHidden(await person('Hidden Private', 'PRIVATE'), await person('Seen Beside'));
  });
  it('answers a living child the member may not see the same way', async () => {
    await expectHidden(await person('Hidden Child', 'PUBLIC', '2020-01-01'), await person('Seen Near'));
  });
  it('answers an archived and a missing person the same way', async () => {
    const seen = await person('Seen Third');
    const gone = await person('Gone Fictional');
    await f.db.query("UPDATE persons SET is_archived=TRUE, archive_reason='Fictional' WHERE id=$1", [gone]);
    const usual = await pageRefusal('00000000-0000-4000-8000-000000000001');
    for (const id of [gone, '00000000-0000-4000-8000-000000000001']) {
      const res = await report(id, seen).expect(404);
      expect({ errorCode: res.body.errorCode, message: res.body.message }).toEqual(usual);
    }
  });

  it('answers another family’s person the same way, also to a main admin, with the switch off and on', async () => {
    const family = (await f.db.query("INSERT INTO families(name_english) VALUES('Fictional Elsewhere') RETURNING id")).rows[0].id;
    const foreign = (await f.db.query(`INSERT INTO persons(family_id,gender,living_status,profile_visibility,birth_date_ad)
      VALUES($1,'MALE','LIVING','PUBLIC','1980-01-01') RETURNING id`, [family])).rows[0].id;
    const seen = await person('Seen Fourth');
    const config = f.app.get<AppConfig>(APP_CONFIG);
    await f.db.query(`INSERT INTO family_memberships(account_id,family_id,person_id)
      SELECT $1,family_id,id FROM persons WHERE id=$2 ON CONFLICT DO NOTHING`, [me.userId, me.personId]);
    const own = (await f.db.query('SELECT family_id FROM persons WHERE id=$1', [me.personId])).rows[0].family_id;
    try {
      for (const enabled of [false, true]) {
        config.severalFamilies.enabled = enabled;
        const header = enabled ? own : undefined;
        const res = await report(foreign, seen, {}, token, header).expect(404);
        expect(res.body.errorCode).toBe(ErrorCode.PERSON_NOT_FOUND);
        const asAdmin = await report(foreign, seen, {}, superToken, header);
        const noSuch = await report('00000000-0000-4000-8000-000000000001', seen, {}, superToken, header);
        // With several families on, this admin has no family there and is stopped before any record.
        expect([asAdmin.status, asAdmin.body]).toEqual([noSuch.status, noSuch.body]);
        expect(asAdmin.status).toBe(enabled ? 403 : 404);
        const a = await person(`Switch${enabled} One`), b = await person(`Switch${enabled} Two`);
        expect((await report(a, b, {}, token, header).expect(200)).body).toEqual({ outcome: 'SENT' });
      }
      expect(await rows(foreign, seen)).toHaveLength(0);
    } finally { config.severalFamilies.enabled = false; }
  });

  it('answers somebody behind a private family branch the same way', async () => {
    const root = await person('Branch Root'), inside = await person('Branch Inside'), seen = await person('Branch Outside');
    await f.parent(root, inside);
    const family = (await f.db.query('SELECT family_id FROM persons WHERE id=$1', [root])).rows[0].family_id;
    const branch = (await f.db.query("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional Private',true) RETURNING id", [family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)', [root, branch, family]);
    try {
      await expectHidden(inside, seen);
    } finally {
      await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=$1', [branch]);
      await f.db.query('DELETE FROM family_branches WHERE id=$1', [branch]);
    }
  });

  it('refuses an account that is nobody in the family, before looking at any record', async () => {
    const guest = await f.token(await f.account(null, Role.REGISTERED_USER));
    const res = await report(await person('Guest One'), await person('Guest Two'), {}, guest).expect(403);
    const missing = await report('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002', {}, guest).expect(403);
    expect(res.body.errorCode).toBe(missing.body.errorCode);
  });

  it('refuses the same person twice, a long note and unknown fields', async () => {
    const a = await person('Bad One'), b = await person('Bad Two');
    await report(a, a).expect(400);
    await report(a, b, { note: 'x'.repeat(301) }).expect(400);
    await report(a, b, { status: 'CONFIRMED_DUPLICATE' }).expect(400);
    await report(a, 'not-an-id').expect(400);
    expect(await rows(a, b)).toHaveLength(0);
  });

  it('tells a blocked relative nothing: the report goes to the reviewers only', async () => {
    const other = await f.member('Blocked Relative');
    await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [other.userId, me.userId]);
    const second = await person('Blocked Copy');
    await f.db.query("UPDATE persons SET profile_visibility='PUBLIC' WHERE id=$1", [other.personId]);
    const notices = async () => Number((await f.db.query('SELECT count(*) FROM notification_inbox WHERE recipient_user_id=$1', [other.userId])).rows[0].count);
    const before = await notices();
    await report(other.personId, second).expect(200);
    expect(await notices()).toBe(before);
    const theirs = await call(await f.token(other.userId), 'get', '/genealogy/duplicates/candidates');
    expect(theirs.status).toBe(403);
  });

  it('uses the existing limit for requests', async () => {
    const limiter = f.app.get(AccountRateLimiterService, { strict: false });
    const spy = jest.spyOn(limiter, 'run');
    await report(await person('Limit One'), await person('Limit Two')).expect(200);
    expect(spy).toHaveBeenCalledWith('invitesAndJoins', me.userId, expect.any(Function));
    spy.mockRestore();
  });

  it('keeps the report on the record that stays after a merge, and forgets the words of a deleted account', async () => {
    const a = await person('Merge Keep'), gone = await person('Merge Gone'), c = await person('Merge Other');
    await report(gone, c, { note: 'About the one that goes' }).expect(200);
    await f.db.query(`INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals)
      VALUES(LEAST($1::uuid,$2::uuid),GREATEST($1::uuid,$2::uuid),0.9,'{}')`, [a, gone]);
    await call(superToken, 'post', '/genealogy/duplicates/merge', {
      survivingPersonId: a, mergedPersonId: gone, justificationReason: 'Fictional: one person twice',
      survivingPersonVersion: 1, mergedPersonVersion: 1,
    }).expect(201);
    const [moved] = await rows(a, c);
    expect(moved).toMatchObject({ reported_by: me.userId, report_note: 'About the one that goes' });
  });

  it('forgets who said it and their words when that account is deleted', async () => {
    const leaver = await f.member('Leaving Reporter');
    const a = await person('Leave One'), b = await person('Leave Two');
    await report(a, b, { note: 'My own words' }, await f.token(leaver.userId)).expect(200);
    await f.db.query(`UPDATE user_accounts SET deletion_requested_at=NOW()-INTERVAL '31 days',
      deletion_effective_at=NOW()-INTERVAL '1 day' WHERE id=$1`, [leaver.userId]);
    expect((await f.app.get(AccountDeletionService, { strict: false }).runDue()).completed).toBe(1);
    const [row] = await rows(a, b);
    expect(row).toMatchObject({ status: 'DETECTED', reported_by: null, report_note: null });
    expect(row.reported_at).not.toBeNull();
  });

  it('can be undone by the down migration and put back', async () => {
    const sql = (name: string) => readFileSync(resolve(__dirname, `../../../database/migrations/${name}`), 'utf8');
    await f.db.query(sql('179_member_duplicate_reports.down.sql'));
    await f.db.query(sql('179_member_duplicate_reports.sql'));
    await f.db.query(sql('179_member_duplicate_reports.sql'));
  });
});
