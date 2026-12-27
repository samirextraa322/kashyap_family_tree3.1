import { Role } from '@kashyap/contracts';
import { startedFamilies, type StartedFamilies, type Who } from './helpers/started-families';
import { familyInviterPersonId } from '../src/modules/genealogy';
import { FAMILY_CODE_SCOPE_DAYS } from '../src/modules/genealogy/family-code.policy';
import { findActiveCodeUse } from '../src/modules/family-code-join/family-code-join-access';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { RedisService } from '../src/redis/redis.service';

describe('NEXT-51 family code sharing (fictional families, real PostgreSQL)', () => {
  let f: StartedFamilies;
  let family: string;
  let branch: string;
  let owner: Who;
  let member: Who;
  let admin: Who;
  const saved = { FAMILY_CODE_JOIN_ENABLED: process.env.FAMILY_CODE_JOIN_ENABLED, ACCESS_INVITE_HASH_KEY: process.env.ACCESS_INVITE_HASH_KEY };
  const setting = (who: Who, codeSharing: string) => f.call(who, 'patch', `/families/${family}`, { codeSharing });
  const make = (who: Who) => f.call(who, 'post', '/genealogy/family-codes');
  const preview = (who: Who, code: string) => f.call(who, 'post', '/family-code-join/preview', { code });
  const redeem = (who: Who, code: string) => f.call(who, 'post', '/genealogy/family-codes/redeem', { code });

  beforeAll(async () => {
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    process.env.ACCESS_INVITE_HASH_KEY = 'fictional-next-51-hash-key-with-enough-characters';
    f = await startedFamilies('next_51_sharing');
    const made = await f.start('Fictional Owner');
    ({ family, branch } = made);
    owner = made.who;
    member = await f.member(branch, 'Fictional Member');
    admin = await f.member(branch, 'Fictional Admin');
    await f.must(owner, 'post', `/families/${family}/admins`, { personId: admin.personId });
    const redis = f.f.moduleRef.get(RedisService);
    jest.spyOn(redis, 'isReady').mockReturnValue(true);
    jest.spyOn(redis, 'eval').mockImplementation(async (_script, numKeys, ...args) => args.length === numKeys ? 1 : [1, 60]);
  }, 120_000);
  beforeEach(async () => {
    await setting(owner, 'EVERYBODY');
    await f.db.query('UPDATE family_codes SET revoked_at = NOW() WHERE issuer_account_id = ANY($1::uuid[])', [[owner.userId, member.userId, admin.userId]]);
  });
  afterAll(async () => {
    await f?.close();
    for (const key of ['FAMILY_CODE_JOIN_ENABLED', 'ACCESS_INVITE_HASH_KEY'] as const) {
      if (saved[key] === undefined) delete process.env[key]; else process.env[key] = saved[key];
    }
  });

  it('NEXT-51 default, family-only authority, dedicated audit, additive family answer', async () => {
    expect(await f.must(member, 'get', `/families/${family}`)).toMatchObject({ codeSharing: 'EVERYBODY', mayShareCode: true, canEditCodeSharing: false });
    expect((await setting(member, 'ADMINS')).status).toBe(403);
    await f.db.query('INSERT INTO user_roles (user_id,role,branch_id) VALUES ($1,$2,$3)', [member.userId, Role.BRANCH_ADMIN, branch]);
    expect((await setting(member, 'ADMINS')).status).toBe(403);
    expect((await setting(admin, 'ADMINS')).status).toBe(200);
    const denied = await make(member);
    expect(denied.status).toBe(403);
    expect(denied.body.errorCode).toBe('FAMILY_CODE_ADMINS_ONLY');
    expect((await make(owner)).status).toBe(201);
    expect((await make(admin)).status).toBe(201);
    expect(await f.must(member, 'get', `/families/${family}`)).toMatchObject({ codeSharing: 'ADMINS', mayShareCode: false });
    const audit = await f.db.query("SELECT action FROM audit_outbox WHERE entity_id = $1 ORDER BY created_at DESC LIMIT 1", [family]);
    expect(audit.rows[0].action).toBe('FAMILY_CODE_SHARING_CHANGED');
    expect((await setting(owner, 'invalid')).status).toBe(400);
  });

  it('NEXT-51 blocks old codes and earlier openers at all entries, restores but respects cancellation and expiry', async () => {
    const code = (await make(member)).body;
    const newcomer = await f.newcomer('Fictional Opener');
    const fresh = await f.newcomer('Fictional Fresh');
    expect((await preview(newcomer, code.code)).status).toBe(200);
    expect(await familyInviterPersonId(f.db, newcomer.userId)).toBe(member.personId);
    expect((await setting(owner, 'ADMINS')).status).toBe(200);
    expect((await preview(fresh, code.code)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    expect((await redeem(fresh, code.code)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    expect(await familyInviterPersonId(f.db, newcomer.userId)).toBeNull();
    const search = await f.call(newcomer, 'get', '/genealogy/search?query=Fictional');
    expect(search.status).toBe(200);
    expect(search.body.items).toEqual([]);
    expect(await f.db.transaction(tx => findActiveCodeUse(tx, newcomer.userId))).toBeNull();
    expect((await f.call(newcomer, 'get', '/family-code-join/tree')).status).toBe(404);
    expect((await f.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: member.personId })).status).toBe(404);
    await setting(owner, 'EVERYBODY');
    expect((await preview(fresh, code.code)).status).toBe(200);
    expect(await familyInviterPersonId(f.db, newcomer.userId)).toBe(member.personId);
    await f.db.query('UPDATE family_codes SET revoked_at = NOW() WHERE id = $1', [code.id]);
    await setting(owner, 'ADMINS'); await setting(owner, 'EVERYBODY');
    expect((await preview(fresh, code.code)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    const expired = (await make(member)).body;
    expect((await preview(fresh, expired.code)).status).toBe(200);
    await f.db.query("UPDATE family_codes SET expires_at = NOW() - INTERVAL '1 day' WHERE id = $1", [expired.id]);
    expect((await preview(fresh, expired.code)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    expect(await familyInviterPersonId(f.db, fresh.userId)).toBe(member.personId);
    await f.db.query("UPDATE family_code_uses SET used_at = NOW() - ($2::int * INTERVAL '1 day') WHERE account_id = $1", [fresh.userId, FAMILY_CODE_SCOPE_DAYS + 1]);
    expect(await familyInviterPersonId(f.db, fresh.userId)).toBeNull();
  });

  it('NEXT-51 keeps WAITING and half-approved access, and linked old lookups', async () => {
    const code = (await make(member)).body;
    const waiting = await f.newcomer('Fictional Waiting');
    const target = await f.person(branch, 'Fictional Free');
    await preview(waiting, code.code);
    const req = await f.call(waiting, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target });
    expect(req.status).toBe(201);
    await setting(owner, 'ADMINS');
    expect(await f.db.transaction(tx => findActiveCodeUse(tx, waiting.userId))).not.toBeNull();
    expect(await familyInviterPersonId(f.db, waiting.userId)).toBe(member.personId);
    expect((await f.call(waiting, 'get', `/family-code-join/requests/${req.body.id}/feed`)).status).toBe(200);
    expect((await f.db.query('SELECT status FROM family_code_join_requests WHERE id=$1', [req.body.id])).rows[0].status).toBe('WAITING');
    await setting(owner, 'EVERYBODY');
    expect((await redeem(admin, code.code)).status).toBe(200);
    await setting(owner, 'ADMINS');
    expect(await familyInviterPersonId(f.db, admin.userId, { codeWhenLinked: true })).toBe(member.personId);
  });

  it('NEXT-51 first family main admins may change only sharing', async () => {
    const first = await f.f.member('Fictional First');
    await f.db.query("INSERT INTO family_memberships (account_id,family_id,person_id,role) VALUES ($1,$2,$3,'MEMBER')", [first.userId, FIRST_FAMILY_ID, first.personId]);
    const who = { ...first, token: await f.f.token(first.userId) };
    const patch = (body: object) => f.call(who, 'patch', `/families/${FIRST_FAMILY_ID}`, body);
    expect((await patch({ codeSharing: 'ADMINS' })).status).toBe(403);
    await f.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [who.userId, Role.CENTRAL_ADMIN]);
    const changed = await patch({ codeSharing: 'ADMINS' });
    expect(changed.status).toBe(200);
    expect(changed.body.admins).toContainEqual(expect.objectContaining({ personId: who.personId, role: 'ADMIN' }));
    expect((await patch({ codeSharing: 'EVERYBODY', nameEnglish: 'No rename' })).status).toBe(409);
    expect((await patch({ nameEnglish: 'No rename' })).status).toBe(409);
    expect((await make(who)).status).toBe(201);
    expect((await patch({ codeSharing: 'EVERYBODY' })).status).toBe(200);
    await f.db.query('DELETE FROM family_memberships WHERE account_id = $1', [who.userId]);
    expect((await patch({ codeSharing: 'ADMINS' })).status).toBe(404);
    await f.db.query('DELETE FROM user_roles WHERE user_id = $1 AND role = $2', [who.userId, Role.CENTRAL_ADMIN]);
    await f.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [who.userId, Role.SUPER_ADMIN]);
    expect((await patch({ codeSharing: 'EVERYBODY' })).status).toBe(404);
  });

  it('NEXT-51 main admins without membership do not gain a Home family', async () => {
    const outsider = await f.newcomer('Fictional Main Admin');
    await f.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [outsider.userId, Role.CENTRAL_ADMIN]);
    const mine = await f.must(outsider, 'get', '/families/mine');
    expect(mine.families).toEqual([]);
    expect((await f.call(outsider, 'get', `/families/${FIRST_FAMILY_ID}`)).status).toBe(404);
  });

  it('NEXT-51 owner can see suspended and inactive admins but code advice excludes them', async () => {
    await setting(owner, 'ADMINS');
    for (const flag of ['is_suspended', 'is_active']) {
      await f.db.query(`UPDATE user_accounts SET ${flag} = $2 WHERE id = $1`, [admin.userId, flag === 'is_suspended']);
      try {
        const detail = await f.must(owner, 'get', `/families/${family}`);
        expect(detail.admins).toContainEqual(expect.objectContaining({ personId: admin.personId }));
        expect(detail).not.toHaveProperty('codeSharers');
        const restricted = await f.must(member, 'get', `/families/${family}`);
        expect(restricted.codeSharers).toContainEqual({ nameNepali: null, nameEnglish: 'Fictional Owner' });
        expect(restricted.codeSharers).not.toContainEqual(expect.objectContaining({ nameEnglish: 'Fictional Admin' }));
        expect(restricted.codeSharers.every((name: Record<string, unknown>) => Object.keys(name).every(key => ['nameNepali', 'nameEnglish'].includes(key)))).toBe(true);
        const removed = await f.must(owner, 'delete', `/families/${family}/admins/${admin.personId}`);
        expect(removed.admins).not.toContainEqual(expect.objectContaining({ personId: admin.personId }));
      } finally {
        await f.db.query(`UPDATE user_accounts SET ${flag} = $2 WHERE id = $1`, [admin.userId, flag !== 'is_suspended']);
        await f.must(owner, 'post', `/families/${family}/admins`, { personId: admin.personId });
      }
    }
  });

  it('NEXT-51 issuer authority is checked in the issuer family at opening time, with child creation still refused', async () => {
    const code = (await make(admin)).body;
    const outsider = await f.newcomer('Fictional Other');
    await setting(owner, 'ADMINS');
    expect((await preview(outsider, code.code)).status).toBe(200);
    await f.db.query("UPDATE family_memberships SET role = 'MEMBER' WHERE account_id = $1 AND family_id = $2", [admin.userId, family]);
    expect((await preview(await f.newcomer('Fictional Later'), code.code)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    await f.db.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2", [admin.userId, family]);
    expect((await preview(outsider, code.code)).status).toBe(200);
    const child = await f.member(branch, 'Fictional Child', '2020-01-01');
    expect((await make(child)).status).toBe(403);
    const other = await f.start('Fictional Otherowner');
    expect((await f.call(other.who, 'patch', `/families/${family}`, { codeSharing: 'EVERYBODY' })).status).toBe(404);
    await f.db.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1", [child.userId]);
    expect((await make(child)).status).toBe(403);
  });

  it('NEXT-51 an opening waiting on a setting transaction sees the committed ADMINS rule', async () => {
    const code = (await make(member)).body;
    const newcomer = await f.newcomer('Fictional Racer');
    const blocker = await f.db.getClient();
    let pending: Promise<Awaited<ReturnType<typeof preview>>> | undefined;
    try {
      await blocker.query('BEGIN');
      const pid = (await blocker.query<{ pid: number }>('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      await blocker.query("UPDATE families SET code_sharing = 'ADMINS' WHERE id = $1", [family]);
      pending = preview(newcomer, code.code).then(response => response);
      let blocked = false;
      for (let tries = 0; tries < 100 && !blocked; tries++) {
        blocked = (await f.db.query<{ blocked: boolean }>(
          'SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))) AS blocked', [pid],
        )).rows[0].blocked;
        if (!blocked) await new Promise(resolve => setTimeout(resolve, 10));
      }
      expect(blocked).toBe(true);
      await blocker.query('COMMIT');
      const response = await pending;
      expect(response.status).toBe(404);
      expect(response.body.errorCode).toBe('FAMILY_CODE_INVALID');
      expect((await f.db.query('SELECT 1 FROM family_code_uses WHERE account_id = $1', [newcomer.userId])).rows).toHaveLength(0);
    } finally {
      await blocker.query('ROLLBACK');
      blocker.release();
      await pending;
    }
  });

});
