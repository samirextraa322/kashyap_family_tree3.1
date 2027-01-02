import { ErrorCode, Role } from '@kashyap/contracts';
import { ValidationPipe } from '@nestjs/common';
import * as request from 'supertest';
import { PERSON_REFERENCES } from '../src/database/repositories/person-merge';
import { startMembership } from '../src/database/repositories/families';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/** A merge of two records of one person loses nothing and shows nothing more than before. Every name is made up. */
describe('A merge takes everything along', () => {
  let f: FamilyFixture;
  let admin: { userId: string; token: string };
  let made = 0;

  const q = async (sql: string, params: unknown[] = []) => (await f.db.query(sql, params)).rows;
  const one = async (sql: string, params: unknown[] = []) => (await q(sql, params))[0];
  const id = async (sql: string, params: unknown[] = []) => (await one(sql, params)).id as string;
  const call = (who: { token: string }, method: 'get' | 'post', url: string, body?: object) =>
    request(f.app.getHttpServer())[method](url).set('Authorization', `Bearer ${who.token}`).send(body);
  const person = (opts: Parameters<FamilyFixture['person']>[1] = {}) => f.person(`Madeup${++made} Fictional`, opts);
  const two = async (opts: Parameters<FamilyFixture['person']>[1] = {}) => [await person(opts), await person(opts)] as const;
  const record = (personId: string) => one('SELECT * FROM persons WHERE id=$1', [personId]);
  const merge = async (stays: string, goes: string, fieldResolutions?: object) => {
    await listed(stays, goes);
    return call(admin, 'post', '/genealogy/duplicates/merge', {
      survivingPersonId: stays, mergedPersonId: goes, justificationReason: 'Fictional: one person twice', fieldResolutions,
      survivingPersonVersion: (await record(stays)).version, mergedPersonVersion: (await record(goes)).version,
    });
  };
  /** The route merges only a pair from the duplicates list. */
  const listed = (a: string, b: string) => q(
    `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
     SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}'
      WHERE NOT EXISTS (SELECT 1 FROM duplicate_candidates WHERE person_a_id IN ($1, $2) AND person_b_id IN ($1, $2))`, [a, b]);
  const merged = async (stays: string, goes: string) => {
    const res = await merge(stays, goes);
    if (res.status !== 201) throw new Error(`merge answered ${res.status}: ${JSON.stringify(res.body)}`);
  };
  const member = async (opts: Parameters<FamilyFixture['person']>[1] = {}) => {
    const who = await f.member(`Member${++made} Fictional`, opts);
    await startMembership(f.db, who.userId, who.personId);
    return { ...who, token: await f.token(who.userId) };
  };

  beforeAll(async () => {
    f = await familyFixture('merge_parts');
    f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    const userId = await f.account(null, Role.REGISTERED_USER);
    await f.db.query('UPDATE user_roles SET role=$2 WHERE user_id=$1', [userId, Role.SUPER_ADMIN]);
    admin = { userId, token: await f.token(userId) };
  }, 180000);
  afterAll(async () => { await f?.close(); });

  describe('every column that points at a person has a decision', () => {
    /** By foreign key, and by name for the columns that have none. */
    const found = async () => (await q(`
      SELECT c.relname || '.' || a.attname AS col
        FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid
        JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = ANY(k.conkey)
       WHERE k.contype = 'f' AND k.confrelid = 'persons'::regclass AND a.attname NOT IN ('family_id', 'family_a', 'family_b', 'side_a_family_id', 'side_b_family_id', 'participant_family_id') -- the family half of a key
      UNION
      SELECT table_name || '.' || column_name FROM information_schema.columns c
        JOIN information_schema.tables t USING (table_schema, table_name)
       WHERE t.table_type = 'BASE TABLE' AND c.table_schema = 'public' AND c.udt_name IN ('uuid', '_uuid')
         AND column_name ~ '((^|_)person(_[ab])?_ids?$)|(^(parent|child|spouse|ancestor|elder|deceased|minor|father|mother|relative)_(person_)?ids?$)'
      ORDER BY 1`)).map((r) => r.col as string);

    it('the list in person-merge.ts is the list of the database', async () => {
      // A new column here: decide what a merge does with it in moveRecordsForMerge, then add it to PERSON_REFERENCES.
      expect(await found()).toEqual(Object.keys(PERSON_REFERENCES).sort());
    });

    it('would notice a new table, with a foreign key or without', async () => {
      await q('CREATE TABLE zz_made_up (id uuid, subject uuid REFERENCES persons(id), helper_person_id uuid)');
      try {
        expect((await found()).filter((c) => !(c in PERSON_REFERENCES))).toEqual(['zz_made_up.helper_person_id', 'zz_made_up.subject']);
      } finally {
        await q('DROP TABLE zz_made_up');
      }
    });
  });

  it('keeps what only the merged record knew, the narrower privacy of the two, and where each name came from', async () => {
    const [stays, goes] = await two({ birth: null });
    await q(`UPDATE persons SET current_address='Made-up Lane', profile_visibility='PUBLIC', dob_visibility='PRIVATE', show_in_family_line=TRUE WHERE id=$1`, [stays]);
    await q(`UPDATE persons SET birth_date_ad='1970-03-05', occupation='Made-up work', current_address='Other Lane', gotra='काल्पनिक',
      gotra_checked_at='2020-01-02', profile_visibility='PRIVATE', dob_visibility='VERIFIED_COMMUNITY' WHERE id=$1`, [goes]);
    await q("UPDATE person_names SET source='self_reported' WHERE person_id=$1", [goes]);
    await merged(stays, goes);
    expect(await one(`SELECT birth_date_ad::text AS born, occupation, current_address, gotra, gotra_checked_at::date::text AS checked,
        profile_visibility, dob_visibility, show_in_family_line FROM persons WHERE id=$1`, [stays])).toEqual({
      born: '1970-03-05', occupation: 'Made-up work', current_address: 'Made-up Lane', gotra: 'काल्पनिक', checked: '2020-01-02',
      profile_visibility: 'PRIVATE', dob_visibility: 'PRIVATE', show_in_family_line: false,
    });
    expect((await q('SELECT source FROM person_names WHERE person_id=$1 ORDER BY is_primary', [stays])).map((n) => n.source))
      .toEqual(['self_reported', 'verified']);
    // The closed record keeps what it had.
    expect((await record(goes)).current_address).toBe('Other Lane');
  });

  it('keeps a child protected, whichever record or choice said so', async () => {
    const [stays, goes] = await two();
    await q('UPDATE persons SET is_minor_protected=TRUE WHERE id=$1', [goes]);
    await merged(stays, goes);
    expect((await record(stays)).is_minor_protected).toBe(true);

    const adult = await person(), child = await person({ birth: '2020-01-01' });
    await merged(adult, child);
    expect((await record(adult)).is_minor_protected).toBe(true);
  });

  it('refuses dates that contradict each other, and a record removed at the person’s request', async () => {
    const early = await person({ birth: null, living: 'DECEASED' }), late = await person({ birth: '1990-01-01', living: 'DECEASED' });
    await q("UPDATE persons SET death_date_ad='1950-01-01' WHERE id=$1", [early]);
    const contradiction = await merge(early, late);
    expect([contradiction.status, contradiction.body.errorCode]).toEqual([400, ErrorCode.MERGE_CONFLICT_UNRESOLVED]);

    const [stays, goes] = await two();
    await q('UPDATE persons SET privacy_redacted_at=NOW() WHERE id=$1', [stays]);
    const removed = await merge(stays, goes);
    expect([removed.status, removed.body.errorCode]).toEqual([409, 'CANNOT_MERGE_REMOVED_RECORD']);
  });

  it('refuses two open “this is me” requests in clear words, and carries a single one over', async () => {
    const claim = async (target: string) => q(`INSERT INTO profile_claims(target_person_id,claimant_user_id,relationship_description,statement_of_truth)
      VALUES($1,$2,'Fictional',TRUE)`, [target, await f.account(null, Role.REGISTERED_USER)]);
    const [stays, goes] = await two();
    await claim(stays);
    await claim(goes);
    const res = await merge(stays, goes);
    expect([res.status, res.body.errorCode]).toEqual([409, 'CANNOT_MERGE_OPEN_CLAIMS']);
    expect((await record(goes)).is_archived).toBe(false);

    const [kept, gone] = await two();
    await claim(gone);
    await merged(kept, gone);
    expect(await q('SELECT 1 FROM profile_claims WHERE target_person_id=$1', [kept])).toHaveLength(1);
  });

  it('carries marriages written in one direction, and one parent link with what both knew', async () => {
    const [stays, goes] = await two();
    const husband = await person(), mother = await person();
    await q("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,marriage_date_bs) VALUES($1,$2,'CURRENT','VERIFIED','2050-02-03')", [husband, goes]);
    await q("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'UNVERIFIED')", [mother, stays]);
    await q("INSERT INTO parent_links(parent_id,child_id,confidence,notes) VALUES($1,$2,'VERIFIED','Fictional family book')", [mother, goes]);
    await merged(stays, goes);
    expect(await q('SELECT person_id, spouse_id, marriage_date_bs FROM spouse_links WHERE $1 IN (person_id, spouse_id)', [stays]))
      .toEqual([{ person_id: husband, spouse_id: stays, marriage_date_bs: '2050-02-03' }]);
    expect(await q('SELECT parent_id, confidence, notes FROM parent_links WHERE child_id=$1', [stays]))
      .toEqual([{ parent_id: mother, confidence: 'VERIFIED', notes: 'Fictional family book' }]);
  });

  it('keeps the home on the map, the memorial and the remembrance days', async () => {
    const owner = await member();
    const stays = await person();
    await q(`INSERT INTO household_locations(owner_user_id,person_id,branch_id,title,district,municipality,visibility,map_consent,status)
      VALUES($1,$2,$3,'Made-up home','Made-up district','Made-up town','IMMEDIATE_FAMILY',FALSE,'WITHDRAWN')`, [owner.userId, owner.personId, f.branchId]);
    await merged(stays, owner.personId);
    expect(await one('SELECT person_id, visibility, map_consent, status FROM household_locations WHERE owner_user_id=$1', [owner.userId]))
      .toEqual({ person_id: stays, visibility: 'IMMEDIATE_FAMILY', map_consent: false, status: 'WITHDRAWN' });

    const [kept, gone] = await two({ living: 'DECEASED' });
    const approved = await id(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,status,proposed_changes,reason)
      VALUES($1,$2,'UPDATE_PERSON','APPROVED','{}','Fictional') RETURNING id`, [gone, admin.userId]);
    const memorial = (p: string, words: string | null, tithi: string | null) => q(
      `INSERT INTO person_memorials(person_id,created_from_change_request_id,biography,death_tithi_text,death_tithi_source)
       VALUES($1,$2,$3,$4::text,CASE WHEN $4::text IS NULL THEN NULL ELSE 'FAMILY_KNOWLEDGE' END)`, [p, approved, words, tithi]);
    await memorial(kept, 'Survivor words', null);
    await memorial(gone, 'Other words', 'Made-up tithi');
    await q('INSERT INTO shraddha_people(person_id,remember) VALUES($1,TRUE),($2,FALSE)', [kept, gone]);
    const day = (p: string, year: number, audience: string) => id(
      `INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,audience) VALUES($1,$2,'AD','2027-01-01',$3) RETURNING id`, [p, year, audience]);
    await day(kept, 2083, 'LINE');
    const unseen = await day(gone, 2083, 'CLOSE'), carried = await day(gone, 2084, 'LINE');
    await merged(kept, gone);
    expect(await one('SELECT biography, death_tithi_text, death_tithi_source FROM person_memorials WHERE person_id=$1', [kept]))
      .toEqual({ biography: 'Survivor words', death_tithi_text: 'Made-up tithi', death_tithi_source: 'FAMILY_KNOWLEDGE' });
    expect(await q('SELECT remember FROM shraddha_people WHERE person_id=$1', [kept])).toEqual([{ remember: false }]);
    expect(await q('SELECT id, year_bs, audience FROM shraddha_days WHERE person_id=$1 ORDER BY year_bs', [kept]))
      .toEqual([{ id: expect.any(String), year_bs: 2083, audience: 'CLOSE' }, { id: carried, year_bs: 2084, audience: 'LINE' }]);
    expect((await one('SELECT person_id FROM shraddha_days WHERE id=$1', [unseen])).person_id).toBe(gone);
  });

  it('moves a guardian, and ends it when the record that stays is somebody’s own', async () => {
    const guardian = await f.account(null), other = await f.account(null);
    const [stays, goes] = await two({ birth: '2018-01-01' });
    const add = (minor: string, account: string) => q('INSERT INTO person_guardians(minor_person_id,guardian_account_id) VALUES($1,$2)', [minor, account]);
    await add(goes, guardian);
    await add(stays, other);
    await add(goes, other);
    await merged(stays, goes);
    expect(await q("SELECT guardian_account_id AS g FROM person_guardians WHERE minor_person_id=$1 AND status='active' ORDER BY 1", [stays]))
      .toEqual([guardian, other].sort().map((g) => ({ g })));

    const grown = await member(), twin = await person();
    await add(twin, guardian);
    await merged(grown.personId, twin);
    expect(await q("SELECT 1 FROM person_guardians WHERE minor_person_id=ANY($1) AND status='active'", [[grown.personId, twin]])).toEqual([]);
  });

  it('keeps one invitation to an event, with the answer that was given', async () => {
    const [stays, goes] = await two();
    const event = () => id(`INSERT INTO calendar_events(host_user_id,title,event_type,audience_scope,starts_at) VALUES($1,'Made-up gathering','GENERAL_EVENT','INVITED_ONLY',NOW()+INTERVAL '30 days') RETURNING id`, [admin.userId]);
    const invite = (e: string, p: string, answer: string) => q('INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status) VALUES($1,$2,$3)', [e, p, answer]);
    const both = await event(), only = await event();
    await invite(both, stays, 'INVITED');
    await invite(both, goes, 'GOING');
    await invite(only, goes, 'MAYBE');
    await merged(stays, goes);
    expect(await q('SELECT event_id, rsvp_status FROM event_invitations WHERE invited_person_id=$1 AND revoked_at IS NULL ORDER BY rsvp_status', [stays]))
      .toEqual([{ event_id: both, rsvp_status: 'GOING' }, { event_id: only, rsvp_status: 'MAYBE' }]);
  });

  it('stops invitations to join that open the closed record, and keeps the codes and follows working', async () => {
    const owner = await member(), stays = await person(), follower = await f.account(null), relative = await member();
    const goes = owner.personId;
    const link = await id(`INSERT INTO person_link_invitations(target_person_id,issuer_user_id,recipient_channel,recipient_hash,token_hash,creation_key,payload_hash,reason,expires_at)
      VALUES($1,$2,'EMAIL',repeat('a',64),repeat('b',64),gen_random_uuid(),repeat('c',64),'Fictional',NOW()+INTERVAL '1 day') RETURNING id`, [goes, admin.userId]);
    const joining = await id(`INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,expires_at)
      VALUES($1,$2,$3,'SIBLING',repeat('d',64),NOW()+INTERVAL '1 day') RETURNING id`, [goes, relative.userId, relative.personId]);
    const sent = await id(`INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,expires_at)
      VALUES($1,$2,$3,'SIBLING',repeat('e',64),NOW()+INTERVAL '1 day') RETURNING id`, [relative.personId, owner.userId, goes]);
    const qr = (target: string, by: { userId: string; personId: string }, token: string) => id(`INSERT INTO qr_join_codes(target_person_id,inviter_user_id,inviter_person_id,inviter_session_id,token_hash,expires_at)
      VALUES($1,$2,$3,gen_random_uuid(),repeat($4,64),NOW()+INTERVAL '5 minutes') RETURNING id`, [target, by.userId, by.personId, token]);
    const shown = await qr(goes, relative, 'a'), showing = await qr(relative.personId, { userId: owner.userId, personId: goes }, 'b');
    const code = await id(`INSERT INTO family_codes(code_hash,issuer_account_id,issuer_person_id) VALUES(repeat('f',64),$1,$2) RETURNING id`, [owner.userId, goes]);
    await q(`INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::uuid::text,$2)`, [follower, goes]);
    await merged(stays, goes);
    expect(await one('SELECT target_person_id AS t, revoked_at IS NOT NULL AS stopped FROM person_link_invitations WHERE id=$1', [link])).toEqual({ t: stays, stopped: true });
    expect(await one('SELECT target_person_id AS t, status FROM relative_invitations WHERE id=$1', [joining])).toEqual({ t: stays, status: 'CANCELLED' });
    expect(await one('SELECT inviter_person_id AS p, status FROM relative_invitations WHERE id=$1', [sent])).toEqual({ p: stays, status: 'OPEN' });
    expect(await one('SELECT target_person_id AS t, status FROM qr_join_codes WHERE id=$1', [shown])).toEqual({ t: stays, status: 'CANCELLED' });
    expect(await one('SELECT inviter_person_id AS p, status FROM qr_join_codes WHERE id=$1', [showing])).toEqual({ p: stays, status: 'OPEN' });
    expect((await one('SELECT issuer_person_id AS p FROM family_codes WHERE id=$1', [code])).p).toBe(stays);
    expect(await q('SELECT person_id, target_key FROM notification_follows WHERE user_id=$1', [follower])).toEqual([{ person_id: stays, target_key: stays }]);
  });

  it('keeps waiting requests, open tree changes and “two different people” with the record that stays', async () => {
    const [stays, goes] = await two();
    const parent = await member(), lookalike = await person();
    const asked = await id(`INSERT INTO link_requests(parent_person_id,parent_account_id,child_person_id,proposer_account_id,proposer_relation,expires_at)
      VALUES($1,$2,$3,$2,'CHILD_OF_ME',NOW()+INTERVAL '1 day') RETURNING id`, [parent.personId, parent.userId, goes]);
    const change = await id(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,proposed_changes,reason)
      VALUES($1,$2,'ADD_SPOUSE',jsonb_build_object('spousePersonId',$3::text),'Fictional') RETURNING id`, [parent.personId, parent.userId, goes]);
    await q(`INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals,status)
      VALUES($1,$2,0.8,'{}','NOT_A_DUPLICATE')`, [goes, lookalike].sort());
    await merged(stays, goes);
    expect(await one('SELECT child_person_id AS c, status FROM link_requests WHERE id=$1', [asked])).toEqual({ c: stays, status: 'proposed' });
    expect((await one("SELECT proposed_changes->>'spousePersonId' AS p FROM genealogy_change_requests WHERE id=$1", [change])).p).toBe(stays);
    expect(await q('SELECT status FROM duplicate_candidates WHERE person_a_id=$1 AND person_b_id=$2', [stays, lookalike].sort()))
      .toEqual([{ status: 'NOT_A_DUPLICATE' }]);
  });

  it('keeps somebody who was left out of an event left out, and somebody chosen chosen', async () => {
    const organiser = await member(), relative = await member(), stays = await person();
    await f.parent(organiser.personId, relative.personId);
    await f.parent(organiser.personId, stays);
    const chosen = relative.personId;
    await merged(stays, chosen);
    const preview = await call(organiser, 'post', '/calendar/events/preview',
      { audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [chosen] } });
    expect([preview.status, preview.body.recipients?.map((r: { personId: string }) => r.personId)]).toEqual([201, [stays]]);
    const left = await call(organiser, 'post', '/calendar/events/preview',
      { audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'DEFAULT', excludePersonIds: [chosen] } });
    expect([left.status, left.body.recipients?.map((r: { personId: string }) => r.personId)]).toEqual([201, []]);
  });
});
