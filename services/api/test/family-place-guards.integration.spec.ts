import { Client } from 'pg';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Guard compatibility with the old single-person writers; only fictional rows. */
describe('R4 migration 166: no new refusal for legacy transitions', () => {
  let iso: DisposableDatabase;
  const migration = (down=false) => down ? "-- Restore migration 166 guards; no data is removed.\nCREATE OR REPLACE FUNCTION guard_single_family_place() RETURNS trigger LANGUAGE plpgsql AS $$\nBEGIN\n  IF TG_OP = 'UPDATE' AND (NEW.person_id, NEW.role, NEW.status) IS DISTINCT FROM (OLD.person_id, OLD.role, OLD.status) THEN\n    NEW.version := OLD.version + 1;\n  END IF;\n  IF NEW.status = 'ACTIVE' AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on' THEN\n    PERFORM 1 FROM user_accounts WHERE id = NEW.account_id FOR UPDATE;\n    IF EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = NEW.account_id\n      AND m.status = 'ACTIVE' AND m.family_id <> NEW.family_id)\n      OR EXISTS (SELECT 1 FROM persons p WHERE p.claimed_user_id = NEW.account_id AND p.family_id <> NEW.family_id) THEN\n      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';\n    END IF;\n  END IF;\n  RETURN NEW;\nEND $$;\n\nCREATE OR REPLACE FUNCTION guard_single_family_claim() RETURNS trigger LANGUAGE plpgsql AS $$\nBEGIN\n  IF NEW.claimed_user_id IS NOT NULL AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on' THEN\n    PERFORM 1 FROM user_accounts WHERE id = NEW.claimed_user_id FOR UPDATE;\n    IF EXISTS (SELECT 1 FROM persons p WHERE p.claimed_user_id = NEW.claimed_user_id AND p.family_id <> NEW.family_id)\n      OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = NEW.claimed_user_id AND m.status = 'ACTIVE' AND m.family_id <> NEW.family_id) THEN\n      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';\n    END IF;\n  END IF;\n  RETURN NEW;\nEND $$;\n" : "-- Compatibility correction for migration 166. No new tables or columns.\n-- A membership with no person has always been permitted alongside an existing place.\n-- It is not a second genealogy place. Never re-check release guards for role-only updates.\nCREATE OR REPLACE FUNCTION guard_single_family_place() RETURNS trigger LANGUAGE plpgsql AS $$\nBEGIN\n  IF TG_OP = 'UPDATE' AND (NEW.person_id, NEW.role, NEW.status) IS DISTINCT FROM (OLD.person_id, OLD.role, OLD.status) THEN\n    NEW.version := OLD.version + 1;\n  END IF;\n  IF NEW.status = 'ACTIVE' AND NEW.person_id IS NOT NULL\n     AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on'\n     AND (TG_OP = 'INSERT' OR (NEW.account_id, NEW.family_id, NEW.person_id, NEW.status)\n       IS DISTINCT FROM (OLD.account_id, OLD.family_id, OLD.person_id, OLD.status)) THEN\n    PERFORM 1 FROM user_accounts WHERE id = NEW.account_id FOR UPDATE;\n    IF EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = NEW.account_id AND m.id <> NEW.id\n      AND m.status = 'ACTIVE' AND m.person_id IS NOT NULL AND m.family_id <> NEW.family_id) THEN\n      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';\n    END IF;\n  END IF;\n  RETURN NEW;\nEND $$;\n\nCREATE OR REPLACE FUNCTION guard_single_family_claim() RETURNS trigger LANGUAGE plpgsql AS $$\nBEGIN\n  IF NEW.claimed_user_id IS NOT NULL\n     AND current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on'\n     AND (TG_OP = 'INSERT' OR (NEW.claimed_user_id, NEW.family_id)\n       IS DISTINCT FROM (OLD.claimed_user_id, OLD.family_id)) THEN\n    PERFORM 1 FROM user_accounts WHERE id = NEW.claimed_user_id FOR UPDATE;\n    -- Keep the previous global single-claim rule across families. Membership rows can be\n    -- unplaced or awaiting the same transaction's join/unlink/merge cleanup.\n    IF EXISTS (SELECT 1 FROM persons p WHERE p.claimed_user_id = NEW.claimed_user_id AND p.id <> NEW.id AND p.family_id <> NEW.family_id) THEN\n      RAISE EXCEPTION 'Several family places are not released' USING ERRCODE = '23514';\n    END IF;\n  END IF;\n  RETURN NEW;\nEND $$;\n\n";
  const id = async (sql:string, values:unknown[]=[]) => (await iso.client.query<{id:string}>(sql,values)).rows[0].id;
  const fixture = async () => {
    const a = await id("INSERT INTO families(name_english) VALUES('Fictional Guard Alpha') RETURNING id");
    const b = await id("INSERT INTO families(name_english) VALUES('Fictional Guard Beta') RETURNING id");
    const account = await id('INSERT INTO user_accounts DEFAULT VALUES RETURNING id');
    const pa = await id("INSERT INTO persons(gender,living_status,family_id,claimed_user_id,is_claimed) VALUES('FEMALE','LIVING',$1,$2,true) RETURNING id",[a,account]);
    const pb = await id("INSERT INTO persons(gender,living_status,family_id) VALUES('FEMALE','LIVING',$1) RETURNING id",[b]);
    await iso.client.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2',[pa,account]);
    await iso.client.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,a,pa]);
    return {a,b,account,pa,pb};
  };
  beforeAll(async()=>{iso=await createDisposableDatabase('mig167');},180000);
  afterAll(async()=>{await iso?.drop();});

  it('T15: down reproduces the unplaced-membership refusal; up permits it without permitting a second place', async()=>{
    const {a,b,account,pa,pb}=await fixture();
    await iso.client.query(migration(true));
    try {
      await expect(iso.client.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)',[account,b])).rejects.toThrow('not released');
    } finally {await iso.client.query(migration());}
    await iso.client.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)',[account,b]);
    await expect(iso.client.query('UPDATE family_memberships SET person_id=$1 WHERE account_id=$2 AND family_id=$3',[pb,account,b])).rejects.toThrow('not released');
    // Leaving/removing/unlinking clear the old place and claim, then joining is permitted.
    await iso.client.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,ended_at=now() WHERE account_id=$1 AND family_id=$2",[account,a]);
    await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE id=$1',[pa]);
    await iso.client.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb]);
    await iso.client.query('UPDATE family_memberships SET person_id=$1 WHERE account_id=$2 AND family_id=$3',[pb,account,b]);
    expect((await iso.client.query('SELECT legacy_family_id FROM user_accounts WHERE id=$1',[account])).rows[0].legacy_family_id).toBe(a);
  });
  it('T15: down reproduces the self-conflict on a family move; up permits the same row to move',async()=>{
    const {b,account,pa}=await fixture();
    // A legacy fixture/reconciliation moves the row after ending the membership.
    await iso.client.query('DELETE FROM family_memberships WHERE account_id=$1',[account]);
    await iso.client.query(migration(true));
    try {
      await expect(iso.client.query('UPDATE persons SET family_id=$1 WHERE id=$2',[b,pa])).rejects.toThrow('not released');
    } finally {await iso.client.query(migration());}
    await iso.client.query('UPDATE persons SET family_id=$1 WHERE id=$2',[b,pa]);
  });
  it('T15: existing fixture places can lose roles or end while new claims still cannot create a second family',async()=>{
    const {a,b,account,pa,pb}=await fixture();
    await expect(iso.client.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb])).rejects.toThrow('not released');
    await iso.client.query('BEGIN');
    try {
      await iso.client.query("SET LOCAL kft.several_family_fixture='on'");
      await iso.client.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb]);
      await iso.client.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,'ADMIN')",[account,b,pb]);
      await iso.client.query('COMMIT');
    } catch(error) {await iso.client.query('ROLLBACK');throw error;}
    await iso.client.query(migration(true));
    try {
      await expect(iso.client.query("UPDATE family_memberships SET role='MEMBER' WHERE account_id=$1 AND family_id=$2",[account,b])).rejects.toThrow('not released');
    } finally {await iso.client.query(migration());}
    await iso.client.query("UPDATE family_memberships SET role='MEMBER' WHERE account_id=$1 AND family_id=$2",[account,b]);
    await iso.client.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,ended_at=now() WHERE account_id=$1 AND family_id=$2",[account,a]);
    await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE id=$1',[pa]);
    await iso.client.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,ended_at=now() WHERE account_id=$1",[account]);
    await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE claimed_user_id=$1',[account]);
    await iso.client.query('DELETE FROM user_accounts WHERE id=$1',[account]);
  });
  it('T15: concurrent cross-family claims still serialize on the account and refuse the second',async()=>{
    const {account,pa,pb}=await fixture();
    await iso.client.query('DELETE FROM family_memberships WHERE account_id=$1',[account]);
    await iso.client.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE id=$1',[pa]);
    const other=new Client({connectionString:iso.databaseUrl}); await other.connect();
    try {
      await iso.client.query('BEGIN');
      await iso.client.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pa]);
      const second=other.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb]);
      const refused=expect(second).rejects.toThrow('not released');
      await iso.client.query('COMMIT'); await refused;
    } finally {await iso.client.query('ROLLBACK');await other.end();}
  });

});
