import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role, type TreeNodeDto } from '@kashyap/contracts';
import { plantCircleFamily } from './helpers/circle-family';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/**
 * TREE-CIRCLES: every page that gives a person follows the same circles. A hidden person and an id nobody
 * has are answered alike, a person of the family line is a name and a generation, and counts say nothing
 * about people who are hidden. The family is the written one in helpers/circle-family.
 */
describe('Family circles on every page (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  let id: Record<string, string>;
  const token: Record<string, string> = {};
  const http = () => request(f.app.getHttpServer());
  const get = (who: string, path: string) => http().get(path).set('Authorization', `Bearer ${token[who]}`);
  const post = (who: string, path: string, body: object) => http().post(path).set('Authorization', `Bearer ${token[who]}`).send(body);
  const nameOf = (uuid: string) => Object.keys(id).find((k) => id[k] === uuid) ?? uuid;
  const walk = (node: TreeNodeDto): TreeNodeDto[] => [node, ...[...(node.children ?? []), ...(node.ancestors ?? []), ...(node.spouses ?? [])].flatMap(walk)];

  beforeAll(async () => {
    f = await familyFixture('kashyap_readers');
    id = await plantCircleFamily(f);
    await f.db.query("UPDATE persons SET occupation = 'Madeup baker', birth_place = 'Madeup town', current_address = 'Madeup lane'");
    for (const who of ['C1', 'M', 'A2', 'L1', 'C2', 'X1']) {
      const userId = await f.account();
      await f.link(userId, id[who]);
      token[who] = await f.token(userId);
    }
  }, 180000);
  afterAll(async () => { await f?.close(); });

  // A2's family never meets L1's: C1's marriage opens one door. For L1, D1 is not there.
  it.each([
    ['person page', (x: string) => get('L1', `/genealogy/people/${x}`)],
    ['tree', (x: string) => get('L1', `/genealogy/people/${x}/tree`)],
    ['how are we related', (x: string) => get('L1', `/genealogy/people/${x}/path`)],
    ['memorial', (x: string) => get('L1', `/genealogy/people/${x}/memorial`)],
    ['photo', (x: string) => get('L1', `/genealogy/people/${x}/photo`)],
    ['link request', (x: string) => post('L1', '/genealogy/link-requests', { targetPersonId: x, relation: 'PARENT_OF_ME' })],
    ['change request', (x: string) => post('L1', '/change-requests', { targetPersonId: x, type: 'EDIT_PERSON', proposedChanges: { occupation: 'Madeup' }, reason: 'Made-up reason for the test' })],
    ['chat', (x: string) => post('L1', '/chat/conversations', { type: 'DIRECT', personId: x })],
    ['follow', (x: string) => post('L1', '/notifications/follows', { targetType: 'PERSON', personId: x })],
    ['descendants invited to an event', (x: string) => post('L1', '/calendar/events/preview', { audienceSelection: { type: 'DESCENDANTS', ancestorPersonId: x } })],
    ['person invited to an event', (x: string) => post('L1', '/calendar/events/preview', { audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [x] } })],
  ])('%s: a hidden person and an unknown id get the same answer', async (_name, ask) => {
    const plain = (body: unknown, x: string) => JSON.stringify(body).split(x).join('<id>').replace(/"(requestId|timestamp|path)":"[^"]*"/g, '');
    const nobody = randomUUID();
    const unknown = await ask(nobody);
    expect(unknown.status).toBeGreaterThanOrEqual(400);
    for (const hidden of [id.D1, id.XS, id.A2]) {
      const res = await ask(hidden);
      expect(res.status).toBe(unknown.status);
      expect(plain(res.body, hidden)).toBe(plain(unknown.body, nobody));
    }
  });

  it('people to invite: a hidden member with a matching name neither shows nor breaks the list', async () => {
    const found = await get('C1', '/calendar/invitees?q=Madeup&audienceScope=INVITED_ONLY').expect(200);
    const names = found.body.map((r: { personId: string }) => nameOf(r.personId));
    // C1 sees A2 and X1; from L1's side A2 and X1 are not there, and the list still answers.
    expect(names).toEqual(expect.arrayContaining(['A2', 'X1']));
    const other = await get('L1', '/calendar/invitees?q=Madeup&audienceScope=INVITED_ONLY').expect(200);
    const seen = other.body.map((r: { personId: string }) => nameOf(r.personId));
    expect(seen).toContain('C1');
    for (const hidden of ['A2', 'X1']) expect(seen).not.toContain(hidden);
  });

  it('answers a hidden and an unknown id in similar time', async () => {
    const time = async (x: () => string) => {
      const runs: number[] = [];
      for (let i = 0; i < 15; i++) {
        const start = process.hrtime.bigint();
        await get('L1', `/genealogy/people/${x()}`).expect(404);
        runs.push(Number(process.hrtime.bigint() - start) / 1e6);
      }
      return runs.sort((a, b) => a - b)[7];
    };
    await time(randomUUID);
    const unknown = await time(randomUUID);
    const hidden = await time(() => id.D1);
    expect(Math.abs(hidden - unknown)).toBeLessThan(15);
  }, 60000);

  it('person page: a family-line person is a name and a generation, a relative follows their own settings', async () => {
    const line = (await get('A2', `/genealogy/people/${id.C1}`).expect(200)).body;
    expect(line.occupation).toBe('Madeup baker'); // a nephew is a relative
    const d3 = (await get('C1', `/genealogy/people/${id.D3}`).expect(200)).body;
    expect(d3).toMatchObject({ nameOnly: true, primaryNameEnglish: 'D3 Madeup', generation: 3, parents: [], children: [], spouses: [] });
    for (const word of ['baker', 'town', 'lane', 'MALE', 'LIVING', '1980', id.D2]) expect(JSON.stringify(d3)).not.toContain(word);
    // Nothing else opens for them.
    for (const path of ['memorial', 'photo']) await get('C1', `/genealogy/people/${id.D3}/${path}`).expect(404);
    await post('C1', '/chat/conversations', { type: 'DIRECT', personId: id.D3 }).expect(404);
    await post('C1', '/notifications/follows', { targetType: 'PERSON', personId: id.D3 }).expect(404);
    await post('C1', '/calendar/events/preview', { audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [id.D3] } }).expect(403);
  });

  it('tree: draws both parents, each with their own, and only people of the circles', async () => {
    const tree: TreeNodeDto = (await get('C1', `/genealogy/people/${id.C1}/tree`).expect(200)).body;
    expect(tree.ancestors!.map((p) => nameOf(p.id)).sort()).toEqual(['A1', 'X1']);
    expect(tree.ancestors!.map((p) => p.ancestors!.map((a) => nameOf(a.id)).sort())).toEqual(expect.arrayContaining([['GA', 'GB'], ['XP']]));
    expect(tree.spouses!.map((p) => nameOf(p.id))).toEqual(['K1']);
    expect(tree.children!.map((p) => nameOf(p.id))).toEqual(['M']);
    const seen = walk(tree).map((n) => nameOf(n.id));
    for (const hidden of ['HA', 'XS', 'E', 'L1']) expect(seen).not.toContain(hidden);
    expect(new Set(seen).size).toBe(seen.length);
  });

  it('tree: a count names only people this viewer may see', async () => {
    const at = async (who: string, person: string) => (await get(who, `/genealogy/people/${id[person]}/tree?ancestorGenerations=1&descendantGenerations=1`).expect(200)).body as TreeNodeDto;
    const find = (tree: TreeNodeDto, person: string) => walk(tree).find((n) => n.id === id[person])!;
    // C1 opens their mother: XP has another child, XS, who keeps their page private.
    expect(find(await at('C1', 'X1'), 'XP')).toMatchObject({ hiddenChildren: 0, hasMoreDescendants: false });
    await f.db.query("UPDATE persons SET profile_visibility = 'RELATIVES' WHERE id = $1", [id.XS]);
    expect(find(await at('C1', 'X1'), 'XP')).toMatchObject({ hiddenChildren: 1, hasMoreDescendants: true });
    await f.db.query("UPDATE persons SET profile_visibility = 'PRIVATE' WHERE id = $1", [id.XS]);
    // K1's parents: C1 may see them, not the grandparents beyond them (one door per marriage).
    expect(find(await at('C1', 'K1'), 'B1')).toMatchObject({ hiddenAncestors: 0, hasMoreAncestors: false });
    // The couple's child sees both sides.
    expect(find(await at('M', 'K1'), 'B1')).toMatchObject({ hiddenAncestors: 2, hasMoreAncestors: true });
  });

  it('search: finds by the circles, and a family-line person by name only', async () => {
    const find = async (who: string, query: string) =>
      (await get(who, `/genealogy/search?${query}&limit=100`).expect(200)).body as { items: Array<{ id: string; nameOnly?: boolean; livingStatus?: string }>; total: number };
    const all = await find('C1', 'query=Madeup');
    expect(all.items.map((p) => nameOf(p.id)).sort()).toEqual(['A1', 'A2', 'B1', 'C1', 'C2', 'D1', 'D2', 'D3', 'GA', 'GB', 'K1', 'M', 'X1', 'XP', 'Y1']);
    expect(all.total).toBe(all.items.length);
    expect(all.items.find((p) => p.id === id.D3)).toMatchObject({ nameOnly: true });
    // A filter must not tell more about them than the answer does.
    expect((await find('C1', 'query=D3&gender=MALE')).total).toBe(0);
    expect((await find('C1', 'query=D3&livingStatus=LIVING')).total).toBe(0);
    expect((await find('L1', 'query=D1')).total).toBe(0);
  });

  it('how are we related: a hidden person in the middle is never named', async () => {
    // M to D3 goes over A1, GA or GB, A2 (living, not on the line: hidden), D1 (hidden), D2.
    const res = await get('M', `/genealogy/people/${id.D3}/path`).expect(200);
    const text = JSON.stringify(res.body);
    for (const hidden of ['A2', 'D1']) {
      expect(text).not.toContain(id[hidden]);
      expect(text).not.toContain(`${hidden} Madeup`);
    }
    expect(text).toContain('"hidden":true');
  });

  it('birthdays: only people of the circles whose date the viewer may see', async () => {
    const day = new Date(Date.now() + (5 * 60 + 45) * 60000 + 2 * 86400000).toISOString().slice(5, 10);
    await f.db.query("UPDATE persons SET birth_date_ad = ('1984-' || $1)::date, dob_visibility = 'VERIFIED_COMMUNITY' WHERE id = ANY($2)", [day === '02-29' ? '02-28' : day, [id.A1, id.D1, id.D3, id.K2, id.L2, id.E]]);
    const body = (await get('C1', '/life/birthdays/upcoming').expect(200)).body;
    const text = JSON.stringify(body);
    if (body.enabled) for (const near of ['A1', 'D1']) expect(text).toContain(id[near]);
    for (const hidden of ['D3', 'K2', 'L2', 'E']) expect(text).not.toContain(id[hidden]);
    await f.db.query("UPDATE persons SET birth_date_ad = '1980-01-01', dob_visibility = 'IMMEDIATE_FAMILY' WHERE living_status = 'LIVING' AND birth_date_ad < '2000-01-01'");
  });

  it('duplicates for a member: never scores a hidden or a name-only person', async () => {
    const ask = async (who: string, name: string) =>
      (await post(who, '/genealogy/duplicates/evaluate', { fullNameEnglish: name, primaryNameEnglish: name, names: [{ language: 'en', fullName: name, firstName: name.split(' ')[0], lastName: 'Fictional' }], gender: 'MALE', generation: 3, birthDateAd: '1980-01-01' })).body;
    for (const [who, person] of [['L1', 'D1'], ['C1', 'D3']]) expect(JSON.stringify(await ask(who, `${person} Madeup`))).not.toContain(id[person]);
  });

  it('a removed marriage closes the pages on the next request, and a second one between the same families adds nobody', async () => {
    await get('L1', `/genealogy/people/${id.C1}`).expect(200);
    await f.db.query('DELETE FROM spouse_links WHERE person_id = $1 AND spouse_id = $2', [id.C1, id.K1]);
    await get('L1', `/genealogy/people/${id.C1}`).expect(404);
    await get('L1', `/genealogy/people/${id.C2}`).expect(200); // the other marriage, still there
    await f.spouses(id.C1, id.K1);
    await get('L1', `/genealogy/people/${id.C1}`).expect(200);
    for (const beyond of ['A1', 'D1', 'GA']) await get('L1', `/genealogy/people/${id[beyond]}`).expect(404);
  });

  it('a member under 18 cannot choose the family line, and may still choose to be seen less', async () => {
    const userId = await f.account();
    const young = await f.person('Teen Madeup', { birth: '2012-01-01' });
    await f.link(userId, young);
    await f.db.query('UPDATE user_accounts SET unlinked_profile = $2 WHERE id = $1', [userId, JSON.stringify({
      personalProfile: { fullName: 'Teen Madeup', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2012-01-01' } } })]);
    token.teen = await f.token(userId);
    const choose = (body: object) => http().put('/profile/privacy').set('Authorization', `Bearer ${token.teen}`).send(body);
    const refused = await choose({ showInFamilyLine: true });
    expect(refused.status).toBe(403);
    expect(refused.body).toMatchObject({ code: 'MINOR_VISIBILITY_LOCKED', fields: expect.arrayContaining(['showInFamilyLine']) });
    expect((await f.db.query('SELECT show_in_family_line FROM persons WHERE id = $1', [young])).rows[0].show_in_family_line).toBe(false);
    expect((await choose({ profileVisibility: 'PRIVATE', showInFamilyLine: false })).status).toBe(200);
  });

  it('someone without an account: those who edit the record decide about the family line; a member decides alone', async () => {
    token.admin = await f.token(await f.account(null, Role.SUPER_ADMIN));
    const version = async (who: string) => (await f.db.query('SELECT version FROM persons WHERE id = $1', [id[who]])).rows[0].version;
    const set = async (who: string, showInFamilyLine: unknown) => http().patch(`/genealogy/people/${id[who]}`)
      .set('Authorization', `Bearer ${token.admin}`).send({ version: await version(who), showInFamilyLine, justificationReason: 'Made-up reason for the test' });
    // Only those who may edit the record are told the choice, and never a member's own.
    expect((await get('admin', `/genealogy/people/${id.D3}`)).body.showInFamilyLine).toBe(true);
    expect((await get('admin', `/genealogy/people/${id.C2}`)).body).not.toHaveProperty('showInFamilyLine');
    expect((await get('C1', `/genealogy/people/${id.X1}`)).body).not.toHaveProperty('showInFamilyLine');
    expect((await set('D3', false)).status).toBe(200);
    await get('C1', `/genealogy/people/${id.D3}`).expect(404);
    expect((await set('D3', true)).status).toBe(200);
    expect((await get('C1', `/genealogy/people/${id.D3}`).expect(200)).body).toMatchObject({ nameOnly: true });
    expect((await set('D3', 'yes')).status).toBe(400);
    expect((await set('N', true)).status).toBe(400); // a child
    const before = await version('C2');
    expect((await set('C2', false)).status).toBe(400);
    expect(await version('C2')).toBe(before);
  });
});
