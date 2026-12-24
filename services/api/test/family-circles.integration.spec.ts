import { Role } from '@kashyap/contracts';
import { appendPersonVisibilityConditions } from '../src/database/repositories/person-visibility';
import { ApplicationSettingsService } from '../src/modules/application-settings';
import { FamilyCirclesService, PrivacyEngineService, type ViewerContext } from '../src/modules/genealogy';
import { CHILDREN, CHOICE, DECEASED, ON_THE_LINE, PEOPLE, expectedCircle, plantCircleFamily } from './helpers/circle-family';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/**
 * TREE-CIRCLES on a real database: the written table, the privacy engine and the search predicate give one
 * answer for every pair, personal choices narrow it, and settings and links count from the next request.
 */
describe('Family circles (PostgreSQL)', () => {
  let f: FamilyFixture;
  let circles: FamilyCirclesService;
  let settings: ApplicationSettingsService;
  let admin: string;
  const id: Record<string, string> = {};
  const nameOf = (uuid: string) => Object.keys(id).find((k) => id[k] === uuid) ?? uuid;
  const engine = new PrivacyEngineService();

  /** Written rule for one pair, from the table and the choices above. */
  const expected = (viewer: string, person: string): string | undefined => {
    if (viewer === person) return 'CLOSE';
    const open = CHOICE[person] === 'PUBLIC' ? 'PUBLIC' : undefined;
    const circle = expectedCircle(viewer, person);
    if (!circle || CHOICE[person] === 'PRIVATE') return open;
    if (circle === 'CLOSE') return circle;
    if (CHILDREN.includes(person) || CHOICE[person] === 'IMMEDIATE_FAMILY') return open;
    if (circle === 'RELATIVES') return circle;
    return !CHOICE[person] && (DECEASED.includes(person) || ON_THE_LINE.includes(person)) ? circle : open;
  };

  const viewerOf = (person: string): ViewerContext => ({ userId: admin, personId: id[person], roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true });
  const rows = async () => (await f.db.query('SELECT * FROM persons')).rows as Array<{ id: string; branch_id: string }>;
  const seenBy = async (viewer: ViewerContext) => {
    const context = await circles.withCircles(viewer);
    const all = await rows();
    const byEngine = all.filter((p) => engine.isRecordVisible(p as never, context)).map((p) => nameOf(p.id)).sort();
    const params: unknown[] = [];
    const conditions: string[] = [];
    appendPersonVisibilityConditions(context, params, conditions);
    const bySql = (await f.db.query<{ id: string }>(`SELECT p.id FROM persons p WHERE ${conditions.join(' AND ')}`, params)).rows.map((r) => nameOf(r.id)).sort();
    return { byEngine, bySql, context };
  };
  const set = async (key: string, value: unknown) => {
    const row = (await settings.list(admin)).find((s) => s.key === key)!;
    if (row.value !== value) await settings.update(admin, key, { value, version: row.version, reason: 'Made-up reason for the test' });
  };
  const RELATIVES = 'visibility.relatives_generations';
  const LINE = 'visibility.family_line_generations';

  beforeAll(async () => {
    f = await familyFixture('kashyap_circles');
    circles = f.moduleRef.get(FamilyCirclesService);
    settings = f.moduleRef.get(ApplicationSettingsService);
    admin = await f.account(null, Role.SUPER_ADMIN);
    Object.assign(id, await plantCircleFamily(f));
    // Beside the family: an open stranger, an open child, a closed stranger, an archived and a merged child of GA, an unconfirmed child of GA.
    for (const [name, visibility, birth] of [['OPEN', 'PUBLIC', '1980-01-01'], ['OPENCHILD', 'PUBLIC', '2020-01-01'], ['STRANGER', 'VERIFIED_COMMUNITY', '1980-01-01'],
      ['ARCHIVED', 'PUBLIC', '1980-01-01'], ['MERGED', 'VERIFIED_COMMUNITY', '1980-01-01'], ['CLAIMED', 'VERIFIED_COMMUNITY', '1980-01-01']]) {
      id[name] = await f.person(`${name} Madeup`, { visibility, birth });
    }
    await f.parent(id.GA, id.ARCHIVED);
    await f.parent(id.GA, id.MERGED);
    await f.db.query("INSERT INTO parent_links (parent_id, child_id, confidence) VALUES ($1,$2,'UNVERIFIED')", [id.GA, id.CLAIMED]);
    await f.db.query("UPDATE persons SET is_archived = TRUE, archive_reason = 'Made-up' WHERE id = $1", [id.ARCHIVED]);
    await f.db.query('UPDATE persons SET is_archived = TRUE, archive_reason = $2 WHERE id = $1', [id.MERGED, `MERGED_INTO:${id.A2}`]);
  }, 180000);
  afterAll(async () => { await f?.close(); });

  it('gives the written answer for every pair, the same from the engine and from the search rule', async () => {
    const wrong: string[] = [];
    for (const viewer of PEOPLE) {
      const { byEngine, bySql, context } = await seenBy(viewerOf(viewer));
      if (JSON.stringify(byEngine) !== JSON.stringify(bySql)) wrong.push(`${viewer}: engine ${byEngine} / search ${bySql}`);
      for (const person of PEOPLE) {
        const want = expected(viewer, person);
        const got = engine.circleOf(context, id[person]) ?? (byEngine.includes(person) ? 'PUBLIC' : undefined);
        if (want !== got) wrong.push(`${viewer} -> ${person}: ${got}, table says ${want}`);
      }
      const beside = byEngine.filter((p) => !PEOPLE.includes(p));
      if (beside.join() !== 'OPEN') wrong.push(`${viewer} also sees ${beside}`);
    }
    expect(wrong).toEqual([]);
  });

  it('answers the same question from the other side, for notices about one person', async () => {
    const wrong: string[] = [];
    for (const person of PEOPLE) {
      const found = await circles.viewersOf(id[person], PEOPLE.map((p) => id[p]));
      for (const viewer of PEOPLE) {
        const seen = (await circles.forPerson(id[viewer], true)).seen.get(id[person]);
        const near = viewer !== person && seen !== 'LINE' ? seen : undefined;
        if (viewer !== person && found.get(id[viewer])?.circle !== near) wrong.push(`${person} seen by ${viewer}: ${found.get(id[viewer])?.circle}, not ${near}`);
      }
    }
    expect(wrong).toEqual([]);
  }, 60000);

  it('gives an account outside the tree, and a visitor, only open pages; a member not yet verified adds close family', async () => {
    expect((await seenBy({ userId: admin, roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true })).byEngine).toEqual(['D2', 'OPEN']);
    const visitor: string[] = [];
    appendPersonVisibilityConditions(undefined, [], visitor);
    expect((await f.db.query<{ id: string }>(`SELECT p.id FROM persons p WHERE ${visitor.join(' AND ')}`)).rows.map((r) => nameOf(r.id)).sort()).toEqual(['D2', 'OPEN']);
    const unverified = await seenBy({ userId: admin, personId: id.C1, roles: [Role.REGISTERED_USER] });
    expect(unverified.byEngine).toEqual(['A1', 'C1', 'C2', 'D2', 'GA', 'GB', 'K1', 'M', 'OPEN', 'X1', 'XP']);
    expect(unverified.bySql).toEqual(unverified.byEngine);
  });

  it('counts a removed link from the next request', async () => {
    expect((await seenBy(viewerOf('L1'))).byEngine).toContain('C1');
    await f.db.query('DELETE FROM spouse_links WHERE person_id = $1 AND spouse_id = $2', [id.C1, id.K1]);
    const after = await seenBy(viewerOf('L1'));
    expect(after.byEngine).not.toContain('C1');
    expect(after.bySql).toEqual(after.byEngine);
    await f.spouses(id.C1, id.K1);
  });

  it('a step-parent sees a grown stepchild, not one under 18, while the parent does', async () => {
    const both = async (viewer: string) => { const s = await seenBy(viewerOf(viewer)); expect(s.bySql).toEqual(s.byEngine); return s.byEngine; };
    expect(await both('S')).toEqual(expect.arrayContaining(['L1', 'L2']));
    expect(await both('L1')).toContain('S');
    await f.db.query("UPDATE persons SET birth_date_ad = '2020-01-01' WHERE id = $1", [id.L2]);
    expect(await both('S')).not.toContain('L2');
    expect(await both('B2')).toContain('L2');
    await f.db.query("UPDATE persons SET birth_date_ad = '1980-01-01' WHERE id = $1", [id.L2]);
  });

  it('follows both settings from the next request, lowest to highest, and never opens a child or a closed person', async () => {
    // C1 -> D1 and A2 share grandparents (2 up); D3 is on the line of the same grandparents.
    const see = async (viewer: string) => (await seenBy(viewerOf(viewer))).context!.circles!.seen;
    expect((await see('C1')).get(id.D1)).toBe('RELATIVES');
    await set(RELATIVES, 1);
    expect((await see('C1')).has(id.D1)).toBe(false); // living, on the line now, did not choose to be shown there
    expect((await see('C1')).get(id.D3)).toBe('LINE');
    expect((await see('C1')).get(id.GA)).toBe('CLOSE');
    await set(RELATIVES, 5);
    expect((await see('C1')).get(id.D3)).toBe('LINE'); // two generations below C1, whatever the number
    expect((await see('D3')).get(id.C1)).toBe('RELATIVES');
    expect((await see('A2')).has(id.M)).toBe(false);
    expect((await see('M')).has(id.XS)).toBe(false);
    expect((await see('L1')).has(id.D1)).toBe(false); // still one door per marriage
    await set(RELATIVES, 2);
    expect((await see('D3')).get(id.GA)).toBe('LINE');
    await set(LINE, 2);
    expect((await see('D3')).has(id.GA)).toBe(false);
    await set(LINE, 15);
    expect((await see('D3')).get(id.GA)).toBe('LINE');
    await set(LINE, 0);
    expect((await see('D3')).get(id.GA)).toBe('LINE');
  });

  it('refuses values out of range, a family line shorter than relatives, and the second of two saves at once', async () => {
    const current = async (key: string) => (await settings.list(admin)).find((s) => s.key === key)!;
    const put = async (key: string, value: unknown, version?: number) =>
      settings.update(admin, key, { value, version: version ?? (await current(key)).version, reason: 'Made-up reason for the test' });
    for (const value of [0, 6, 1.5, '2', null]) await expect(put(RELATIVES, value)).rejects.toThrow();
    for (const value of [1, 16, -1, null]) await expect(put(LINE, value)).rejects.toThrow();
    await set(RELATIVES, 2);
    await set(LINE, 3);
    await expect(put(RELATIVES, 4)).rejects.toThrow('fewer generations');
    await set(RELATIVES, 3);
    await expect(put(LINE, 2)).rejects.toThrow('fewer generations');
    // One admin widens relatives while another shortens the line: only one of them may win.
    await set(RELATIVES, 2);
    const both = await Promise.allSettled([put(RELATIVES, 3), put(LINE, 2)]);
    expect(both.filter((r) => r.status === 'fulfilled')).toHaveLength(1);
    const { relativesGenerations, lineGenerations } = await settings.familyReach();
    expect(lineGenerations!).toBeGreaterThanOrEqual(relativesGenerations);
    const { version, value } = await current(RELATIVES);
    const same = await Promise.allSettled([1, 2, 3].filter((v) => v !== value).map((v) => put(RELATIVES, v, version)));
    expect(same.filter((r) => r.status === 'fulfilled').length).toBeLessThanOrEqual(1);
    await expect(settings.update(await f.account(), RELATIVES, { value: 1, version, reason: 'Made-up reason for the test' })).rejects.toThrow();
  });
});
