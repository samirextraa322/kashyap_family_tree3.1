import { ErrorCode, Role } from '@kashyap/contracts';
import { DuplicateService } from '../src/modules/genealogy/duplicate.service';
import { FamilyJoinsService } from '../src/modules/families/joins.service';
import { JoinClock } from '../src/modules/families/join-common';
import { grandFamilies, GrandFamilies, GrandFamily } from './helpers/grand-families';
import { Who } from './helpers/started-families';

/**
 * Joining families under a shared ancestor (docs/22): A01, A02, A03, A11, A12, A13, A16, two joins at the same
 * moment, the several marriages of decision 32 and the switch. Every name is made up; family A's carry "Zal".
 */
describe('Common ancestor: joins', () => {
  let t: GrandFamilies;
  let A: GrandFamily, B: GrandFamily, C: GrandFamily, D: GrandFamily, E: GrandFamily;
  let joins: FamilyJoinsService;
  /** Devendra in A, B, C, D; Bhim (above Devendra) in B and E. */
  let dev: Record<'A' | 'B' | 'C' | 'D', string>;
  let bhimB: string, bhimE: string;
  let days = 0;
  const DAY = 86_400_000;

  beforeAll(async () => {
    t = await grandFamilies('grand_joins');
    A = await t.family('Anju Zalkul');
    B = await t.family('Bina Bemrai');
    C = await t.family('Chet Dorvan');
    D = await t.family('Dil Fernando');
    E = await t.family('Esha Gurmit');
    dev = {
      A: await t.person(A.branch, 'Devendra Zalkul'), B: await t.person(B.branch, 'Devendra Bemrai'),
      C: await t.person(C.branch, 'Devendra Dorvan'), D: await t.person(D.branch, 'Devendra Fernando'),
    };
    bhimB = await t.person(B.branch, 'Bhim Bemrai');
    bhimE = await t.person(E.branch, 'Bhim Gurmit');
    await t.parent(bhimB, dev.B);
    joins = t.f.app.get(FamilyJoinsService, { strict: false });
    jest.spyOn(t.f.app.get(JoinClock, { strict: false }), 'now').mockImplementation(() => new Date(Date.now() + days * DAY));
  }, 240000);
  afterAll(async () => { await t?.close(); });

  beforeEach(async () => {
    days = 0;
    for (const table of ['family_ancestor_links', 'family_group_change_proposals', 'family_group_nodes', 'family_joins', 'family_groups', 'audit_outbox']) {
      await t.db.query(`DELETE FROM ${table}`);
    }
  });

  type Family = GrandFamily;
  const post = (who: Who, url: string, body: object) => t.call(who, 'post', url, body);
  const must = (who: Who, url: string, body: object) => t.must(who, 'post', url, body);
  const get = (who: Who, url: string) => t.call(who, 'get', url);
  const refused = async (res: PromiseLike<{ status: number; body: any }>, status: number, code: string) => {
    const r = await res;
    expect([r.status, r.body.errorCode]).toEqual([status, code]);
  };
  const invite = (a: Family, person: string) => must(a.who, '/family-joins', { familyId: a.family, ancestorPersonId: person }) as Promise<{ joinId: string; token: string; code: string }>;
  const accept = (b: Family, token: string, person: string, who: Who = b.who) =>
    post(who, '/family-joins/accept', { familyId: b.family, token, ancestorPersonId: person, agreeToCompare: true });
  const act = (f: Family, id: string, what: string, who: Who = f.who, body: object = {}) =>
    post(who, `/family-joins/${id}/${what}`, { familyId: f.family, ...body });
  const ok = async (res: PromiseLike<{ status: number; body: any }>) => {
    const r = await res;
    expect([r.status, r.body.errorCode, r.body.message]).toEqual([200, undefined, undefined]);
    return r.body;
  };
  /** Both sides have agreed to compare. */
  const compared = async (a: Family, personA: string, b: Family, personB: string) => {
    const asked = await invite(a, personA);
    await ok(accept(b, asked.token, personB));
    await ok(act(a, asked.joinId, 'compare-consent', a.who, { agree: true }));
    return asked.joinId;
  };
  /** Both sides have said yes: joined, or in the days to object. */
  const joined = async (a: Family, personA: string, b: Family, personB: string) => {
    const id = await compared(a, personA, b, personB);
    await ok(act(a, id, 'approve'));
    await ok(act(b, id, 'approve'));
    return id;
  };
  const row = async (id: string) => (await t.db.query('SELECT * FROM family_joins WHERE id = $1', [id])).rows[0];
  const groups = async () => (await t.db.query(
    `SELECT g.id, array_agg(COALESCE(n.family_id, n.child_group_id)::text ORDER BY COALESCE(n.family_id, n.child_group_id)::text) AS children
       FROM family_groups g JOIN family_group_nodes n ON n.group_id = g.id AND n.status <> 'SEPARATED'
      WHERE g.status = 'ACTIVE' GROUP BY g.id ORDER BY g.created_at`)).rows as Array<{ id: string; children: string[] }>;
  const activeLinks = async () => (await t.db.query("SELECT family_a, family_b FROM family_ancestor_links WHERE status = 'ACTIVE'")).rows.length;
  const closeness = async (f: Family, who: Who = f.who) => {
    const res = await get(who, `/family-groups?familyId=${f.family}`);
    expect(res.status).toBe(200);
    const families = (res.body.groups[0]?.families ?? []) as Array<{ familyId: string; closeness: string }>;
    return Object.fromEntries(families.map((x) => [x.familyId, x.closeness]));
  };
  const told = async (action: string) => (await t.db.query(
    'SELECT family_id, new_value FROM audit_outbox WHERE action = $1', [action])).rows as Array<{ family_id: string; new_value: { recipientIds: string[] } }>;
  /** Takes the account into a second family, with this role. */
  const alsoIn = async (who: Who, family: Family, role: string) => {
    await t.db.transaction(async (tx) => {
      await tx.query("SELECT set_config('kft.several_families_enabled', 'on', true)");
      await tx.query('INSERT INTO family_memberships (account_id, family_id, role) VALUES ($1, $2, $3)', [who.userId, family.family, role]);
    });
    return async () => { await t.db.query('DELETE FROM family_memberships WHERE account_id = $1 AND family_id = $2', [who.userId, family.family]); };
  };

  it('A01: an invitation that is not confirmed tells nothing of the other family, either way', async () => {
    const asked = await invite(A, dev.A);
    expect(asked.token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(asked.code).toMatch(/^[A-Z2-9]{10}$/);
    const kept = await row(asked.joinId);
    expect([kept.token_hash === asked.token, kept.code_hash === asked.code]).toEqual([false, false]);

    const look = await must(B.who, '/family-joins/look', { familyId: B.family, code: `${asked.code.slice(0, 5)}-${asked.code.slice(5).toLowerCase()}` });
    expect(Object.keys(look)).toEqual(['expiresAt']);
    const yes = await ok(accept(B, asked.token, dev.B));
    const theirs = await get(B.who, `/family-joins?familyId=${B.family}`);
    for (const answer of [yes, theirs.body]) expect(JSON.stringify(answer)).not.toMatch(new RegExp(`Zal|${A.family}|${dev.A}`));
    expect(yes).toMatchObject({ status: 'ASKED', side: 'B', otherFamilies: [], canApprove: false, canConsentToCompare: false });
    // Nor does the inviting side learn who answered before it agrees to compare.
    const mine = await get(A.who, `/family-joins/${asked.joinId}?familyId=${A.family}`);
    expect(mine.body).toMatchObject({ otherAnswered: true, otherFamilies: [], canConsentToCompare: true });
    expect(JSON.stringify(mine.body)).not.toMatch(new RegExp(`Bemrai|${B.family}|${dev.B}`));
    await refused(get(B.who, `/family-joins/${asked.joinId}/compare?familyId=${B.family}`), 409, 'JOIN_NOT_COMPARED');
    await refused(get(B.who, `/family-joins/${asked.joinId}/preview?familyId=${B.family}`), 409, 'JOIN_NOT_COMPARED');
    // A third family learns nothing, and the code is used up.
    await refused(get(C.who, `/family-joins/${asked.joinId}?familyId=${C.family}`), 404, 'JOIN_NOT_FOUND');
    await refused(accept(C, asked.token, dev.C), 404, 'JOIN_CODE_UNAVAILABLE');
    // No name goes into a record or a notice.
    const audit = (await t.db.query('SELECT new_value::text AS v FROM audit_outbox')).rows.map((r) => r.v).join();
    expect(audit).not.toMatch(/Zalkul|Bemrai|Devendra/);
    expect((await told('FAMILY_JOIN_ANSWERED')).map((n) => [n.family_id, n.new_value.recipientIds])).toEqual([[A.family, [A.who.userId]]]);
    // Over after seven days, and the same words for it.
    const later = await invite(C, dev.C);
    days = 8;
    await refused(post(B.who, '/family-joins/look', { familyId: B.family, token: later.token }), 404, 'JOIN_CODE_UNAVAILABLE');
    expect((await get(C.who, `/family-joins/${later.joinId}?familyId=${C.family}`)).body.status).toBe('EXPIRED');
  });

  it('A02: after both agree to compare, only the two chosen records are shown, and differences only warn', async () => {
    await t.db.query("UPDATE persons SET living_status = 'DECEASED', birth_date_ad = '1901-02-03' WHERE id = $1", [dev.A]);
    const asked = await invite(A, dev.A);
    await ok(accept(B, asked.token, dev.B));
    await refused(get(A.who, `/family-joins/${asked.joinId}/compare?familyId=${A.family}`), 409, 'JOIN_NOT_COMPARED');
    await ok(act(A, asked.joinId, 'compare-consent', A.who, { agree: true }));
    const seen = (await get(B.who, `/family-joins/${asked.joinId}/compare?familyId=${B.family}`)).body;
    const fields = ['birthYearAd', 'birthYearBs', 'deathYearAd', 'deathYearBs', 'deceased', 'gender', 'nameEnglish', 'nameNepali'];
    expect([Object.keys(seen.mine).sort(), Object.keys(seen.theirs).sort()]).toEqual([fields, fields]);
    expect(seen.theirs).toMatchObject({ nameEnglish: 'Devendra Zalkul', deceased: true, birthYearAd: 1901 });
    // A living person's years are not given, whatever the record holds.
    expect([seen.mine.deceased, seen.mine.birthYearAd]).toEqual([false, null]);
    expect(seen.differences).toMatchObject({ name: true, deceased: true, gender: false, spouses: false });
    expect(seen.hasWarnings).toBe(true);
    const preview = (await get(B.who, `/family-joins/${asked.joinId}/preview?familyId=${B.family}`)).body;
    expect(preview).toMatchObject({ myPeopleCount: expect.any(Number), upward: false, myFamilies: [{ familyId: B.family }], otherFamilies: [{ familyId: A.family }] });
    const own = (await t.db.query('SELECT count(*)::int AS n FROM persons WHERE family_id = $1 AND is_archived = FALSE', [B.family])).rows[0].n;
    expect(preview.myPeopleCount).toBe(own);
    // Neither record is changed.
    expect((await t.db.query('SELECT count(*)::int AS n FROM persons WHERE id = ANY($1) AND version = 1', [[dev.A, dev.B]])).rows[0].n).toBe(2);
    await t.db.query("UPDATE persons SET living_status = 'LIVING', birth_date_ad = '1980-01-01' WHERE id = $1", [dev.A]);
  });

  it('A02: a record in a private branch or of a living child cannot be chosen', async () => {
    const hidden = await t.person(A.branch, 'Hidden Zalkul'), child = await t.person(A.branch, 'Small Zalkul', '2020-01-01');
    const root = await t.person(A.branch, 'Root Zalkul');
    await t.parent(root, hidden);
    const branch = (await t.db.query(
      "INSERT INTO family_branches (family_id, name_english, is_private) VALUES ($1, 'Made-up private', TRUE) RETURNING id", [A.family])).rows[0].id;
    await t.db.query('INSERT INTO family_branch_roots (branch_id, person_id, family_id, is_first) VALUES ($1, $2, $3, TRUE)', [branch, root, A.family]);
    for (const person of [hidden, child, dev.B]) {
      await refused(post(A.who, '/family-joins', { familyId: A.family, ancestorPersonId: person }), 409, 'JOIN_ANCESTOR_NOT_AVAILABLE');
    }
    await t.db.query('DELETE FROM family_branch_roots WHERE branch_id = $1', [branch]);
    await t.db.query('DELETE FROM family_branches WHERE id = $1', [branch]);
    const member = await t.member(A.branch, 'Plain Zalkul');
    await refused(post(member, '/family-joins', { familyId: A.family, ancestorPersonId: dev.A }), 403, 'JOIN_ADMIN_REQUIRED');
    // Somebody who is not in the family cannot act for it.
    await refused(post(B.who, '/family-joins', { familyId: A.family, ancestorPersonId: dev.A }), 403, 'FAMILY_NOT_CHOSEN');
  });

  it('A03: a join needs the inviting side and then a different person for the other side', async () => {
    const id = await compared(A, dev.A, B, dev.B);
    await refused(act(B, id, 'approve'), 409, 'JOIN_NOT_YOUR_TURN');
    await ok(act(A, id, 'approve'));
    await ok(act(A, id, 'approve'));
    expect([(await row(id)).status, await groups()]).toEqual(['WAITING_B', []]);
    // The owner of A also runs B: they still cannot say yes for both.
    const leave = await alsoIn(A.who, B, 'ADMIN');
    await refused(act(B, id, 'approve', A.who), 409, 'JOIN_NEEDS_SECOND_PERSON');
    await expect(t.db.query('UPDATE family_joins SET approved_b_by = approved_a_by WHERE id = $1', [id])).rejects.toThrow('fj_distinct_approvers');
    await leave();
    await ok(act(B, id, 'approve'));
    expect((await row(id)).status).toBe('ACTIVE');
    expect((await groups()).map((g) => g.children)).toEqual([[A.family, B.family].sort()]);
    expect(await activeLinks()).toBe(1);
    // Nobody got a role in the other family, and no person moved.
    expect((await t.db.query('SELECT count(*)::int AS n FROM family_memberships WHERE account_id = $1', [B.who.userId])).rows[0].n).toBe(1);
    expect((await t.db.query('SELECT family_id FROM persons WHERE id = $1', [dev.B])).rows[0].family_id).toBe(B.family);
    expect((await told('FAMILY_JOIN_ACTIVATED')).map((n) => n.family_id).sort()).toEqual([A.family, B.family].sort());
    await refused(act(A, (await invite(A, dev.A)).joinId, 'approve'), 409, 'JOIN_NOT_COMPARED');
  });

  it('A11: joined records are still never merged', async () => {
    await joined(A, dev.A, B, dev.B);
    const version = async (id: string) => (await t.db.query('SELECT version FROM persons WHERE id = $1', [id])).rows[0].version;
    const userId = await t.f.account(null, Role.REGISTERED_USER);
    const merge = t.f.app.get(DuplicateService, { strict: false });
    const dto = {
      survivingPersonId: dev.A, mergedPersonId: dev.B, justificationReason: 'Made up: one person twice',
      survivingPersonVersion: await version(dev.A), mergedPersonVersion: await version(dev.B),
    };
    t.several(false);
    try {
      await expect(merge.mergePersons(dto, { id: userId, roles: [Role.SUPER_ADMIN] }))
        .rejects.toMatchObject({ response: { errorCode: 'CANNOT_MERGE_DIFFERENT_FAMILIES' } });
    } finally { t.several(true); }
  });

  it('A12: a separation gives seven days’ notice, can be cancelled, and then cuts what only that join held', async () => {
    const id = await joined(A, dev.A, B, dev.B);
    await ok(act(B, id, 'separate'));
    expect((await row(id)).status).toBe('SEPARATING');
    expect(await joins.runDue()).toEqual({ joined: 0, separated: 0 });
    await ok(act(A, id, 'cancel-separation'));
    expect((await row(id)).status).toBe('ACTIVE');
    await ok(act(A, id, 'separate'));
    days = 6.9;
    expect([await joins.runDue(), (await groups()).length]).toEqual([{ joined: 0, separated: 0 }, 1]);
    days = 7.1;
    await refused(act(B, id, 'cancel-separation'), 409, 'JOIN_SEPARATION_OVER');
    const both = await Promise.all([joins.runDue(), joins.runDue()]);
    expect(both[0].separated + both[1].separated).toBe(1);
    expect([(await row(id)).status, await groups(), await activeLinks()]).toEqual(['SEPARATED', [], 0]);
    expect((await t.db.query("SELECT status FROM family_groups")).rows.map((r) => r.status)).toEqual(['DISSOLVED']);
    expect((await get(A.who, `/family-groups?familyId=${A.family}`)).body).toEqual({ groups: [] });
    // Both records are still there.
    expect((await t.db.query('SELECT count(*)::int AS n FROM persons WHERE id = ANY($1) AND is_archived = FALSE', [[dev.A, dev.B]])).rows[0].n).toBe(2);
  });

  it('A12: when a branch below leaves, the one that stays moves up; a higher join’s own cut leaves the smaller one', async () => {
    const low = await joined(A, dev.A, B, dev.B);
    const inner = (await groups())[0].id;
    const high = await joined(B, bhimB, E, bhimE);
    days = 7.1;
    await joins.runDue();
    expect((await row(high)).status).toBe('ACTIVE');
    const outer = (await row(high)).target_group_id;
    expect((await groups()).find((g) => g.id === outer)!.children).toEqual([inner, E.family].sort());
    // A higher join still waiting is sent back when the tree under it changes.
    const waiting = await compared(B, bhimB, C, dev.C);
    await ok(act(B, waiting, 'approve'));

    await ok(act(A, low, 'separate'));
    days = 14.5;
    await joins.runDue();
    expect(await groups()).toEqual([{ id: outer, children: [B.family, E.family].sort() }]);
    expect((await t.db.query('SELECT status FROM family_groups WHERE id = $1', [inner])).rows[0].status).toBe('DISSOLVED');
    // The link that held A ended; the one between B and E stands.
    expect((await t.db.query("SELECT family_b, status FROM family_ancestor_links ORDER BY status")).rows)
      .toEqual([{ family_b: E.family, status: 'ACTIVE' }, { family_b: B.family, status: 'ENDED' }]);
    expect((await row(waiting))).toMatchObject({ status: 'COMPARED', approved_a_by: null });
    expect(await closeness(A)).toEqual({});

    // And the other way round: cutting the higher join keeps the lower one.
    await t.db.query("UPDATE family_joins SET status = 'WITHDRAWN' WHERE id = $1", [waiting]);
    const again = await joined(A, dev.A, B, dev.B);
    days = 22;
    await joins.runDue();
    expect((await row(again)).status).toBe('ACTIVE');
    await ok(act(E, high, 'separate'));
    days = 30;
    await joins.runDue();
    expect((await groups()).map((g) => g.children)).toEqual([[A.family, B.family].sort()]);
    expect(await activeLinks()).toBe(1);
  });

  it('A13: after a join, a parent edit that would close a circle across the two families is refused', async () => {
    const above = await t.person(A.branch, 'Above Zalkul'), kid = await t.person(A.branch, 'Kid Zalkul'), kidB = await t.person(B.branch, 'Kid Bemrai');
    await t.parent(above, dev.A);
    await t.parent(dev.B, kidB);
    const id = await joined(A, dev.A, B, dev.B);
    // A second record both families agreed is one person (no route makes these yet).
    await t.db.query(`INSERT INTO family_ancestor_links (join_id, family_a, person_a_id, family_b, person_b_id, link_kind)
      VALUES ($1, $2, $3, $4, $5, 'MATCHED_RELATIVE')`, [id, A.family, kid, B.family, kidB]);
    const editor = await t.admin(A, 'Editor Zalkul');
    await refused(post(editor, `/genealogy/people/${above}/parents`, { parentId: kid }), 400, ErrorCode.CYCLE_DETECTED);
    expect((await t.db.query('SELECT 1 FROM parent_links WHERE child_id = $1', [above])).rows).toEqual([]);
    await t.db.query('DELETE FROM parent_links WHERE child_id IN ($1, $2)', [dev.A, kidB]);
  });

  it('two joins at the same moment: one is made, the other needs a new yes', async () => {
    const one = await compared(A, dev.A, B, dev.B);
    const two = await compared(A, dev.A, C, dev.C);
    await ok(act(A, one, 'approve'));
    await ok(act(A, two, 'approve'));
    const both = await Promise.all([act(B, one, 'approve'), act(C, two, 'approve')]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 409]);
    expect([(await groups()).length, await activeLinks()]).toEqual([1, 1]);
    const states = [await row(one), await row(two)].sort((x, y) => x.status.localeCompare(y.status));
    expect(states.map((r) => [r.status, r.approved_a_by, r.approved_b_by].map((v) => v && (v.length > 20 ? 'someone' : v))))
      .toEqual([['ACTIVE', 'someone', 'someone'], ['COMPARED', null, null]]);
  });

  it('A16: an upward join waits seven days, and one owner’s objection stops it', async () => {
    await joined(A, dev.A, B, dev.B);
    const id = await joined(B, bhimB, E, bhimE);
    expect((await row(id))).toMatchObject({ status: 'OBJECTING', constituent_family_ids: [A.family, B.family, E.family].sort() });
    expect((await told('FAMILY_JOIN_TO_OBJECT')).map((n) => [n.family_id, n.new_value.recipientIds])).toEqual([[A.family, [A.who.userId]]]);
    expect((await get(A.who, `/family-joins?familyId=${A.family}`)).body.joins.find((j: any) => j.joinId === id))
      .toMatchObject({ side: null, canObject: true, canCancel: false });
    const admin = await t.admin(A, 'Second Zalkul');
    await refused(act(A, id, 'object', admin), 403, 'JOIN_OWNER_REQUIRED');
    await refused(act(C, id, 'object'), 404, 'JOIN_NOT_FOUND');
    days = 6.9;
    expect(await joins.runDue()).toEqual({ joined: 0, separated: 0 });
    await ok(act(A, id, 'object'));
    days = 7.1;
    expect([await joins.runDue(), (await row(id)).status, (await groups()).length]).toEqual([{ joined: 0, separated: 0 }, 'OBJECTED', 1]);

    days = 0;
    const again = await joined(B, bhimB, E, bhimE);
    days = 7.1;
    await refused(act(A, again, 'object'), 409, 'JOIN_OBJECTION_OVER');
    expect(await joins.runDue()).toEqual({ joined: 1, separated: 0 });
    // Close: the very same ancestor. E is above, so A and E are far.
    expect([await closeness(A), await closeness(B), await closeness(E)]).toEqual([
      { [A.family]: 'OWN', [B.family]: 'CLOSE', [E.family]: 'FAR' },
      { [A.family]: 'CLOSE', [B.family]: 'OWN', [E.family]: 'CLOSE' },
      { [A.family]: 'FAR', [B.family]: 'CLOSE', [E.family]: 'OWN' },
    ]);
  });

  it('A16: a change of families during the seven days asks both sides again', async () => {
    await joined(A, dev.A, B, dev.B);
    const upward = await joined(B, bhimB, E, bhimE);
    // C joins the sons' big family meanwhile.
    const side = await joined(A, dev.A, C, dev.C);
    expect((await row(side)).status).toBe('OBJECTING');
    days = 7.1;
    await joins.runDue();
    const states = [(await row(upward)).status, (await row(side)).status].sort();
    expect(states).toEqual(['ACTIVE', 'COMPARED']);
    const reset = (await row(upward)).status === 'COMPARED' ? await row(upward) : await row(side);
    expect([reset.approved_a_by, reset.approved_b_by, reset.objection_deadline]).toEqual([null, null, null]);
  });

  it('A16: handing the family over takes the inviting side’s yes back', async () => {
    const heir = await t.member(A.branch, 'Heir Zalkul');
    const id = await compared(A, dev.A, B, dev.B);
    await ok(act(A, id, 'approve'));
    await t.must(A.who, 'post', `/families/${A.family}/owner`, { personId: heir.personId });
    expect(await row(id)).toMatchObject({ status: 'COMPARED', approved_a_by: null });
    expect((await told('FAMILY_JOIN_RESET')).find((n) => n.family_id === A.family)!.new_value.recipientIds).toContain(heir.userId);
    await refused(act(B, id, 'approve'), 409, 'JOIN_NOT_YOUR_TURN');
    await t.must(heir, 'post', `/families/${A.family}/owner`, { personId: A.who.personId });
  });

  it('A16: an approver who is no admin any more is not counted', async () => {
    const admin = await t.admin(A, 'Short Zalkul');
    const id = await compared(A, dev.A, B, dev.B);
    await ok(act(A, id, 'approve', admin));
    await t.db.query("UPDATE family_memberships SET role = 'MEMBER' WHERE account_id = $1", [admin.userId]);
    await refused(act(B, id, 'approve'), 409, 'JOIN_CHANGED');
    expect(await row(id)).toMatchObject({ status: 'COMPARED', approved_a_by: null });
    expect(await groups()).toEqual([]);
  });

  it('A16: a shared name needs an owner of two different families', async () => {
    await joined(A, dev.A, B, dev.B);
    const group = (await groups())[0].id;
    const url = `/family-groups/${group}/proposals`;
    const admin = await t.admin(B, 'Helper Bemrai');
    await refused(post(admin, url, { familyId: B.family, kind: 'NAME', nameEnglish: 'Made Up' }), 403, 'JOIN_OWNER_REQUIRED');
    await refused(post(C.who, url, { familyId: C.family, kind: 'NAME', nameEnglish: 'Made Up' }), 404, 'GROUP_NOT_FOUND');
    const made = await t.must(A.who, 'post', url, { familyId: A.family, kind: 'NAME', nameEnglish: 'Made Up Big Family' });
    const approve = `${url}/${made.proposals[0].proposalId}/approve`;
    expect(made.proposals[0]).toMatchObject({ canApprove: false, canReject: true });
    await refused(post(A.who, approve, { familyId: A.family }), 409, 'GROUP_PROPOSAL_NEEDS_OTHER_BRANCH');
    // The same person, owner of both, cannot be the second yes.
    const ownerOfB = (role: string) => t.db.query('UPDATE family_memberships SET role = $3 WHERE account_id = $1 AND family_id = $2', [B.who.userId, B.family, role]);
    await ownerOfB('ADMIN');
    const leave = await alsoIn(A.who, B, 'OWNER');
    await refused(post(A.who, approve, { familyId: B.family }), 409, 'GROUP_PROPOSAL_NEEDS_OTHER_BRANCH');
    await leave();
    await ownerOfB('OWNER');
    await refused(post(admin, approve, { familyId: B.family }), 403, 'JOIN_OWNER_REQUIRED');
    const done = await ok(post(B.who, approve, { familyId: B.family }));
    expect(done).toMatchObject({ nameEnglish: 'Made Up Big Family', proposals: [], version: 2 });
    // A change of the families makes an older proposal useless.
    const old = await t.must(A.who, 'post', url, { familyId: A.family, kind: 'NAME', nameEnglish: 'Older Name' });
    await t.db.query('UPDATE family_groups SET version = version + 1 WHERE id = $1', [group]);
    await refused(post(B.who, `${url}/${old.proposals[0].proposalId}/approve`, { familyId: B.family }), 409, 'GROUP_PROPOSAL_OUTDATED');
    await refused(post(A.who, url, { familyId: A.family, kind: 'PICTURE', pictureAssetId: dev.A }), 409, 'GROUP_PICTURE_NOT_AVAILABLE');
  });

  it('cancel: either side stops a waiting join', async () => {
    const one = await compared(A, dev.A, B, dev.B);
    expect((await ok(act(B, one, 'cancel'))).status).toBe('DECLINED');
    const two = await compared(A, dev.A, B, dev.B);
    const gone = await ok(act(A, two, 'cancel'));
    expect(gone).toMatchObject({ status: 'WITHDRAWN', otherFamilies: [] });
    await refused(act(B, two, 'approve'), 409, 'JOIN_NOT_WAITING');
  });

  it('several marriages: joining through one parent brings all that parent’s children close', async () => {
    const married = (a: string, b: string) => t.db.query(
      "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id = $1", [a, b]);
    // One father with two wives: A records one, B the other.
    const motherOne = await t.person(A.branch, 'Mother One', '1950-01-01', 'FEMALE');
    const motherTwo = await t.person(B.branch, 'Mother Two', '1950-01-01', 'FEMALE');
    await married(dev.A, motherOne);
    await married(dev.B, motherTwo);
    const byFather = await compared(A, dev.A, B, dev.B);
    const compare = (await get(A.who, `/family-joins/${byFather}/compare?familyId=${A.family}`)).body;
    expect(compare.differences.spouses).toBe(true);
    expect(JSON.stringify(compare)).not.toMatch(/Mother|first|second|half|step/i);
    await ok(act(A, byFather, 'approve'));
    await ok(act(B, byFather, 'approve'));
    // C is of the first mother's side, through her record alone.
    const herself = await t.person(C.branch, 'Mother One', '1950-01-01', 'FEMALE');
    await joined(A, motherOne, C, herself);
    days = 7.1;
    await joins.runDue();
    expect(await closeness(A)).toEqual({ [A.family]: 'OWN', [B.family]: 'CLOSE', [C.family]: 'CLOSE' });
    expect(await closeness(B)).toEqual({ [A.family]: 'CLOSE', [B.family]: 'OWN', [C.family]: 'FAR' });

    // One mother with children from two marriages: both families pick her.
    for (const table of ['family_ancestor_links', 'family_group_nodes', 'family_joins', 'family_groups']) await t.db.query(`DELETE FROM ${table}`);
    days = 0;
    const inD = await t.person(D.branch, 'Mother Both', '1940-01-01', 'FEMALE');
    const inE = await t.person(E.branch, 'Mother Both', '1940-01-01', 'FEMALE');
    await married(inD, await t.person(D.branch, 'Husband One'));
    await married(inE, await t.person(E.branch, 'Husband Two'));
    const byMother = await compared(D, inD, E, inE);
    expect((await get(D.who, `/family-joins/${byMother}/compare?familyId=${D.family}`)).body.differences)
      .toMatchObject({ spouses: true, name: false, gender: false });
    await ok(act(D, byMother, 'approve'));
    await ok(act(E, byMother, 'approve'));
    expect(await closeness(D)).toEqual({ [D.family]: 'OWN', [E.family]: 'CLOSE' });
  });

  it('with the switch off none of it exists, and nothing else answers differently', async () => {
    const id = await compared(A, dev.A, B, dev.B);
    const group = '00000000-0000-4000-8000-000000000009';
    const on = (await get(A.who, '/capabilities')).body;
    expect(on.familyCommonAncestor).toBe(true);
    process.env.FAMILY_COMMON_ANCESTOR_ENABLED = 'false';
    try {
      const calls: Array<[string, 'get' | 'post']> = [
        ['/family-joins', 'get'], ['/family-joins', 'post'], ['/family-joins/look', 'post'], ['/family-joins/accept', 'post'],
        [`/family-joins/${id}`, 'get'], [`/family-joins/${id}/compare`, 'get'], [`/family-joins/${id}/preview`, 'get'],
        ...['compare-consent', 'approve', 'object', 'cancel', 'separate', 'cancel-separation'].map((a): [string, 'post'] => [`/family-joins/${id}/${a}`, 'post']),
        ['/family-groups', 'get'], [`/family-groups/${group}/proposals`, 'post'],
        [`/family-groups/${group}/proposals/${group}/approve`, 'post'], [`/family-groups/${group}/proposals/${group}/reject`, 'post'],
      ];
      for (const [url, method] of calls) {
        for (const who of [A.who, { token: '' }]) {
          expect([url, (await t.call(who, method, `${url}?familyId=${A.family}`, { familyId: A.family })).status]).toEqual([url, 404]);
        }
      }
      const off = (await get(A.who, '/capabilities')).body;
      const { familyCommonAncestor, ...rest } = on;
      expect(off).toEqual(rest);
      expect(await joins.runDue()).toEqual({ joined: 0, separated: 0 });
    } finally { process.env.FAMILY_COMMON_ANCESTOR_ENABLED = 'true'; }
    // Without several families there is nothing to join.
    t.several(false);
    try {
      expect((await get(A.who, `/family-joins?familyId=${A.family}`)).status).toBe(404);
      expect((await get(A.who, '/capabilities')).body).not.toHaveProperty('familyCommonAncestor');
    } finally { t.several(true); }
  });
});
