import { freezeDate } from './helpers/date-fixture';
import { claimDecidableAlone } from '../src/database/repositories/addition-reviewers';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { syncFamilyAdminRoles, startMembership } from '../src/database/repositories/families';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { readSurface } from './helpers/read-surface';
import { duringTreeChange } from './helpers/tree-change';

const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

/**
 * SOLO-50 (real PostgreSQL): a single admin decides alone only while nobody else in the family can confirm; it is
 * written down and can be undone for 7 days. Fictional names only.
 */
describe('SOLO-50: a single admin decides alone', () => {
  let t: BranchFamily;
  const saved = process.env.FAMILY_DISTANT_JOIN_ENABLED;

  beforeAll(async () => {
    process.env.FAMILY_DISTANT_JOIN_ENABLED = 'true';
    t = await branchFamily('solo_admin_solo50');
  }, 240000);

  afterAll(async () => {
    if (saved === undefined) delete process.env.FAMILY_DISTANT_JOIN_ENABLED;
    else process.env.FAMILY_DISTANT_JOIN_ENABLED = saved;
    await t?.close();
  });

  const one = async (sql: string, params: unknown[] = []) => (await t.db.query(sql, params)).rows[0];

  const newAccount = async (name: string): Promise<Who> => {
    const userId = await t.f.account(
      { personalProfile: { fullName: name, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-05-10' } } },
      Role.REGISTERED_USER,
    );
    await t.db.query('INSERT INTO account_email_identities (user_id, email, verified_at) VALUES ($1, $2, NOW())',
      [userId, `solo-${randomUUID().slice(0, 12)}@example.org`]);
    return { userId, personId: '', token: await t.f.token(userId) };
  };

  /** A new family with its founder as the only account, and one free record beside them. */
  const soloFamily = async () => {
    const family: string = (await one("INSERT INTO families (name_english, status) VALUES ('Solo Madeup', 'ACTIVE') RETURNING id")).id;
    const branch: string = (await one('INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ($1, $2, $2, $3) RETURNING id',
      [`B-SOLO-${randomUUID().slice(0, 8)}`, 'Solo', family])).id;
    const person = async (name: string, born = '1980-01-01'): Promise<string> => {
      const id: string = (await one(`INSERT INTO persons (gender, living_status, family_id, branch_id, birth_date_ad, profile_visibility, generation)
        VALUES ('MALE', 'LIVING', $1, $2, $3, 'VERIFIED_COMMUNITY', 3) RETURNING id`, [family, branch, born])).id;
      await t.db.query(`INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
        VALUES ($1, 'en', $2, 'Madeup', $3, TRUE)`, [id, name, `${name} Madeup`]);
      return id;
    };
    const member = async (name: string, role: 'OWNER' | 'ADMIN' | 'MEMBER', personId?: string): Promise<Who> => {
      const pid = personId ?? (await person(name));
      const who = await newAccount(`${name} Madeup`);
      await t.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [who.userId, Role.VERIFIED_MEMBER, branch]);
      await t.f.link(who.userId, pid);
      await startMembership(t.db, who.userId, pid);
      await t.db.query('UPDATE family_memberships SET role = $3 WHERE account_id = $1 AND family_id = $2', [who.userId, family, role]);
      await syncFamilyAdminRoles(t.db, who.userId, family);
      return { ...who, personId: pid };
    };
    const owner = await member('Founder', 'OWNER');
    const spot = await person('Freespot');
    const parent = (a: string, b: string) => t.db.query(
      "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3)", [a, b, family]);
    const waiting = async (name = 'Waiter') => {
      const invite = await t.must(owner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const who = await newAccount(`${name} Madeup`);
      const row = await t.must(who, 'post', '/distant-join/unplaced/accept', { token: invite.token });
      return { who, id: row.id as string };
    };
    const claim = async (personId: string) => {
      const who = await newAccount('Claimer Madeup');
      const id: string = (await one(`INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, statement_of_truth)
        VALUES ($1, $2, 'PENDING_TIER1', 'I am this person', TRUE) RETURNING id`, [personId, who.userId])).id;
      return { who, id };
    };
    return { family, branch, person, member, owner, spot, parent, waiting, claim };
  };

  const account = (who: Who) => one('SELECT person_id FROM user_accounts WHERE id = $1', [who.userId]);
  const unplaced = async (id: string) => (await one('SELECT status FROM unplaced_memberships WHERE id = $1', [id])).status;
  const decisions = async (family: string) => (await t.db.query('SELECT * FROM sole_admin_decisions WHERE family_id = $1', [family])).rows;
  const place = (who: Who, id: string, personId: string) => t.call(who, 'post', `/distant-join/unplaced/${id}/place-existing`, { personId });
  const path = (who: Who, id: string, owner: string, name = 'Newchild Madeup') => t.call(who, 'post', `/distant-join/unplaced/${id}/place-path`, {
    targetName: name,
    steps: [{ name: 'Founder', relation: 'SELF', personId: owner, isInTree: true }, { name, relation: 'CHILD', isInTree: false }],
  });
  const vouch = (who: Who, id: string) => t.call(who, 'post', `/claims/${id}/tier1-review`, { decision: 'VOUCHED', notes: 'yes' });
  const approve = (who: Who, id: string) => t.call(who, 'post', `/claims/${id}/tier2-review`, { decision: 'APPROVED', notes: 'yes' });
  const undo = (who: Who, id: string) => t.call(who, 'post', `/claims/alone-decisions/${id}/undo`);

  describe('placing somebody', () => {
    it('one admin places an existing person alone, and it is written down', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      expect((await t.must(f.owner, 'get', `/distant-join/unplaced/${w.id}/alone?personId=${f.spot}`)).alone).toBe(true);
      const placed = await place(f.owner, w.id, f.spot);
      expect([placed.status, placed.body.status]).toEqual([200, 'JOINED']);
      expect((await account(w.who)).person_id).toBe(f.spot);
      expect(await unplaced(w.id)).toBe('PLACED');
      expect(await decisions(f.family)).toHaveLength(1);
      const history = await one("SELECT new_value FROM audit_outbox WHERE action = 'DISTANT_JOIN_CONFIRMED' AND entity_id = $1",
        [placed.body.distantJoinId]);
      expect(history.new_value.appliedWithoutSecondAdmin).toBe(true);
    });

    it('one admin adds with relatives alone: the record is made and the account has it', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      const res = await path(f.owner, w.id, f.owner.personId);
      expect([res.status, res.body.joined, res.body.message]).toEqual([200, true, undefined]);
      const personId = (await account(w.who)).person_id;
      expect(personId).toBeTruthy();
      expect(await one('SELECT 1 AS ok FROM parent_links WHERE parent_id = $1 AND child_id = $2', [f.owner.personId, personId])).toBeTruthy();
      // A new child record with no date would count as a child: the adult's own date goes with it.
      expect(await one('SELECT birth_date_ad::text AS born, birth_source, is_minor_protected FROM persons WHERE id = $1', [personId]))
        .toEqual({ born: '1990-05-10', birth_source: 'self_reported', is_minor_protected: false });
      const request = await one('SELECT status, review_notes FROM genealogy_change_requests WHERE id = $1', [res.body.changeRequestIds[0]]);
      expect(request.status).toBe('APPROVED');
      expect(await one("SELECT 1 AS ok FROM audit_outbox WHERE action = 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN' AND entity_id = $1",
        [res.body.changeRequestIds[0]])).toBeTruthy();
    });

    it('still needs two with a second admin, for both ways', async () => {
      const f = await soloFamily();
      const second = await f.member('Secondadmin', 'ADMIN');
      const w = await f.waiting();
      expect((await t.must(f.owner, 'get', `/distant-join/unplaced/${w.id}/alone?personId=${f.spot}`)).alone).toBe(false);
      const placed = await place(f.owner, w.id, f.spot);
      expect(placed.body.status).toBe('WAITING_SECOND');
      expect((await account(w.who)).person_id).toBeNull();
      const own = await t.call(f.owner, 'post', `/distant-join/second-yes/${placed.body.distantJoinId}/answer`, { decision: 'YES' });
      expect(own.body.errorCode).toBe('SECOND_YES_SELF_NOT_ALLOWED');
      await t.must(second, 'post', `/distant-join/second-yes/${placed.body.distantJoinId}/answer`, { decision: 'YES' });
      expect((await account(w.who)).person_id).toBe(f.spot);

      const w2 = await f.waiting('Other');
      const res = await path(f.owner, w2.id, f.owner.personId);
      expect(res.body.joined).toBeUndefined();
      expect((await account(w2.who)).person_id).toBeNull();
      expect((await one('SELECT status FROM genealogy_change_requests WHERE id = $1', [res.body.changeRequestIds[0]])).status).toBe('PENDING');
      expect(await decisions(f.family)).toHaveLength(0);
    });

    it('still needs two with a closer relative who has an account', async () => {
      const f = await soloFamily();
      const dad = await f.person('Olddad', '1950-01-01');
      const sibling = await f.member('Sibling', 'MEMBER');
      await f.parent(dad, f.spot);
      await f.parent(dad, sibling.personId);
      const w = await f.waiting();
      const placed = await place(f.owner, w.id, f.spot);
      expect(placed.body.status).toBe('WAITING_SECOND');
      const own = await t.call(f.owner, 'post', `/distant-join/second-yes/${placed.body.distantJoinId}/answer`, { decision: 'YES' });
      expect(own.status).toBe(403);
      await t.must(sibling, 'post', `/distant-join/second-yes/${placed.body.distantJoinId}/answer`, { decision: 'YES' });
    });

    it('does not pass over an admin being named at the same moment', async () => {
      const f = await soloFamily();
      const later = await f.member('Lateradmin', 'MEMBER');
      const w = await f.waiting();
      let asked!: Promise<{ status: number; body: any }>;
      await t.db.transaction(async (tx) => {
        // As naming an admin does: the family row is held while the role changes.
        await tx.query('SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [f.family]);
        await tx.query("UPDATE family_memberships SET role = 'ADMIN' WHERE account_id = $1 AND family_id = $2", [later.userId, f.family]);
        await syncFamilyAdminRoles(tx, later.userId, f.family);
        asked = place(f.owner, w.id, f.spot).then((r) => r);
        await new Promise((done) => setTimeout(done, 1000));
      });
      const answer = await asked;
      expect([answer.status, answer.body.status]).toEqual([200, 'WAITING_SECOND']);
      expect((await account(w.who)).person_id).toBeNull();
    });

    it('refuses an ordinary member, an admin of another family and the applicant, whose second account does not help', async () => {
      const f = await soloFamily();
      const other = await soloFamily();
      const ordinary = await f.member('Ordinary', 'MEMBER');
      const w = await f.waiting();
      for (const who of [ordinary, other.owner, w.who]) {
        const res = await place(who, w.id, f.spot);
        expect([403, 404]).toContain(res.status);
        expect([403, 404]).toContain((await path(who, w.id, f.owner.personId)).status);
      }
      // The applicant's other account is an ordinary member here: it neither places them nor makes the admin wait.
      expect((await place(f.owner, w.id, f.spot)).body.status).toBe('JOINED');
      expect((await account(w.who)).person_id).toBe(f.spot);
      const [decision] = await decisions(f.family);
      for (const who of [ordinary, other.owner, w.who]) expect((await undo(who, decision.id)).status).toBe(404);
      expect((await t.call(other.owner, 'get', `/claims/alone-decisions?familyId=${f.family}`)).status).toBe(403);
    });

    it('a suspended second admin does not count, and one who only blocked the admin still does', async () => {
      const f = await soloFamily();
      const second = await f.member('Secondadmin', 'ADMIN');
      await t.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [f.owner.userId, second.userId]);
      const w = await f.waiting();
      expect((await t.must(f.owner, 'get', `/distant-join/unplaced/${w.id}/alone?personId=${f.spot}`)).alone).toBe(false);
      await t.db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [second.userId]);
      expect((await place(f.owner, w.id, f.spot)).body.status).toBe('JOINED');
    });

    it('under 18 stays refused', async () => {
      const f = await soloFamily();
      const child = await f.person('Child', `${new Date().getUTCFullYear() - 10}-01-01`);
      const w = await f.waiting();
      expect((await place(f.owner, w.id, child)).body.errorCode).toBe('MINOR_NOT_ALLOWED');
    });

    it('private branch: the family owner learns nothing and cannot place there', async () => {
      const { dharan } = await t.branches();
      await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      const invite = await t.must(t.who.Pokowner, 'post', '/distant-join/unplaced/invites', { kind: 'NEEDS_PLACE' });
      const who = await newAccount('Walled Madeup');
      const row = await t.must(who, 'post', '/distant-join/unplaced/accept', { token: invite.token });
      const hidden = await t.person('Prvfree');
      await t.parent('Prvcousin', 'Prvfree');
      expect((await place(t.who.Pokowner, row.id, hidden)).status).toBe(404);
      expect((await t.call(t.who.Pokowner, 'get', `/distant-join/unplaced/${row.id}/alone?personId=${hidden}`)).status).toBe(404);
      expect((await account(who)).person_id).toBeNull();

      // "This is me" inside it: the branch's one admin alone answers; the family owner, who cannot see it, may not.
      const claimer = await newAccount('Inside Madeup');
      const claim: string = (await one(`INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, statement_of_truth)
        VALUES ($1, $2, 'PENDING_TIER1', 'I am this person', TRUE) RETURNING id`, [hidden, claimer.userId])).id;
      expect((await approve(t.who.Pokowner, claim)).status).toBeGreaterThanOrEqual(400);
      expect((await account(claimer)).person_id).toBeNull();
      const cards = await t.must(t.who.Prvadmin, 'get', `/claims/to-decide?familyId=${t.family}`);
      expect(cards.map((card: any) => [card.id, card.alone])).toEqual([[claim, true]]);
      await t.must(t.who.Prvadmin, 'post', `/claims/${claim}/tier2-review`, { decision: 'APPROVED', notes: 'yes' });
      expect((await account(claimer)).person_id).toBe(hidden);
      expect((await t.call(t.who.Pokowner, 'get', `/claims/alone-decisions?familyId=${t.family}`)).body).toEqual([]);
      const mine = await t.must(t.who.Prvadmin, 'get', `/claims/alone-decisions?familyId=${t.family}`);
      expect(mine).toHaveLength(1);
      expect((await undo(t.who.Pokowner, mine[0].id)).status).toBe(404);
      await t.must(t.who.Prvadmin, 'post', `/claims/alone-decisions/${mine[0].id}/undo`);
      expect((await account(claimer)).person_id).toBeNull();
    });
  });

  describe('a distant invite the only admin sent', () => {
    it('waits for the admin’s own yes, which is enough', async () => {
      const f = await soloFamily();
      const issued = await t.must(f.owner, 'post', '/distant-join/invites', { targetPersonId: f.spot });
      const who = await newAccount('Faraway Madeup');
      const accepted = await t.must(who, 'post', '/distant-join/invites/accept', { token: issued.token });
      expect(accepted.status).toBe('WAITING_SECOND');
      expect((await account(who)).person_id).toBeNull();
      const list = await t.must(f.owner, 'get', '/distant-join/second-yes');
      expect(list.map((r: { id: string; alone?: boolean }) => [r.id, r.alone])).toEqual([[accepted.id, true]]);
      await t.must(f.owner, 'post', `/distant-join/second-yes/${accepted.id}/answer`, { decision: 'YES' });
      expect((await account(who)).person_id).toBe(f.spot);
      const [decision] = await decisions(f.family);
      await t.must(f.owner, 'post', `/claims/alone-decisions/${decision.id}/undo`);
      expect((await account(who)).person_id).toBeNull();
      expect((await one('SELECT status FROM distant_relative_joins WHERE id = $1', [accepted.id])).status).toBe('UNDONE');
    });
  });

  describe('“this is me” without an invitation', () => {
    it('SOLO-50: a BS-only child still needs two people despite an adult claimant date', async () => {
      const f = await soloFamily();
      await t.db.query('UPDATE persons SET birth_date_ad=NULL,birth_year_bs=2075,is_minor_protected=FALSE WHERE id=$1', [f.spot]);
      const c = await f.claim(f.spot);
      freezeDate('2026-12-31T20:45:00Z');
      try {
        expect(await claimDecidableAlone(t.db, c.id, f.owner.userId)).toBe(false);
      } finally { jest.useRealTimers(); }
    });

    it('one admin’s yes is enough', async () => {
      const f = await soloFamily();
      const c = await f.claim(f.spot);
      const cards = await t.must(f.owner, 'get', `/claims/to-decide?familyId=${f.family}`);
      expect(cards.map((card: any) => [card.id, card.alone, card.block])).toEqual([[c.id, true, null]]);
      const res = await approve(f.owner, c.id);
      expect([res.status, res.body.claim.status]).toEqual([201, 'APPROVED']);
      expect((await account(c.who)).person_id).toBe(f.spot);
      expect(await decisions(f.family)).toHaveLength(1);
    });

    it('also by vouching first, as the admin website does', async () => {
      const f = await soloFamily();
      const c = await f.claim(f.spot);
      expect((await vouch(f.owner, c.id)).status).toBe(201);
      expect((await approve(f.owner, c.id)).status).toBe(201);
    });

    it('also when the only admin is a close relative of the record, since nobody else could', async () => {
      const f = await soloFamily();
      await f.parent(f.owner.personId, f.spot);
      const c = await f.claim(f.spot);
      expect((await approve(f.owner, c.id)).status).toBe(201);
    });

    it('still needs two different people with a second admin, and the close relative stays out', async () => {
      const f = await soloFamily();
      const second = await f.member('Secondadmin', 'ADMIN');
      const c = await f.claim(f.spot);
      expect((await approve(f.owner, c.id)).status).toBe(400);
      expect((await vouch(f.owner, c.id)).status).toBe(201);
      const again = await approve(f.owner, c.id);
      expect([again.status, again.body.errorCode]).toEqual([403, 'CLAIM_4006']);
      expect((await approve(second, c.id)).status).toBe(201);
      expect(await decisions(f.family)).toHaveLength(0);

      const g = await soloFamily();
      await g.member('Secondadmin', 'ADMIN');
      await g.parent(g.owner.personId, g.spot);
      expect((await approve(g.owner, (await g.claim(g.spot)).id)).body.errorCode).toBe('CLAIM_4004');
    });

    it('never for a child, a member, or the claimant', async () => {
      const f = await soloFamily();
      const child = await f.person('Child', `${new Date().getUTCFullYear() - 10}-01-01`);
      const kid = await f.claim(child);
      expect((await approve(f.owner, kid.id)).status).toBe(400);
      const ordinary = await f.member('Ordinary', 'MEMBER');
      const c = await f.claim(f.spot);
      expect((await approve(ordinary, c.id)).status).toBe(403);
      expect((await approve(c.who, c.id)).status).toBe(403);
    });
  });

  describe('undo within 7 days', () => {
    it('puts the account back to waiting, keeps a record that was there, and works only once', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      await place(f.owner, w.id, f.spot);
      const list = await t.must(f.owner, 'get', `/claims/alone-decisions?familyId=${f.family}`);
      expect(list).toHaveLength(1);
      expect(list[0].personName.en).toBe('Freespot Madeup');
      await t.must(f.owner, 'post', `/claims/alone-decisions/${list[0].id}/undo`);
      expect((await account(w.who)).person_id).toBeNull();
      expect(await unplaced(w.id)).toBe('WAITING');
      expect((await one('SELECT is_archived, is_claimed FROM persons WHERE id = $1', [f.spot]))).toEqual({ is_archived: false, is_claimed: false });
      expect((await t.db.query("SELECT 1 FROM family_memberships WHERE account_id = $1 AND status = 'ACTIVE'", [w.who.userId])).rows).toHaveLength(0);
      expect((await t.db.query('SELECT 1 FROM user_roles WHERE user_id = $1 AND role = $2', [w.who.userId, Role.VERIFIED_MEMBER])).rows).toHaveLength(0);
      expect((await undo(f.owner, list[0].id)).status).toBe(409);
      expect(await t.must(f.owner, 'get', `/claims/alone-decisions?familyId=${f.family}`)).toEqual([]);

      // The undone account reads no more than one that is only waiting.
      const surface = readSurface(() => ({ ...t, A: { family: f.family, father: f.owner.personId, grandfather: f.spot, branch: f.branch,
        asha: f.owner, bina: f.owner, open: f.owner, ids: {} } }) as never, UNKNOWN);
      const leaked: string[] = [];
      for (const route of surface.readRoutes()) {
        for (const args of surface.targets(route)) {
          if (args.some((a) => !a)) continue;
          let i = 0;
          const url = route.replace(/:\w+/g, () => args[i++]);
          const query = surface.queries(route);
          const res = await t.call(w.who, 'get', query ? `${url}?${query}` : url);
          const body = JSON.stringify(res.body ?? '');
          if (body.includes('Founder Madeup') && !/^\/distant-join\/unplaced|^\/chat/.test(route)) leaked.push(route);
          if (body.includes('Freespot Madeup')) leaked.push(route);
        }
      }
      expect(leaked).toEqual([]);
    });

    it('archives a record made only by the decision, and keeps one something was attached to', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      await path(f.owner, w.id, f.owner.personId);
      const made = (await account(w.who)).person_id;
      await t.must(f.owner, 'post', `/claims/alone-decisions/${(await decisions(f.family))[0].id}/undo`);
      expect((await one('SELECT is_archived FROM persons WHERE id = $1', [made])).is_archived).toBe(true);
      expect((await account(w.who)).person_id).toBeNull();
      expect(await unplaced(w.id)).toBe('WAITING');

      const g = await soloFamily();
      const v = await g.waiting();
      await path(g.owner, v.id, g.owner.personId);
      const used = (await account(v.who)).person_id;
      await g.parent(used, await g.person('Grandchild', '2000-01-01'));
      await t.must(g.owner, 'post', `/claims/alone-decisions/${(await decisions(g.family))[0].id}/undo`);
      expect((await one('SELECT is_archived, is_claimed FROM persons WHERE id = $1', [used]))).toEqual({ is_archived: false, is_claimed: false });
      expect((await account(v.who)).person_id).toBeNull();
    });

    it.each(['created-goes', 'created-stays', 'created-goes-new-claimant'] as const)('SOLO-50: merge after an alone decision then undo (%s)', async (direction) => {
      const f = await soloFamily();
      const w = await f.waiting();
      const placed = await path(f.owner, w.id, f.owner.personId);
      expect(placed.body.joined).toBe(true);
      const made: string = (await account(w.who)).person_id;
      const other = await f.person('Duplicate');
      await t.db.query('UPDATE persons SET (generation, gender)=(SELECT generation, gender FROM persons WHERE id=$1) WHERE id=$2', [made, other]);
      const [stays, goes] = direction.startsWith('created-goes') ? [other, made] : [made, other];
      const [before] = await decisions(f.family);
      expect(before.created_persons.some((p: { id: string }) => p.id === made)).toBe(true);
      await t.db.query(`INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals)
        VALUES(LEAST($1::uuid,$2::uuid),GREATEST($1::uuid,$2::uuid),0.9,'{}')`, [stays, goes]);
      const merged = await t.call(f.owner, 'post', '/genealogy/duplicates/merge', {
        survivingPersonId: stays, mergedPersonId: goes, justificationReason: 'Fictional duplicate',
        survivingPersonVersion: (await one('SELECT version FROM persons WHERE id=$1', [stays])).version,
        mergedPersonVersion: (await one('SELECT version FROM persons WHERE id=$1', [goes])).version,
      });
      expect([merged.status, merged.body.message]).toEqual([201, undefined]);
      const [after] = await decisions(f.family);
      expect(after.person_id).toBe(stays);
      expect(after.created_persons).toEqual(before.created_persons);
      expect((await account(w.who)).person_id).toBe(stays);
      expect((await one('SELECT target_person_id FROM profile_claims WHERE id=$1', [after.claim_id])).target_person_id).toBe(stays);
      const listed = await t.must(f.owner, 'get', `/claims/alone-decisions?familyId=${f.family}`);
      expect(listed.map((d: { personId: string }) => d.personId)).toContain(stays);
      // A later identity correction must not make undo detach the new account on the survivor.
      let replacement: Who | undefined;
      if (direction === 'created-goes-new-claimant') {
        await t.db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [w.who.userId]);
        await t.db.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=FALSE,version=version+1 WHERE id=$1', [stays]);
        replacement = await f.member('Replacement', 'MEMBER', stays);
      }
      expect((await undo(f.owner, after.id)).status).toBe(201);
      expect((await account(w.who)).person_id).toBeNull();
      expect((await account(f.owner)).person_id).toBe(f.owner.personId);
      expect(await one('SELECT is_archived, is_claimed, claimed_user_id FROM persons WHERE id=$1', [stays]))
        .toEqual({ is_archived: false, is_claimed: !!replacement, claimed_user_id: replacement?.userId ?? null });
      if (replacement) expect((await account(replacement)).person_id).toBe(stays);
      expect(await one('SELECT is_archived, archive_reason FROM persons WHERE id=$1', [goes]))
        .toEqual({ is_archived: true, archive_reason: `MERGED_INTO:${stays}` });
      expect(await unplaced(w.id)).toBe('WAITING');
      expect((await undo(f.owner, after.id)).status).toBe(409);
    });

    it('is refused after 7 days, and a second admin named later may undo', async () => {
      const f = await soloFamily();
      const c = await f.claim(f.spot);
      await approve(f.owner, c.id);
      const [decision] = await decisions(f.family);
      await t.db.query("UPDATE sole_admin_decisions SET decided_at = NOW() - INTERVAL '8 days' WHERE id = $1", [decision.id]);
      const late = await undo(f.owner, decision.id);
      expect([late.status, late.body.errorCode]).toEqual([409, 'UNDO_NOT_POSSIBLE']);
      await t.db.query("UPDATE sole_admin_decisions SET decided_at = NOW() - INTERVAL '6 days' WHERE id = $1", [decision.id]);
      const second = await f.member('Secondadmin', 'ADMIN');
      expect((await undo(second, decision.id)).status).toBe(201);
      expect((await account(c.who)).person_id).toBeNull();
    });
  });

  // Rows a change of the tree takes after the tree: the family's (merging two records) and a request it moves.
  describe('beside a change of the tree', () => {
    const FAMILY_ROW = 'SELECT 1 FROM families WHERE id = $1 FOR UPDATE';

    it('placing an existing person makes no circle', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      const done = await duringTreeChange(t.db, FAMILY_ROW, [f.family], () => place(f.owner, w.id, f.spot));
      expect([done.status, done.body.status]).toEqual([200, 'JOINED']);
    });

    it('placing with relatives makes no circle', async () => {
      const f = await soloFamily();
      const w = await f.waiting();
      const done = await duringTreeChange(t.db, FAMILY_ROW, [f.family], () => path(f.owner, w.id, f.owner.personId));
      expect(done.status).toBeLessThan(300);
    });

    const distant = async () => {
      const f = await soloFamily();
      const issued = await t.must(f.owner, 'post', '/distant-join/invites', { targetPersonId: f.spot });
      const who = await newAccount('Queued Madeup');
      const accepted = await t.must(who, 'post', '/distant-join/invites/accept', { token: issued.token });
      const answer = () => t.call(f.owner, 'post', `/distant-join/second-yes/${accepted.id}/answer`, { decision: 'YES' });
      return { ...f, request: accepted.id as string, answer };
    };

    it('the second yes makes no circle', async () => {
      const f = await distant();
      const yes = await duringTreeChange(t.db, 'UPDATE distant_relative_joins SET status = status WHERE id = $1', [f.request], f.answer);
      expect(yes.status).toBe(200);
    });

    it('taking a decision back makes no circle', async () => {
      const f = await distant();
      expect((await f.answer()).status).toBe(200);
      const [decision] = await decisions(f.family);
      const back = await duringTreeChange(t.db, FAMILY_ROW, [f.family], () => undo(f.owner, decision.id));
      expect(back.status).toBe(201);
    });
  });

  it('migration 161 rolls back and applies again', async () => {
    const { readFileSync } = await import('fs');
    const { join } = await import('path');
    const sql = (name: string) => readFileSync(join(__dirname, '../../../database/migrations', name), 'utf8');
    await t.db.transaction(async (tx) => { await tx.query(sql('161_sole_admin_decisions.down.sql')); });
    await t.db.transaction(async (tx) => { await tx.query(sql('161_sole_admin_decisions.sql')); });
  });
});
