import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { readSurface } from './helpers/read-surface';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';

/** "To review" and its answers when part of the family is a private branch. Made-up names. */
describe('Waiting requests of a private branch', () => {
  let t: BranchFamily;
  let dharan: string;
  let newcomer: Who;
  const ids: Record<string, string> = {};
  const list = async (who: Who, kind: 'claims' | 'change-requests') => t.call(who, 'get', `/${kind}/to-decide?familyId=${t.family}`);
  const shown = async (who: Who, kind: 'claims' | 'change-requests') => ((await list(who, kind)).body as Array<{ id: string }>).map((r) => r.id).sort();
  const edit = (who: Who, target: string, more: object = {}) => t.call(who, 'post', '/change-requests', {
    type: 'EDIT_PERSON', targetPersonId: t.p[target], reason: 'Made-up reason', proposedChanges: { occupation: 'Made-up work', ...more },
  });
  const one = async (sql: string, params: unknown[] = []) => (await t.db.query(sql, params)).rows[0];
  const statusOf = async (table: string, id: string) => (await one(`SELECT status FROM ${table} WHERE id = $1`, [id])).status as string;
  const claimOn = async (target: string, claimant: Who) => (await one(
    `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
     VALUES($1,$2,'PENDING_TIER1','That is me',TRUE) RETURNING id`, [t.p[target], claimant.userId])).id as string;
  const admins = async (names: string[]) => {
    await t.db.query('DELETE FROM family_branch_admins WHERE branch_id = $1', [dharan]);
    for (const name of names) await t.db.query('INSERT INTO family_branch_admins(branch_id, account_id) VALUES($1,$2)', [dharan, t.who[name].userId]);
  };
  const account = async (): Promise<Who> => {
    const userId = await t.f.account({ personalProfile: { fullName: 'Zalnew Madeup', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } });
    return { userId, personId: '', token: await t.f.token(userId) };
  };
  const sweep = () => t.f.app.get(FamilyAddService).tellAdminsOfExpired();

  const started = process.env.FAMILIES_START_ENABLED;

  beforeAll(async () => {
    process.env.FAMILIES_START_ENABLED = 'true';
    t = await branchFamily('family_branches_review');
    ({ dharan } = await t.branches());
    for (const name of ['Prvkid', 'Prvkidtwo']) { await t.person(name); await t.parent('Prvcousin', name); }
    newcomer = await account();
    // Sent while everything is open.
    ids.claim = await claimOn('Prvkid', newcomer);
    ids.edit = (await edit(t.who.Prvcousin, 'Prvkid')).body.id;
    ids.plain = (await edit(t.who.Poksis, 'Pokchild')).body.id;
    // About somebody outside, naming somebody inside.
    ids.naming = (await one(
      `INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,status,base_version,version,proposed_changes,reason)
       VALUES($1,$2,'ADD_SPOUSE_LINK','PENDING',1,1,$3,'Made-up') RETURNING id`,
      [t.p.Maina, t.who.Poksis.userId, JSON.stringify({ spousePersonId: t.p.Prvkidtwo })])).id;
    await admins(['Prvadmin', 'Prvtwo']);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
  }, 240000);
  afterAll(async () => {
    await t?.close();
    if (started === undefined) delete process.env.FAMILIES_START_ENABLED; else process.env.FAMILIES_START_ENABLED = started;
  });

  it('lists nothing about, by or naming somebody hidden to the owner, and decides nothing of it', async () => {
    expect(await shown(t.who.Pokowner, 'claims')).toEqual([]);
    expect(await shown(t.who.Pokowner, 'change-requests')).toEqual([ids.plain]);
    for (const url of ['/claims', '/change-requests']) expect(JSON.stringify((await t.call(t.who.Pokowner, 'get', url)).body)).not.toMatch(/Prv/);
    const web = JSON.stringify((await t.call(t.who.Pokowner, 'get', '/change-requests')).body);
    for (const id of [ids.edit, ids.naming]) {
      expect(web).not.toContain(id);
      expect((await t.call(t.who.Pokowner, 'get', `/change-requests/${id}`)).status).toBe(404);
      expect((await t.call(t.who.Pokowner, 'post', `/change-requests/${id}/review`, { status: 'APPROVED' })).status).toBe(404);
      expect((await t.call(t.who.Pokowner, 'post', `/change-requests/${id}/correction-request`, { notes: 'x' })).status).toBe(404);
    }
    expect((await t.call(t.who.Pokowner, 'get', `/claims/${ids.claim}`)).status).toBe(404);
    expect((await t.call(t.who.Pokowner, 'post', `/claims/${ids.claim}/tier1-review`, { decision: 'VOUCHED', notes: 'x' })).status).toBe(404);
  });

  it('shows the branch’s own admins what is inside it, and nothing else', async () => {
    expect(await shown(t.who.Prvadmin, 'claims')).toEqual([ids.claim]);
    expect(await shown(t.who.Prvadmin, 'change-requests')).toEqual([ids.edit]);
    const [card] = (await list(t.who.Prvadmin, 'change-requests')).body;
    expect(card).toMatchObject({ block: null, otherReviewer: true });
    expect(card.changes.map((c: { field: string }) => c.field)).toContain('occupation');
    const families = (await t.must(t.who.Prvadmin, 'get', '/families/mine')).families;
    expect(families.find((f: { familyId: string }) => f.familyId === t.family).reviewsRequests).toBe(true);
    // A member of the branch who does not look after it.
    expect((await list(t.who.Prvasha, 'claims')).status).toBe(403);
    expect((await list(t.who.Prvasha, 'change-requests')).status).toBe(403);
    expect((await t.call(t.who.Prvasha, 'post', `/change-requests/${ids.edit}/review`, { status: 'APPROVED' })).status).toBe(403);
    expect((await t.call(t.who.Prvasha, 'post', `/claims/${ids.claim}/tier1-review`, { decision: 'VOUCHED', notes: 'x' })).status).toBe(403);
    // Theirs is this branch only.
    expect((await t.call(t.who.Prvadmin, 'post', `/change-requests/${ids.plain}/review`, { status: 'APPROVED' })).status).toBeGreaterThanOrEqual(403);
    expect(await statusOf('genealogy_change_requests', ids.plain)).toBe('PENDING');
  });

  it('tells only the branch’s admins that a "this is me" waits', async () => {
    await t.f.app.get(NewcomersService).tellAdmins(new Date(Date.now() + 3 * 86_400_000));
    const told = (await one("SELECT new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'JOIN_CLAIM_FOR_ADMIN' AND entity_id = $1", [ids.claim])).ids;
    expect([...told].sort()).toEqual([t.who.Prvadmin.userId, t.who.Prvtwo.userId].sort());
  });

  it('lets them decide: a correction, and both yeses of a "this is me"', async () => {
    // Passed on, it is still theirs: the main admin sees nothing inside.
    await t.must(t.who.Prvadmin, 'post', `/change-requests/${ids.edit}/escalate`, { notes: 'x' });
    expect(await shown(t.who.Prvadmin, 'change-requests')).toEqual([ids.edit]);
    await t.must(t.who.Prvadmin, 'post', `/change-requests/${ids.edit}/review`, { status: 'APPROVED' });
    expect((await one('SELECT occupation FROM persons WHERE id = $1', [t.p.Prvkid])).occupation).toBe('Made-up work');
    expect((await t.must(t.who.Prvadmin, 'get', `/claims/${ids.claim}`)).id).toBe(ids.claim);
    // The claimant could not send it again, so more is not asked of them.
    expect((await t.call(t.who.Prvadmin, 'post', `/claims/${ids.claim}/correction-request`, { notes: 'x' })).status).toBe(409);
    await t.must(t.who.Prvadmin, 'post', `/claims/${ids.claim}/tier1-review`, { decision: 'VOUCHED', notes: 'I know them' });
    await t.must(t.who.Prvtwo, 'post', `/claims/${ids.claim}/tier2-review`, { decision: 'APPROVED', notes: 'Agreed' });
    expect((await one('SELECT person_id FROM user_accounts WHERE id = $1', [newcomer.userId])).person_id).toBe(t.p.Prvkid);
  });

  it('refuses at once what nobody could decide, and ends what was waiting, without naming anything', async () => {
    const claim = await claimOn('Prvkidtwo', await account());
    const waiting = (await edit(t.who.Prvcousin, 'Prvkidtwo')).body.id as string;
    await sweep();
    expect([await statusOf('profile_claims', claim), await statusOf('genealogy_change_requests', waiting)]).toEqual(['PENDING_TIER1', 'PENDING']);
    // The branch's one admin decides alone (SOLO-50), so both still wait for them.
    await admins(['Prvadmin']);
    await sweep();
    expect([await statusOf('profile_claims', claim), await statusOf('genealogy_change_requests', waiting)]).toEqual(['PENDING_TIER1', 'PENDING']);
    // With no admin nobody could ever finish the "this is me".
    await admins([]);
    await sweep();
    expect(await statusOf('profile_claims', claim)).toBe('WITHDRAWN');
    expect(await one("SELECT 1 AS n FROM audit_outbox WHERE action = 'CLAIM_CLOSED_NOT_CHECKED' AND entity_id = $1", [claim])).toBeTruthy();
    expect(await statusOf('genealogy_change_requests', waiting)).toBe('WITHDRAWN');
    const before = (await one('SELECT count(*)::int AS n FROM genealogy_change_requests')).n;
    const refused = await edit(t.who.Prvcousin, 'Prvkidtwo');
    expect([refused.status, refused.body.errorCode]).toEqual([409, 'ADDITION_NOBODY_CAN_CHECK']);
    expect(JSON.stringify(refused.body)).not.toMatch(/Prv|private|branch/i);
    expect((await one('SELECT count(*)::int AS n FROM genealogy_change_requests')).n).toBe(before);
    await admins(['Prvadmin', 'Prvtwo']);
  });

  it('every read address, with requests waiting inside, shows outsiders nothing of them', async () => {
    const claim = await claimOn('Prvkidtwo', await account());
    const waiting = (await edit(t.who.Prvcousin, 'Prvkidtwo', { occupation: 'Prvsecret' })).body.id as string;
    await t.f.app.get(NewcomersService).tellAdmins(new Date(Date.now() + 3 * 86_400_000));
    const surface = readSurface(() => t as never, '00000000-0000-4000-8000-000000000999');
    (t as unknown as { A: unknown }).A = { father: t.p.Pokowner, grandfather: t.p.Harka };
    const found: string[] = [];
    for (const [name, who] of Object.entries({ owner: t.who.Pokowner, sister: t.who.Poksis, outsider: t.who.outsider })) {
      for (const route of surface.readRoutes()) {
        const count = (route.match(/:\w+/g) ?? []).length;
        const query = surface.queries(route).replace(/Zal/g, 'Madeup');
        for (const thing of count ? [claim, waiting, dharan, t.family] : ['']) {
          const url = route.replace(/:\w+/g, () => thing) + (query && `?${query}`);
          const res = await t.call(who, 'get', url);
          const text = (JSON.stringify(res.body) + (res.text ?? '')).split(url).join('');
          if (/Prvkid|Prvsecret|Prvcousin/.test(text)) found.push(`${name} ${url}`);
        }
      }
    }
    expect(found).toEqual([]);
    for (const url of [`/claims/to-decide?familyId=${t.family}`, `/change-requests/to-decide?familyId=${t.family}`]) {
      const res = await t.call(t.who.Pokowner, 'get', url);
      expect(res.status).toBe(200);
      expect(JSON.stringify(res.body)).not.toContain(claim);
    }
  }, 600000);
});
