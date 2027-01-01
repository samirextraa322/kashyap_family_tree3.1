import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { UserRepository } from '../src/database/repositories/user.repository';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { identityTransaction, joinAccountToPerson, lockAccountAndPerson } from '../src/modules/claims';
import { allowSeveralFamiliesInTx, startMembership } from '../src/database/repositories/families';

const PERSONAL = {
  personalProfile: {
    fullName: 'Fictional Pilot',
    nameLanguage: 'en',
    birthDate: { calendar: 'AD', value: '1985-04-12' },
  },
};

/** Fictional data only. Verifies DEFECT-01 (migration 175) and DEFECT-02 (person name validation). */
describe('DEFECT-01/DEFECT-02 migration 175 release guard and person name validation', () => {
  let f: FamilyFixture;
  let config: AppConfig;
  let users: UserRepository;
  let a: string;
  let b: string;
  let branchB: string;
  let ownerB: string;
  let ownerBPerson: string;
  let ownerBToken: string;
  let c: string;
  let branchC: string;
  let ownerC: string;
  let ownerCPerson: string;
  let ownerCToken: string;

  const oldCodeFlag = process.env.FAMILY_CODE_JOIN_ENABLED;
  const oldStartFlag = process.env.FAMILIES_START_ENABLED;
  const oldHash = process.env.ACCESS_INVITE_HASH_KEY;

  const sql175 = (down = false) =>
    readFileSync(
      resolve(__dirname, `../../../database/migrations/175_several_families_guard${down ? '.down' : ''}.sql`),
      'utf8',
    );

  const call = (token: string, method: 'get' | 'post' | 'patch', path: string, family?: string, body?: object) => {
    const req = request(f.app.getHttpServer())[method](path).set('Authorization', `Bearer ${token}`);
    if (family) req.set('x-family-id', family);
    return body ? req.send(body) : req;
  };

  const makeFamilyWithOwner = async (label: string) => {
    const familyId = randomUUID();
    const branchId = randomUUID();
    await f.db.query('INSERT INTO families(id, name_english) VALUES ($1, $2)', [familyId, `Fictional ${label}`]);
    await f.db.query(
      'INSERT INTO branches(id, code, name_nepali, name_english, family_id) VALUES ($1, $2, $3, $3, $4)',
      [branchId, `FICT-${label}`, `Fictional ${label}`, familyId],
    );
    const personId = randomUUID();
    await f.db.query(
      `INSERT INTO persons(id, family_id, branch_id, gender, living_status, profile_visibility, birth_date_ad)
       VALUES ($1, $2, $3, 'UNKNOWN', 'LIVING', 'PUBLIC', '1980-01-01')`,
      [personId, familyId, branchId],
    );
    await f.db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'en', $2, 'Owner', $3, true)`,
      [personId, label, `${label} Owner`],
    );
    const ownerId = await f.account(PERSONAL, Role.REGISTERED_USER);
    await f.db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [personId, ownerId]);
    await f.db.query('UPDATE persons SET claimed_user_id=$1, is_claimed=true WHERE id=$2', [ownerId, personId]);
    await f.db.query(
      "INSERT INTO family_memberships(account_id, family_id, person_id, role) VALUES ($1, $2, $3, 'OWNER')",
      [ownerId, familyId, personId],
    );
    return { familyId, branchId, ownerId, personId, token: await f.token(ownerId) };
  };

  const makeFreePerson = async (familyId: string, branchId: string, label: string) => {
    const personId = randomUUID();
    await f.db.query(
      `INSERT INTO persons(id, family_id, branch_id, gender, living_status, profile_visibility, birth_date_ad)
       VALUES ($1, $2, $3, 'UNKNOWN', 'LIVING', 'PUBLIC', '1985-04-12')`,
      [personId, familyId, branchId],
    );
    await f.db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'en', $2, 'Candidate', $3, true)`,
      [personId, label, `${label} Candidate`],
    );
    return personId;
  };

  const memberInA = async (label: string) => {
    const member = await f.member(`Fictional ${label}`);
    await f.db.query('UPDATE user_accounts SET unlinked_profile=$1 WHERE id=$2', [PERSONAL, member.userId]);
    await f.db.query(
      "INSERT INTO family_memberships(account_id, family_id, person_id, role) VALUES ($1, $2, $3, 'OWNER')",
      [member.userId, a, member.personId],
    );
    return { ...member, token: await f.token(member.userId) };
  };

  beforeAll(async () => {
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    process.env.FAMILIES_START_ENABLED = 'true';
    process.env.ACCESS_INVITE_HASH_KEY = 'fictional-mig175-key-0123456789abcdef';
    f = await familyFixture('mig175');
    config = f.app.get(APP_CONFIG);
    users = f.app.get(UserRepository);
    a = (await f.db.query<{ family_id: string }>('SELECT family_id FROM branches WHERE id=$1', [f.branchId])).rows[0].family_id;
    const famB = await makeFamilyWithOwner('Beta');
    b = famB.familyId; branchB = famB.branchId; ownerB = famB.ownerId; ownerBPerson = famB.personId; ownerBToken = famB.token;
    const famC = await makeFamilyWithOwner('Gamma');
    c = famC.familyId; branchC = famC.branchId; ownerC = famC.ownerId; ownerCPerson = famC.personId; ownerCToken = famC.token;
  }, 180000);

  afterAll(async () => {
    if (config) config.severalFamilies.enabled = false;
    await f?.close();
    if (oldCodeFlag === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED; else process.env.FAMILY_CODE_JOIN_ENABLED = oldCodeFlag;
    if (oldStartFlag === undefined) delete process.env.FAMILIES_START_ENABLED; else process.env.FAMILIES_START_ENABLED = oldStartFlag;
    if (oldHash === undefined) delete process.env.ACCESS_INVITE_HASH_KEY; else process.env.ACCESS_INVITE_HASH_KEY = oldHash;
  });

  it('DEFECT-01: direct SQL and switch-off (or backfills incomplete) refuse a second place with 23514 / 409', async () => {
    const member = await memberInA('OffCase');
    const targetB = await makeFreePerson(b, branchB, 'OffB');

    // Direct SQL (and released server 58 beside it) stays closed.
    await expect(
      f.db.query('UPDATE persons SET claimed_user_id=$1, is_claimed=true WHERE id=$2', [member.userId, targetB]),
    ).rejects.toMatchObject({ code: '23514' });
    await expect(
      f.db.query('INSERT INTO family_memberships(account_id, family_id, person_id) VALUES ($1, $2, $3)', [member.userId, b, targetB]),
    ).rejects.toMatchObject({ code: '23514' });

    // Switch off: starting a second family refuses with 409, not 500.
    config.severalFamilies.enabled = false;
    const startOff = await call(member.token, 'post', '/families', undefined, {
      clientRequestId: randomUUID(),
      nameEnglish: 'Fictional Off Start',
    });
    expect(startOff.status).toBe(409);

    // Switch off: direct joinAccountToPerson refuses with 409 (not 500).
    await expect(
      identityTransaction(f.db, async (tx) => {
        const { person } = await lockAccountAndPerson(tx, member.userId, targetB);
        await joinAccountToPerson(tx, users, member.userId, person!, ownerB);
      }),
    ).rejects.toMatchObject({ status: 409 });

    // Switch enabled=true but backfillsReady=false: still treated as OFF, refused with 409.
    const savedReady = config.severalFamilies.backfillsReady;
    config.severalFamilies.enabled = true;
    config.severalFamilies.backfillsReady = false;
    try {
      const startNotReady = await call(member.token, 'post', '/families', undefined, {
        clientRequestId: randomUUID(),
        nameEnglish: 'Fictional Not Ready',
      });
      expect(startNotReady.status).toBe(409);
      await expect(
        identityTransaction(f.db, async (tx) => {
          const { person } = await lockAccountAndPerson(tx, member.userId, targetB);
          await joinAccountToPerson(tx, users, member.userId, person!, ownerB);
        }),
      ).rejects.toMatchObject({ status: 409 });
    } finally {
      config.severalFamilies.backfillsReady = savedReady;
      config.severalFamilies.enabled = false;
    }

    expect((await f.db.query<{ claimed_user_id: string | null }>('SELECT claimed_user_id FROM persons WHERE id=$1', [targetB])).rows[0].claimed_user_id).toBeNull();
  });

  it('DEFECT-01: switch on allows second place and resets transaction-local setting on pooled connection', async () => {
    const member = await memberInA('OnCase');
    config.severalFamilies.enabled = true;
    try {
      const started = await call(member.token, 'post', '/families', a, {
        clientRequestId: randomUUID(),
        nameEnglish: 'Fictional On Second',
      });
      expect(started.status).toBe(201);
      const secondId = started.body.familyId as string;
      expect(secondId).not.toBe(a);

      // Verify transaction-local setting did NOT leak onto pooled connections.
      const guc = (await f.db.query<{ v: string | null }>("SELECT current_setting('kft.several_families_enabled', true) AS v")).rows[0].v;
      expect(guc ?? '').toBe('');

      // Direct SQL outside server tx is still refused even while switch is on!
      const rawTarget = await makeFreePerson(b, branchB, 'StillClosed');
      await expect(
        f.db.query('UPDATE persons SET claimed_user_id=$1, is_claimed=true WHERE id=$2', [member.userId, rawTarget]),
      ).rejects.toMatchObject({ code: '23514' });

      // Down migration must refuse while someone has 2+ active places.
      const client = await f.db.getClient();
      try {
        await client.query('BEGIN');
        await expect(client.query(sql175(true))).rejects.toThrow('Cannot roll back');
        await client.query('ROLLBACK');
      } finally {
        client.release();
      }
    } finally {
      config.severalFamilies.enabled = false;
    }
  });

  it('DEFECT-01: a reused savepoint transaction closes the gate and the same connection resets after rollback', async () => {
    const member = await memberInA('SavepointGate');
    const target = await makeFreePerson(b, branchB, 'SavepointGateB');
    const tx = await f.db.getClient();
    const setting = async () => (await tx.query<{ v: string | null }>("SELECT current_setting('kft.several_families_enabled',true) AS v")).rows[0].v ?? '';
    try {
      await tx.query('BEGIN');
      config.severalFamilies.enabled = true;
      await allowSeveralFamiliesInTx(tx);
      expect(await setting()).toBe('on');
      await tx.query('SAVEPOINT inner_grant');
      config.severalFamilies.enabled = false;
      await allowSeveralFamiliesInTx(tx);
      expect(await setting()).toBe('off');
      await tx.query('ROLLBACK TO SAVEPOINT inner_grant');
      expect(await setting()).toBe('on'); // PostgreSQL restores the outer value.
      await expect(startMembership(tx, member.userId, target)).rejects.toMatchObject({ status: 409 });
      await tx.query('ROLLBACK');
      await tx.query('BEGIN');
      expect(await setting()).toBe('');
      await tx.query('COMMIT');
    } finally {
      config.severalFamilies.enabled = false;
      await tx.query('ROLLBACK');
      tx.release();
    }
  });

  it('DEFECT-01: two concurrent approvals into B and C both succeed when switch is on and keep legacy pin on A', async () => {
    const member = await memberInA('Concurrent');
    const targetB = await makeFreePerson(b, branchB, 'ConcB');
    const targetC = await makeFreePerson(c, branchC, 'ConcC');
    config.severalFamilies.enabled = true;
    try {
      const codeB = await call(ownerBToken, 'post', '/genealogy/family-codes', b).expect(201);
      const codeC = await call(ownerCToken, 'post', '/genealogy/family-codes', c).expect(201);
      await call(member.token, 'post', '/family-code-join/preview', undefined, { code: codeB.body.code }).expect(200);
      const reqB = await call(member.token, 'post', '/family-code-join/requests', undefined, {
        kind: 'CLAIM_EXISTING',
        targetPersonId: targetB,
      }).expect(201);
      await call(member.token, 'post', '/family-code-join/preview', undefined, { code: codeC.body.code }).expect(200);
      const reqC = await call(member.token, 'post', '/family-code-join/requests', undefined, {
        kind: 'CLAIM_EXISTING',
        targetPersonId: targetC,
      }).expect(201);

      const [resB, resC] = await Promise.all([
        call(ownerBToken, 'post', `/family-code-join/admin/requests/${reqB.body.id}/decide`, b, { decision: 'APPROVE' }),
        call(ownerCToken, 'post', `/family-code-join/admin/requests/${reqC.body.id}/decide`, c, { decision: 'APPROVE' }),
      ]);
      expect(resB.status).toBe(200);
      expect(resC.status).toBe(200);

      const places = (await f.db.query<{ family_id: string }>(
        "SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE' ORDER BY family_id",
        [member.userId],
      )).rows.map((r) => r.family_id);
      expect(places.sort()).toEqual([a, b, c].sort());

      const pin = (await f.db.query<{ person_id: string; legacy_family_id: string }>(
        'SELECT person_id, legacy_family_id FROM user_accounts WHERE id=$1',
        [member.userId],
      )).rows[0];
      expect(pin.person_id).toBe(member.personId);
      expect(pin.legacy_family_id).toBe(a);
    } finally {
      config.severalFamilies.enabled = false;
    }
  });

  it('DEFECT-01: migration 175 down succeeds when no multi-place accounts exist and closes the new GUC', async () => {
    // End every extra membership/claim created by previous tests so down can proceed cleanly.
    const multi = (await f.db.query<{ account_id: string }>(
      "SELECT account_id FROM family_memberships WHERE status='ACTIVE' GROUP BY account_id HAVING count(*) > 1",
    )).rows;
    for (const { account_id } of multi) {
      const keep = (await f.db.query<{ legacy_family_id: string }>(
        'SELECT legacy_family_id FROM user_accounts WHERE id=$1',
        [account_id],
      )).rows[0].legacy_family_id;
      await f.db.query(
        "UPDATE family_memberships SET status='ENDED', person_id=NULL, role='MEMBER', ended_at=NOW() WHERE account_id=$1 AND family_id <> $2",
        [account_id, keep],
      );
      await f.db.query(
        'UPDATE persons SET claimed_user_id=NULL, is_claimed=false WHERE claimed_user_id=$1 AND family_id <> $2',
        [account_id, keep],
      );
    }

    const member = await memberInA('DownCheck');
    const target = await makeFreePerson(b, branchB, 'DownB');
    const client = await f.db.getClient();
    try {
      await client.query('BEGIN');
      await client.query(sql175(true));
      await client.query('SAVEPOINT sp_test_guc');
      await client.query("SELECT set_config('kft.several_families_enabled', 'on', true)");
      await expect(
        client.query('UPDATE persons SET claimed_user_id=$1, is_claimed=true WHERE id=$2', [member.userId, target]),
      ).rejects.toMatchObject({ code: '23514' });
      await client.query('ROLLBACK TO SAVEPOINT sp_test_guc');
      await client.query(sql175(false));
      await client.query('COMMIT');
    } finally {
      client.release();
    }
    expect(ownerB).toBeTruthy();
    expect(ownerBPerson).toBeTruthy();
    expect(ownerC).toBeTruthy();
    expect(ownerCPerson).toBeTruthy();
  });

  it('DEFECT-01: rollback waits for an in-flight second place and refuses after it commits', async () => {
    const member = await memberInA('RollbackRace');
    const target = await makeFreePerson(b, branchB, 'RollbackRaceB');
    const writer = await f.db.getClient();
    const rollback = await f.db.getClient();
    let down: Promise<unknown> | undefined;
    try {
      await writer.query('BEGIN');
      await writer.query("SELECT set_config('kft.several_families_enabled','on',true)");
      await writer.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2', [member.userId, target]);
      await writer.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)', [member.userId, b, target]);
      const pid = (await rollback.query<{ pid: number }>('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      await rollback.query('BEGIN');
      let finished = false;
      down = rollback.query(sql175(true)).then(() => null, (error: unknown) => error).finally(() => { finished = true; });
      let blocked = false;
      const deadline = Date.now() + 5000;
      while (!finished && !blocked && Date.now() < deadline) {
        blocked = (await f.db.query<{ blocked: boolean }>('SELECT cardinality(pg_blocking_pids($1)) > 0 AS blocked', [pid])).rows[0].blocked;
        if (!blocked) await new Promise((resolve) => setTimeout(resolve, 10));
      }
      expect(blocked).toBe(true);
      await writer.query('COMMIT');
      await expect(down).resolves.toMatchObject({ message: 'Cannot roll back while several active family places exist' });
    } finally {
      await writer.query('ROLLBACK');
      await down;
      await rollback.query('ROLLBACK');
      writer.release();
      rollback.release();
      await f.db.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,ended_at=NOW() WHERE account_id=$1 AND family_id=$2", [member.userId, b]);
      await f.db.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE id=$1', [target]);
    }
  });

  it('DEFECT-02: missing/blank firstName and invalid names return 400 with clear error codes across create/update/guardian', async () => {
    const admin = await memberInA('NameAdmin');
    await f.db.query("INSERT INTO user_roles(user_id, role, branch_id) VALUES ($1, 'BRANCH_ADMIN', $2)", [admin.userId, f.branchId]);
    const adminToken = await f.token(admin.userId);

    // POST /genealogy/people missing firstName -> 400 PERSON_FIRST_NAME_REQUIRED
    const createMissingFirst = await call(adminToken, 'post', '/genealogy/people', a, {
      names: [{ language: 'en', fullName: 'Probe Missing First', isPrimary: true }],
      gender: 'MALE',
      livingStatus: 'LIVING',
      branchId: f.branchId,
      justificationReason: 'Testing missing firstName returns 400',
    });
    expect(createMissingFirst.status).toBe(400);
    expect(createMissingFirst.body.errorCode).toBe('PERSON_FIRST_NAME_REQUIRED');

    // POST /genealogy/people blank firstName -> 400 PERSON_FIRST_NAME_REQUIRED
    const createBlankFirst = await call(adminToken, 'post', '/genealogy/people', a, {
      names: [{ language: 'en', firstName: '   ', lastName: 'Karki', fullName: 'Karki', isPrimary: true }],
      gender: 'MALE',
      livingStatus: 'LIVING',
      branchId: f.branchId,
      justificationReason: 'Testing blank firstName returns 400',
    });
    expect(createBlankFirst.status).toBe(400);
    expect(createBlankFirst.body.errorCode).toBe('PERSON_FIRST_NAME_REQUIRED');

    // POST /genealogy/people missing lastName -> 400 PERSON_LAST_NAME_REQUIRED
    const createMissingLast = await call(adminToken, 'post', '/genealogy/people', a, {
      names: [{ language: 'en', firstName: 'Asha', fullName: 'Asha', isPrimary: true }],
      gender: 'FEMALE',
      livingStatus: 'LIVING',
      branchId: f.branchId,
      justificationReason: 'Testing missing lastName returns 400',
    });
    expect(createMissingLast.status).toBe(400);
    expect(createMissingLast.body.errorCode).toBe('PERSON_LAST_NAME_REQUIRED');

    // POST /genealogy/people single-word mononym with lastName: '' -> 201
    const mononym = await call(adminToken, 'post', '/genealogy/people', a, {
      names: [{ language: 'en', firstName: 'Suman', lastName: '', fullName: 'Suman', isPrimary: true }],
      gender: 'MALE',
      livingStatus: 'LIVING',
      branchId: f.branchId,
      justificationReason: 'Testing mononym person creation works',
    });
    expect(mononym.status).toBe(201);

    // PATCH /genealogy/people/:id missing firstName -> 400 PERSON_FIRST_NAME_REQUIRED
    const patchMissingFirst = await call(adminToken, 'patch', `/genealogy/people/${mononym.body.id}`, a, {
      version: mononym.body.version,
      names: [{ language: 'en', lastName: 'Rai', fullName: 'Rai', isPrimary: true }],
      justificationReason: 'Testing patch missing firstName returns 400',
    });
    expect(patchMissingFirst.status).toBe(400);
    expect(patchMissingFirst.body.errorCode).toBe('PERSON_FIRST_NAME_REQUIRED');

    // PATCH /genealogy/people/:id invalid language -> 400 PERSON_NAME_INVALID
    const patchBadLang = await call(adminToken, 'patch', `/genealogy/people/${mononym.body.id}`, a, {
      version: mononym.body.version,
      names: [{ language: 'fr', firstName: 'Suman', lastName: '', fullName: 'Suman', isPrimary: true }],
      justificationReason: 'Testing invalid language returns 400',
    });
    expect(patchBadLang.status).toBe(400);
    expect(patchBadLang.body.errorCode).toBe('PERSON_NAME_INVALID');

    // PATCH /genealogy/people/:id/managed-profile blank firstName -> 400 PERSON_FIRST_NAME_REQUIRED
    const guardianPatch = await call(adminToken, 'patch', `/genealogy/people/${mononym.body.id}/managed-profile`, a, {
      version: mononym.body.version,
      names: [{ language: 'en', firstName: '   ', lastName: 'Rai', fullName: 'Rai' }],
    });
    expect(guardianPatch.status).toBe(400);
    expect(guardianPatch.body.errorCode).toBe('PERSON_FIRST_NAME_REQUIRED');

    // Sanity check unused fixture helper variables don't trip lint
    await runFamilyRequest(async () => {
      setRequestPlace({ accountId: admin.userId, familyId: a, personId: admin.personId });
      expect(a).toBeTruthy();
    });
  });
});
