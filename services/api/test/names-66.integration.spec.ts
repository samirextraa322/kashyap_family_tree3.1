import { Role } from '@kashyap/contracts';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { SearchService } from '../src/modules/genealogy/search.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// Fictional data. Manager runs this on disposable PostgreSQL, including old-code proof.
describe('NAMES-66 page-local parent hints', () => {
  let f: FamilyFixture;
  let me: Member;
  let search: SearchService;
  let children: string[];
  let father: string;
  let mother: string;
  const viewer = () => ({ userId: me.userId, personId: me.personId, roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true });
  const find = () => search.searchPersons({ query: 'Same Fictional', limit: 100 }, viewer());
  beforeAll(async () => {
    f = await familyFixture('names_66');
    me = await f.member('Viewer Fictional');
    search = f.moduleRef.get(SearchService);
    children = [await f.person('Same Fictional', { visibility: 'PUBLIC' }), await f.person('Same Fictional', { visibility: 'PUBLIC' })];
    father = await f.person('Father Fictional', { visibility: 'PUBLIC', gender: 'MALE' });
    mother = await f.person('Mother Fictional', { visibility: 'PUBLIC', gender: 'FEMALE' });
    await f.parent(mother, children[0]);
    await f.parent(father, children[0]);
    await f.parent(mother, children[1]);
  }, 180000);
  afterAll(async () => { await f?.close(); });
  it('NAMES-66 chooses recorded father first, otherwise mother, in one batch', async () => {
    const spy = jest.spyOn(f.moduleRef.get(PersonRepository), 'searchParents');
    const result = await find();
    expect(result.items.find(p => p.id === children[0])?.childOf?.nameEnglish).toBe('Father Fictional');
    expect(result.items.find(p => p.id === children[1])?.childOf?.nameEnglish).toBe('Mother Fictional');
    expect(spy).toHaveBeenCalledTimes(1);
    spy.mockRestore();
  });
  it('NAMES-66 unique names and a one-result page do not query parents', async () => {
    const spy = jest.spyOn(f.moduleRef.get(PersonRepository), 'searchParents');
    for (const filter of [{ query: 'Same Fictional', limit: 1 }, { query: 'Father Fictional', limit: 1 }]) {
      const result = await search.searchPersons(filter, viewer());
      expect(result.items).toHaveLength(1);
      expect(result.items[0]).not.toHaveProperty('childOf');
    }
    expect(spy).not.toHaveBeenCalled();
    spy.mockRestore();
  });
  it.each(['hidden', 'archived', 'minor-protected'])('NAMES-66 omits %s parents', async kind => {
    try {
      if (kind === 'hidden') await f.db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=ANY($1::uuid[])", [[father, mother]]);
      if (kind === 'archived') await f.db.query("UPDATE persons SET is_archived=TRUE, archive_reason='Fictional' WHERE id=ANY($1::uuid[])", [[father, mother]]);
      if (kind === 'minor-protected') await f.db.query("UPDATE persons SET is_minor_protected=TRUE, birth_date_ad='2020-01-01' WHERE id=ANY($1::uuid[])", [[father, mother]]);
      expect((await find()).items.filter(p => children.includes(p.id)).every(p => !p.childOf)).toBe(true);
    } finally {
      await f.db.query("UPDATE persons SET profile_visibility='PUBLIC', is_archived=FALSE, archive_reason=NULL, is_minor_protected=FALSE, birth_date_ad='1980-01-01' WHERE id=ANY($1::uuid[])", [[father, mother]]);
    }
  });
  it('NAMES-66 other-family parents never pass the search visibility predicate', async () => {
    const family = (await f.db.query<{ id: string }>("INSERT INTO families(name_english) VALUES('Fictional Elsewhere') RETURNING id")).rows[0].id;
    const ids: string[] = [];
    for (let i = 0; i < 3; i++) {
      const id = (await f.db.query<{ id: string }>(`INSERT INTO persons(family_id,gender,living_status,profile_visibility,birth_date_ad)
        VALUES($1,'MALE','LIVING','PUBLIC','1980-01-01') RETURNING id`, [family])).rows[0].id;
      ids.push(id);
      await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Other','Fictional','Other Fictional',true)", [id]);
    }
    for (const child of ids.slice(1)) await f.db.query('INSERT INTO parent_links(parent_id,child_id,family_id) VALUES($1,$2,$3)', [ids[0], child, family]);
    expect(await f.moduleRef.get(PersonRepository).searchParents(ids.slice(1), viewer(), [])).toEqual([]);
    expect(JSON.stringify(await find())).not.toContain('Other Fictional');
  });
  it('NAMES-66 other-branch wall hides parent while children remain searchable', async () => {
    const root = await f.person('Root Fictional', { visibility: 'PUBLIC' });
    await f.parent(root, father);
    const family = (await f.db.query<{ family_id: string }>('SELECT family_id FROM persons WHERE id=$1', [father])).rows[0].family_id;
    const branch = (await f.db.query<{ id: string }>("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional Private',true) RETURNING id", [family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)', [root, branch, family]);
    // Children are roots of an open branch, so the closed branch stops before them.
    const open = (await f.db.query<{ id: string }>("INSERT INTO family_branches(family_id,name_english) VALUES($1,'Fictional Open') RETURNING id", [family])).rows[0].id;
    for (const child of children) await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,$4)', [child, open, family, child === children[0]]);
    try {
      const result = await find();
      expect(result.items.filter(p => children.includes(p.id))).toHaveLength(2);
      expect(result.items.find(p => p.id === children[0])?.childOf?.nameEnglish).toBe('Mother Fictional');
    } finally {
      await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=ANY($1::uuid[])', [[branch, open]]);
      await f.db.query('DELETE FROM family_branches WHERE id=ANY($1::uuid[])', [[branch, open]]);
    }
  });
  it('NAMES-66 half-approved viewer gets no parent context', async () => {
    const result = await search.searchPersons({ query: 'Same Fictional' }, { ...viewer(), roles: [Role.REGISTERED_USER], isVerifiedMember: false });
    expect(result.items.filter(p => children.includes(p.id))).toHaveLength(2);
    expect(result.items.every(p => !p.childOf)).toBe(true);
  });
});
