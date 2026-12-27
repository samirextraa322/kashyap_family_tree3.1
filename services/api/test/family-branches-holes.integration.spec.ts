import { branchFamily, BranchFamily } from './helpers/branch-family';

/** Ways round the wall of a private branch: an id spelled differently. */
describe('A private branch: ways round the wall', () => {
  let t: BranchFamily;
  let dharan: string;

  beforeAll(async () => {
    t = await branchFamily('family_branches_holes');
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  let closed = false;
  const close = async () => {
    if (!closed) await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    closed = true;
  };
  it('a person asked for by an id spelled without its dashes is as hidden as with them', async () => {
    await close();
    const hidden = t.p.Prvuncle;
    const spellings = [hidden.replace(/-/g, ''), `%7B${hidden}%7D`, hidden.replace(/-/g, '').toUpperCase(), hidden.replace(/^(.{8})-(.{4})-/, '$1$2')];
    for (const spelling of spellings) {
      for (const url of [`/genealogy/people/${spelling}`, `/genealogy/people/${spelling}/tree`]) {
        const answer = await t.call(t.who.Poksis, 'get', url);
        expect({ url, status: answer.status }).toEqual({ url, status: 404 });
        expect(JSON.stringify(answer.body)).not.toContain('Prvuncle');
      }
    }
    // Its own people may still write it any way they like.
    expect((await t.call(t.who.Prvadmin, 'get', `/genealogy/people/${spellings[0]}`)).status).toBe(200);
  });
});
