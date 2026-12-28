import { administeredFamilies } from '../src/common/authority/may-administer';
import { Client } from 'pg';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { readFamilyContext } from '../src/modules/auth/family-context';
import type { DatabaseService } from '../src/database/database.service';

/** Only fictional data. Fixtures explicitly opt into a second place within their transaction. */
describe('R2/R3 migration 166 and live canonical places', () => {
  let iso: DisposableDatabase;
  const sql = (suffix: string) => readFileSync(resolve(__dirname, '../../../database/migrations/166_family_places' + suffix + '.sql'), 'utf8');
  const run = async (text: string) => {
    await iso.client.query('BEGIN');
    try { await iso.client.query(text); await iso.client.query('COMMIT'); }
    catch (error) { await iso.client.query('ROLLBACK'); throw error; }
  };
  const id = async (text: string, args: unknown[] = []) => (await iso.client.query(text, args)).rows[0].id as string;
  beforeAll(async () => { iso = await createDisposableDatabase('mig166'); }, 180000);
  afterAll(async () => { await iso?.drop(); });
  it('R2: concurrent ordinary membership writes cannot create a second place', async () => {
    const a = await id("INSERT INTO families(name_english) VALUES ('Fictional Race A') RETURNING id");
    const b = await id("INSERT INTO families(name_english) VALUES ('Fictional Race B') RETURNING id");
    const account = await id('INSERT INTO user_accounts DEFAULT VALUES RETURNING id');
    const pa = await id("INSERT INTO persons(gender,living_status,family_id) VALUES ('FEMALE','LIVING',$1) RETURNING id",[a]);
    const pb = await id("INSERT INTO persons(gender,living_status,family_id) VALUES ('FEMALE','LIVING',$1) RETURNING id",[b]);
    await iso.client.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pa]);
    const other = new Client({connectionString:iso.databaseUrl});
    await other.connect();
    try {
      await iso.client.query('BEGIN');
      await iso.client.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES ($1,$2,$3)',[account,a,pa]);
      const second = other.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES ($1,$2,$3)',[account,b,pb]);
      const refused = expect(second).rejects.toThrow('not released');
      await iso.client.query('COMMIT');
      await refused;
    } finally {
      await iso.client.query('ROLLBACK');
      await other.end();
      await iso.client.query('DELETE FROM family_memberships WHERE account_id=$1',[account]);
      await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE claimed_user_id=$1',[account]);
    }
  });
  it('T01/T02/T15: guarded second place, live B roles, pin, rollback barrier, upgrade/backfill and audit', async () => {
    const a = await id("INSERT INTO families(name_english) VALUES ('Fictional A') RETURNING id");
    const b = await id("INSERT INTO families(name_english) VALUES ('Fictional B') RETURNING id");
    const account = await id('INSERT INTO user_accounts DEFAULT VALUES RETURNING id');
    const person = async (family: string) => id(`INSERT INTO persons(gender,living_status,family_id,claimed_user_id,is_claimed)
      VALUES ('FEMALE','LIVING',$1,$2,TRUE) RETURNING id`, [family, account]);
    const pa = await person(a);
    await iso.client.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [pa, account]);
    await iso.client.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES ($1,$2,$3,'OWNER')", [account,a,pa]);
    await iso.client.query("SET kft.several_family_fixture = 'on'");
    const pb = await person(b);
    await iso.client.query("RESET kft.several_family_fixture");
    const insertB = `INSERT INTO family_memberships(account_id,family_id,person_id) VALUES ('${account}','${b}','${pb}')`;
    await expect(run(insertB)).rejects.toThrow('not released');
    await run("SET LOCAL kft.several_family_fixture = 'on';" + insertB);
    const db = { query: (text: string, args: unknown[]) => iso.client.query(text,args) } as unknown as DatabaseService;
    const selected = await readFamilyContext(db,account,{params:{familyId:b}});
    expect(selected?.personId).toBe(pb);
    expect(selected?.roleAssignments).toEqual([]);
    const branch = await id("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES ('FICTIONAL-B','Fictional','Fictional B',$1) RETURNING id",[b]);
    await iso.client.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES ($1,'BRANCH_VERIFIER',$2)",[account,branch]);
    const verifier = await readFamilyContext(db,account,{params:{familyId:b}});
    expect(verifier?.branchIds).toEqual([branch]);
    expect(administeredFamilies(verifier ?? {})).toEqual([]);
    await iso.client.query('DELETE FROM user_roles WHERE user_id=$1 AND branch_id=$2',[account,branch]);
    await run("SET LOCAL kft.several_family_fixture='on'; UPDATE family_memberships SET role='ADMIN' WHERE account_id='"+account+"' AND family_id='"+b+"'");
    const promoted = await readFamilyContext(db,account,{params:{familyId:b}});
    expect(promoted?.roleAssignments).toEqual([{role:'BRANCH_ADMIN',branchId:null,familyId:b}]);
    expect(promoted?.membershipVersion).toBe(2);
    await run("SET LOCAL kft.several_family_fixture='on'; UPDATE family_memberships SET role='MEMBER' WHERE account_id='"+account+"' AND family_id='"+b+"'");
    expect((await readFamilyContext(db,account,{params:{familyId:b}}))?.roleAssignments).toEqual([]);
    expect((await readFamilyContext(db,account,{method:'GET'}))?.personId).toBe(pa);
    await expect(readFamilyContext(db,account,{method:'POST'})).rejects.toThrow();
    await expect(run(sql('.down'))).rejects.toThrow('Cannot roll back');
    await iso.client.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2',[pb,account]);
    expect((await iso.client.query('SELECT legacy_family_id FROM user_accounts WHERE id=$1',[account])).rows[0].legacy_family_id).toBe(a);
    expect((await readFamilyContext(db,account,{method:'GET'}))?.personId).toBe(pa);
    await iso.client.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2',[pa,account]);
    await iso.client.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,role='MEMBER',ended_at=now() WHERE account_id=$1 AND family_id=$2",[account,b]);
    await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=FALSE WHERE id=$1',[pb]);
    await run(sql('.down'));
    // Upgrade a previous binary's missing membership; never discard another family.
    await iso.client.query('DELETE FROM family_memberships WHERE account_id=$1 AND family_id=$2',[account,a]);
    await run(sql(''));
    expect((await iso.client.query('SELECT * FROM family_place_audit WHERE account_id=$1',[account])).rows).toEqual([]);
    expect((await readFamilyContext(db,account,{method:'GET'}))?.personId).toBe(pa);
    expect((await iso.client.query('SELECT status FROM family_memberships WHERE account_id=$1 AND family_id=$2',[account,b])).rows[0].status).toBe('ENDED');
    // Conflict blocks upgrade without mutating existing data.
    await run(sql('.down'));
    await iso.client.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,role='MEMBER',ended_at=now() WHERE account_id=$1 AND family_id=$2",[account,a]);
    await expect(run(sql(''))).rejects.toThrow('needs review');
  });
});
