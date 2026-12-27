import { ThrottlerStorage } from '@nestjs/throttler';
import { Role } from '@kashyap/contracts';
import { startMembership } from '../src/database/repositories/families';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { readSurface } from './helpers/read-surface';
import { Reader, twoFamilies, TwoFamilies } from './helpers/two-families';

/**
 * Two connected families, and every address of the running app asked about the other one. Family A carries words
 * starting "Zal", family B "Bem"; family B is also full of what must never cross: posts, events, notices, texts.
 */
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
type Answer = { status: number; body: Record<string, unknown>; text?: string; headers: Record<string, string> };
/** The only addresses through which anything of a connected family may show. */
const DOORS = ['/family-connections', '/genealogy/people/:id', '/genealogy/people/:id/photo', '/genealogy/people/:id/tree', '/genealogy/search'];

describe('Two connected families: only the decided people are seen', () => {
  const before = process.env.FAMILIES_CONNECT_ENABLED;
  let t: TwoFamilies;
  let surface: ReturnType<typeof readSurface>;
  /** Every person of each family, by the word that names them. */
  const a: Record<string, string> = {};
  const b: Record<string, string> = {};
  const viewers: Record<string, Reader> = {};
  const content: Record<string, string> = {};
  let connection: string;

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await twoFamilies('connect_families_wall');
    surface = readSurface(() => t, UNKNOWN);
    jest.spyOn(t.f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
    const { f, db, A, B } = t;
    Object.assign(a, { ZalFather: A.father, ZalAsha: A.asha.personId, ZalBina: A.bina.personId, ZalChief: A.chief.personId, ZalOpen: A.open.personId, ZalGrandfather: A.grandfather });
    Object.assign(b, B.people);

    const signedIn = async (personId: string, branchId: string): Promise<Reader> => {
      const userId = await f.account();
      await db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1', [userId, branchId]);
      await f.link(userId, personId);
      await startMembership(db, userId, personId);
      return { userId, personId, token: await f.token(userId) };
    };
    // ---- A: Asha's mother, and the family's own record of Asha's husband.
    a.ZalMother = await f.person('ZalMother Zalkul', { gender: 'FEMALE', birth: '1958-01-01' });
    a.ZalCopy = await f.person('ZalCopy Zalkul', { birth: '1980-01-01' });
    await f.parent(a.ZalMother, A.asha.personId);
    await f.parent(a.ZalMother, A.bina.personId);
    const married = (one: string, two: string) => db.query(
      "INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) SELECT $1,$2,'CURRENT','VERIFIED',family_id FROM persons WHERE id=$1", [one, two]);
    await married(A.asha.personId, a.ZalCopy);
    await married(A.father, a.ZalMother);

    // ---- B: the husband is Bemsecond. His mother, a child and a hidden sister, and the family's record of Asha.
    const personB = async (name: string, gender: string, born: string, visibility = 'VERIFIED_COMMUNITY') => {
      const made = await t.id(`INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,current_address,occupation,gotra,version)
        VALUES($1,'LIVING',$2,$3,3,$4,$5,'BemStreet','BemWork','BemGotra',1) RETURNING id`, [gender, B.branch, B.family, born, visibility]);
      await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Madeup-Rai',$3,TRUE)", [made, name, `${name} Madeup-Rai`]);
      return made;
    };
    await db.query("UPDATE persons SET current_address='BemStreet', occupation='BemWork' WHERE family_id=$1", [B.family]);
    b.Bemkid = await personB('Bemkid', 'MALE', '2015-01-01');
    b.Bemhidden = await personB('Bemhidden', 'FEMALE', '1985-01-01', 'PRIVATE');
    b.Bemcopy = await personB('Bemcopy', 'FEMALE', '1980-01-01');
    for (const [parent, child] of [['Bemwife', 'Bemsecond'], ['Bemowner', 'Bemkid'], ['Bemowner', 'Bemhidden']]) {
      await db.query("INSERT INTO parent_links(parent_id,child_id,confidence,family_id) VALUES($1,$2,'VERIFIED',$3)", [b[parent], b[child], B.family]);
    }
    await married(b.Bemsecond, b.Bemcopy);

    // ---- What B writes for itself.
    content.BemEvent = (await t.must(B.owner, 'post', '/calendar/events', { title: 'BemEvent', description: 'BemDetails', location: 'BemPlace', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(), reminderOffsets: [] })).id;
    content.BemPost = (await t.must(B.member, 'post', '/community/posts', { title: 'BemPost', content: 'BemContent', category: 'DISCUSSION' })).id;
    await db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [content.BemPost]);
    content.BemText = (await t.must(B.member, 'post', '/our-roots/texts', { topic: 'VILLAGE', text: 'BemText', toldBy: 'BemTeller', scope: 'BRANCH' })).id;

    // ---- Who looks.
    Object.assign(viewers, {
      asha: A.asha, sisterOfAsha: A.bina, unrelatedA: A.open, mainAdminA: A.chief,
      fatherOfAsha: await signedIn(A.father, A.branch), motherOfAsha: await signedIn(a.ZalMother, A.branch),
      husband: B.second, fatherOfHusband: B.owner, sisterOfHusband: B.member,
      cousinOfHusband: await signedIn(b.Bemcousin, B.branch), newcomerB: await B.newcomer(),
    });
    const third = await t.id("INSERT INTO families(name_english) VALUES('Dorvan family') RETURNING id");
    const thirdBranch = await t.id("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('B-FAM3','तेस्रो','Third',$1) RETURNING id", [third]);
    const carl = await t.id(`INSERT INTO persons(gender,living_status,branch_id,family_id,birth_date_ad,version) VALUES('MALE','LIVING',$1,$2,'1980-01-01',1) RETURNING id`, [thirdBranch, third]);
    viewers.thirdFamily = await signedIn(carl, thirdBranch);
    await db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [viewers.thirdFamily.userId, Role.BRANCH_ADMIN, thirdBranch]);
    await db.query("UPDATE family_memberships SET role='OWNER' WHERE account_id=$1", [viewers.thirdFamily.userId]);

    // Photos, so that the photo address has something to hold back.
    for (const who of [A.asha, viewers.fatherOfAsha, B.second, B.owner]) await f.moduleRef.get(ProfileService).uploadPhoto(who.userId, 'image/png', PNG);
    await f.moduleRef.get(ImageDerivativesService).processPending(10);

    // ---- Connect, through the app's own addresses, and let the days pass.
    const { code, connectionId } = await t.must(A.asha, 'post', '/family-connections', {});
    connection = connectionId;
    await t.must(B.second, 'post', '/family-connections/answer', { code, accept: true });
    await t.must(A.asha, 'post', `/family-connections/${connectionId}/confirm`, { same: true });
    await db.query("UPDATE family_connections SET opens_at = NOW() - INTERVAL '1 second'");
  }, 240000);
  afterAll(async () => {
    await t?.close();
    if (before === undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED = before;
  });

  /** What of the family `theirs` (words starting `word`) an answer holds: words, and people by their id. */
  const shown = (answer: Answer, asked: string, word: string, theirs: Record<string, string>): string[] => {
    const named = (id: string) => Object.keys(theirs).find((name) => theirs[name] === id);
    if (answer.status < 300 && /^image/.test(answer.headers['content-type'] ?? '')) return [`picture of ${named(asked.split('/')[3]) ?? asked}`];
    const text = JSON.stringify({ ...answer.body, path: undefined }) + (answer.text ?? '').replace(/"path":"[^"]*"/, '');
    const found = (text.match(new RegExp(`${word}[A-Za-z]*`, 'g')) ?? []).filter((w) => !asked.includes(w));
    for (const [name, id] of Object.entries(theirs)) if (text.includes(id) && !asked.includes(id)) found.push(name);
    return found;
  };

  /**
   * Everything read of the other family by one viewer: every read address, asked for each of their people and
   * their things. `where` are the addresses that showed something or answered unlike for an id that names nothing.
   */
  const sweep = async (who: Reader, side: 'A' | 'B') => {
    const [word, theirs] = side === 'A' ? ['Bem', b] : ['Zal', a];
    const seen = new Set<string>();
    const where = new Set<string>();
    const pages: string[] = [];
    for (const route of surface.readRoutes()) {
      const count = (route.match(/:\w+/g) ?? []).length;
      const people = /:personId|\/people\/:id|\/person\/:/.test(route);
      let targets = people ? Object.values(theirs).map((id) => [id]) : surface.targets(route);
      let query = surface.queries(route);
      if (side === 'A') {
        const own: Array<[RegExp, string[]]> = [
          [/^\/community\/(posts|reels)\/:id$/, [content.BemPost]], [/^\/calendar\/events\/:id/, [content.BemEvent]],
          [/^\/cultural\/content\/(documents|published)\/:id/, [content.BemText]], [/^\/admin\/branches\/:id/, [t.B.branch]],
          [/^\/admin\/members\/:id/, [t.B.second.userId]],
        ];
        if (!people) targets = !count ? [[]] : own.find(([p]) => p.test(route))?.[1].map((v) => Array(count).fill(v)) ?? [Array(count).fill(UNKNOWN)];
        query = query.replace(/Zal/g, 'Bem').replace(t.A.father, t.B.people.Bemowner).replace(t.A.grandfather, t.B.people.Bemgrand);
      }
      for (const values of targets) {
        const read = async (ids: string[]) => {
          let n = 0;
          const url = route.replace(/:\w+/g, () => ids[n++]) + (query && `?${query}`);
          return { url, answer: await t.call(who, 'get', url) as unknown as Answer };
        };
        const { url, answer } = await read(values);
        const found = shown(answer, url, word, theirs);
        if (found.length) { where.add(route); found.forEach((x) => seen.add(x)); }
        if (values.length && values[0] !== UNKNOWN) {
          const none = (await read(values.map((v) => (v === '3' ? v : UNKNOWN)))).answer;
          if (answer.status !== none.status) { where.add(route); if (people && answer.status === 200) pages.push(`${route.split('/')[4] ?? 'page'} ${Object.keys(theirs).find((n) => theirs[n] === values[0])}`); }
        }
      }
    }
    return { seen: [...seen].sort(), where: [...where].sort(), pages: pages.sort() };
  };

  /** The pages, trees and photos that open for these people; only two of family B and two of A have a photo. */
  const opening = (people: string[], photos: string[]) =>
    [...people.flatMap((p) => [`page ${p}`, `tree ${p}`]), ...photos.filter((p) => people.includes(p)).map((p) => `photo ${p}`)].sort();
  const check = async (viewer: string, side: 'A' | 'B', people: string[], photos: string[]) => {
    const got = await sweep(viewers[viewer], side);
    const listed = '/family-connections';
    // The other family's name comes with the list, to whoever is told of the connection at all.
    const words = got.seen.filter((x) => x !== 'Bemba' && x !== 'Zalkul');
    expect([viewer, words]).toEqual([viewer, [...people, ...photos.filter((p) => people.includes(p)).map((p) => `picture of ${p}`)].sort()]);
    expect([viewer, got.pages]).toEqual([viewer, opening(people, photos)]);
    expect([viewer, got.where.filter((r) => r !== listed && !DOORS.includes(r))]).toEqual([viewer, []]);
  };

  const OF_B = ['Bemmember', 'Bemowner', 'Bemsecond', 'Bemson', 'Bemwife'];
  const B_PHOTOS = ['Bemsecond', 'Bemowner'];
  const OF_A = ['ZalAsha', 'ZalBina', 'ZalFather', 'ZalMother'];
  const A_PHOTOS = ['ZalAsha', 'ZalFather'];

  it('is a real test: with both sides open, the couple see all that is decided', async () => {
    await check('asha', 'A', OF_B, B_PHOTOS);
    await check('husband', 'B', OF_A, A_PHOTOS);
  }, 300000);

  it('parents of the spouse see the other spouse and their parents; brothers and sisters only the other spouse', async () => {
    for (const parent of ['fatherOfAsha', 'motherOfAsha']) await check(parent, 'A', ['Bemowner', 'Bemsecond', 'Bemwife'], B_PHOTOS);
    await check('sisterOfAsha', 'A', ['Bemsecond'], B_PHOTOS);
    await check('fatherOfHusband', 'B', ['ZalAsha', 'ZalFather', 'ZalMother'], A_PHOTOS);
    await check('sisterOfHusband', 'B', ['ZalAsha'], A_PHOTOS);
  }, 600000);

  it('nobody else sees anything: other relatives, the app’s main admin, a newcomer and a third family', async () => {
    for (const viewer of ['unrelatedA', 'mainAdminA']) await check(viewer, 'A', [], []);
    for (const viewer of ['cousinOfHusband', 'newcomerB']) await check(viewer, 'B', [], []);
    await check('thirdFamily', 'A', [], []);
    await check('thirdFamily', 'B', [], []);
    for (const viewer of ['unrelatedA', 'cousinOfHusband', 'thirdFamily']) {
      expect((await t.must(viewers[viewer], 'get', '/family-connections')).connections).toEqual([]);
    }
  }, 900000);

  const page = async (viewer: string, person: string) => t.call(viewers[viewer], 'get', `/genealogy/people/${b[person] ?? a[person]}`);
  const status = async (viewer: string, person: string) => (await page(viewer, person)).status;
  const found = async (viewer: string, query: string) =>
    ((await t.must(viewers[viewer], 'get', `/genealogy/search?query=${query}`)).items as Array<{ primaryNameEnglish: string }>)
      .map((i) => i.primaryNameEnglish.split(' ')[0]).sort();

  it('shows a short card only, joined to nobody outside the door', async () => {
    const husband = (await page('asha', 'Bemsecond')).body;
    expect(husband).toMatchObject({ fromConnectedFamily: true, branchId: '', isClaimed: false, gotra: '' });
    expect(Object.keys(husband)).not.toEqual(expect.arrayContaining(['currentAddress']));
    expect(JSON.stringify(husband)).not.toMatch(/BemStreet|BemWork|BemGotra|Bemcopy|Bemgrand|Bemkid|claimedByUserId|contactPhone|birthDate/);
    expect(husband.parents.map((p: { personId: string }) => p.personId).sort()).toEqual([b.Bemowner, b.Bemwife].sort());
    expect([husband.spouses, husband.children]).toEqual([[], []]);
    const tree = (await t.must(viewers.asha, 'get', `/genealogy/people/${b.Bemsecond}/tree?ancestorGenerations=10&descendantGenerations=10`));
    expect(tree.ancestors.map((n: { id: string }) => n.id).sort()).toEqual([b.Bemowner, b.Bemwife].sort());
    expect(JSON.stringify(tree)).not.toMatch(/Bemcopy|Bemgrand|Bemgran |Bemuncle/);
  });

  it('finds them by name only, with no count or filter beyond them', async () => {
    const searched = await t.must(viewers.asha, 'get', '/genealogy/search?query=Madeup');
    expect([searched.total, await found('asha', 'Madeup')]).toEqual([5, OF_B]);
    expect(await found('sisterOfAsha', 'Madeup')).toEqual(['Bemsecond']);
    for (const filter of ['generation=3', `livingStatus=LIVING`, 'gender=MALE', 'moolGhar=a']) {
      expect((await t.must(viewers.asha, 'get', `/genealogy/search?query=Madeup&${filter}`)).items).toEqual([]);
    }
  });

  it('keeps every other door shut for the people it shows', async () => {
    const asked = async (url: string, body: (id: string) => object) => {
      const [real, none] = [await t.call(viewers.asha, 'post', url, body(b.Bemsecond)), await t.call(viewers.asha, 'post', url, body(UNKNOWN))];
      return [url, real.status === none.status, real.body.errorCode === none.body.errorCode];
    };
    for (const [url, body] of [
      ['/relative-invitations', (personId: string) => ({ personId })],
      ['/chat/conversations', (personId: string) => ({ type: 'DIRECT', personId })],
      ['/notifications/follows', (personId: string) => ({ targetType: 'PERSON', personId })],
      ['/change-requests', (targetPersonId: string) => ({ type: 'ADD_CHILD', targetPersonId, reason: 'Fictional reason for the record', proposedChanges: { primaryNameEnglish: 'Zalchild Zalkul' } })],
      ['/genealogy/relations', (id: string) => ({ personIds: [id] })],
    ] as const) {
      expect(await asked(url, body)).toEqual([url, true, true]);
    }
    expect((await t.call(viewers.mainAdminA, 'patch', `/genealogy/people/${b.Bemsecond}`, { occupation: 'x', version: 1, justificationReason: 'Fictional reason for the record' })).status).toBe(404);
  });

  it('narrows with each person’s own choice, a block, a divorce, an objection and an undo, and widens with none', async () => {
    const set = (person: string, value: string) => t.db.query('UPDATE persons SET profile_visibility=$2 WHERE id=$1', [b[person], value]);
    await set('Bemowner', 'IMMEDIATE_FAMILY');
    await set('Bemsecond', 'IMMEDIATE_FAMILY');
    expect([await status('asha', 'Bemowner'), await status('asha', 'Bemsecond'), await status('fatherOfAsha', 'Bemsecond')]).toEqual([404, 200, 404]);
    await set('Bemsecond', 'PRIVATE');
    expect(await status('asha', 'Bemsecond')).toBe(404);
    for (const person of ['Bemowner', 'Bemsecond']) await set(person, 'VERIFIED_COMMUNITY');
    // A public page stays behind the wall for whoever the door does not name.
    await set('Bemowner', 'PUBLIC');
    expect([await status('sisterOfAsha', 'Bemowner'), await status('unrelatedA', 'Bemowner'), await status('asha', 'Bemowner')]).toEqual([404, 404, 200]);
    await set('Bemowner', 'VERIFIED_COMMUNITY');

    await t.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [viewers.fatherOfHusband.userId, viewers.asha.userId]);
    expect([await status('asha', 'Bemowner'), await status('asha', 'Bemsecond'), await status('fatherOfHusband', 'ZalAsha'), await found('asha', 'Bemowner')]).toEqual([404, 200, 404, []]);
    await t.db.query('DELETE FROM chat_blocks');

    await t.db.query("UPDATE spouse_links SET status='DIVORCED' WHERE person_id=$1", [a.ZalAsha]);
    expect([await status('asha', 'Bemsecond'), await status('husband', 'ZalAsha')]).toEqual([404, 404]);
    // Nobody is removed: the connection is still there for the couple to end or keep.
    expect((await t.must(viewers.asha, 'get', '/family-connections')).connections).toMatchObject([{ connectionId: connection, state: 'OPEN', people: [] }]);
    await t.db.query("UPDATE spouse_links SET status='CURRENT' WHERE person_id=$1", [a.ZalAsha]);

    await t.db.query('UPDATE family_connections SET objected_b_at=NOW()');
    expect([await status('asha', 'Bemsecond'), await status('husband', 'ZalAsha')]).toEqual([404, 404]);
    await t.db.query('UPDATE family_connections SET objected_b_at=NULL');
    expect(await status('asha', 'Bemsecond')).toBe(200);

    process.env.FAMILIES_CONNECT_ENABLED = 'false';
    try { await check('asha', 'A', [], []); } finally { process.env.FAMILIES_CONNECT_ENABLED = 'true'; }

    await t.must(viewers.sisterOfHusband, 'get', '/family-connections');
    await t.must(viewers.husband, 'post', `/family-connections/${connection}/undo`, {});
    await check('asha', 'A', [], []);
    await check('husband', 'B', [], []);
    expect(await found('asha', 'Madeup')).toEqual([]);
  }, 900000);

  /** Nothing through any door: no page, tree, photo, search result or other read address. The list is not a door. */
  const nothing = async (viewer: string, side: 'A' | 'B') => {
    const got = await sweep(viewers[viewer], side);
    expect([viewer, got.pages, got.where.filter((r) => r !== '/family-connections')]).toEqual([viewer, [], []]);
    return got.seen;
  };

  it('shows nothing before the asker confirms, whatever else the row says', async () => {
    const { asha, husband, fatherOfAsha, fatherOfHusband } = viewers;
    await t.db.query('DELETE FROM family_connections');
    const { code } = await t.must(asha, 'post', '/family-connections', {});
    await t.must(husband, 'post', '/family-connections/answer', { code, accept: true });
    const forced = `UPDATE family_connections SET opens_at = NOW() - INTERVAL '1 day', approved_a_by = '${asha.userId}', approved_b_by = '${husband.userId}'`;
    // The table refuses it. With that taken away too, the read rule still does.
    await expect(t.db.query(forced)).rejects.toMatchObject({ constraint: expect.stringMatching(/^family_connections_/) });
    const checks = (await t.db.query(`SELECT conname, pg_get_constraintdef(oid) AS def FROM pg_constraint
      WHERE conname IN ('family_connections_answered_check', 'family_connections_unconfirmed_check')`)).rows as Array<{ conname: string; def: string }>;
    expect(checks).toHaveLength(2);
    for (const c of checks) await t.db.query(`ALTER TABLE family_connections DROP CONSTRAINT ${c.conname}`);
    try {
      await t.db.query(forced);
      for (const viewer of ['asha', 'fatherOfAsha']) await nothing(viewer, 'A');
      for (const viewer of ['husband', 'fatherOfHusband']) await nothing(viewer, 'B');
      expect((await t.must(fatherOfAsha, 'get', '/family-connections')).connections).toEqual([]);
      expect((await t.must(fatherOfHusband, 'get', '/family-connections')).connections).toMatchObject([{ state: 'WAITING_CONFIRMATION', people: [] }]);
    } finally {
      await t.db.query('DELETE FROM family_connections');
      for (const c of checks) await t.db.query(`ALTER TABLE family_connections ADD CONSTRAINT ${c.conname} ${c.def}`);
    }
  }, 900000);

  it('a forwarded code answered by an invented couple shows nothing, and the asker ends it', async () => {
    const { asha, thirdFamily, mainAdminA } = viewers;
    await t.db.query('DELETE FROM family_connections');
    const home = (await t.db.query('SELECT family_id, branch_id FROM persons WHERE id=$1', [thirdFamily.personId])).rows[0];
    await t.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Carl','Dorvan','Carl Dorvan',TRUE)", [thirdFamily.personId]);
    const invented = await t.id(`INSERT INTO persons(gender,living_status,branch_id,family_id,birth_date_ad,version) VALUES('FEMALE','LIVING',$1,$2,'1980-01-01',1) RETURNING id`, [home.branch_id, home.family_id]);
    await t.db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) VALUES($1,$2,'CURRENT','VERIFIED',$3)", [thirdFamily.personId, invented, home.family_id]);

    const { code, connectionId } = await t.must(asha, 'post', '/family-connections', {});
    await t.must(thirdFamily, 'post', '/family-connections/answer', { code, accept: true });
    // The one place the other side's words show: to the asker, to be checked.
    expect((await t.must(asha, 'get', '/family-connections')).connections).toMatchObject([
      { state: 'WAITING_CONFIRMATION', canConfirm: true, otherSideSays: { personNameEnglish: 'Carl Dorvan', familyNameEnglish: 'Dorvan family' } }]);
    // Another admin of the asking family is told that there is an answer, and nothing the other side wrote.
    expect(JSON.stringify(await t.must(mainAdminA, 'get', '/family-connections'))).not.toMatch(/Carl|Dorvan|otherSideSays/);
    const across = async () => [
      (await t.call(asha, 'get', `/genealogy/people/${thirdFamily.personId}`)).status,
      (await t.call(thirdFamily, 'get', `/genealogy/people/${asha.personId}`)).status,
      (await t.call(thirdFamily, 'get', `/genealogy/people/${asha.personId}/tree`)).status,
      (await t.call(thirdFamily, 'get', `/genealogy/people/${asha.personId}/photo`)).status,
      (await t.must(asha, 'get', '/genealogy/search?query=Carl')).items.length,
    ];
    expect(await across()).toEqual([404, 404, 404, 404, 0]);
    await nothing('thirdFamily', 'A');

    const no = await t.must(asha, 'post', `/family-connections/${connectionId}/confirm`, { same: false });
    expect(no).toMatchObject({ state: 'DECLINED', otherFamilyNameEnglish: null, people: [] });
    expect(JSON.stringify(no)).not.toMatch(/Carl|Dorvan/);
    expect((await t.must(thirdFamily, 'get', '/family-connections')).connections).toEqual([]);
    expect(await across()).toEqual([404, 404, 404, 404, 0]);
    await nothing('thirdFamily', 'A');
  }, 600000);
});
