import { CircleSubject, FamilyGraph, circleSeen, classifyCircles } from '../src/modules/genealogy/privacy/family-circles';
import { isLivingMinor } from '../src/common/privacy/known-minor';
import { COUPLES, LINKS, PARENTS, PEOPLE, expectedCircle, reach } from './helpers/circle-family';

const graph = new FamilyGraph(LINKS);
const circle = (viewer: string, person: string, r = reach()) => classifyCircles(viewer, graph, r).get(person);
/** great-great-…: p0 -> p1 -> … -> p20, and at each height a side line q(i) -> … */
const ladder = () => {
  const parents: [string, string][] = [];
  for (let i = 0; i < 20; i++) parents.push([`p${i}`, `p${i + 1}`], [`p${i}`, `s${i}_1`]);
  for (let i = 0; i < 20; i++) for (let d = 1; d < 9; d++) parents.push([`s${i}_${d}`, `s${i}_${d + 1}`]);
  return new FamilyGraph({ parents, couples: [] });
};

describe('family circles by kinship', () => {
  it.each(PEOPLE)('matches the written table for %s, person by person', (viewer) => {
    const found = classifyCircles(viewer, graph, reach());
    const wrong = PEOPLE.filter((p) => found.get(p) !== expectedCircle(viewer, p)).map((p) => `${p}: ${found.get(p)} not ${expectedCircle(viewer, p)}`);
    expect(wrong).toEqual([]);
  });

  it('shows the groom to the bride\'s cousin, but not his cousins, uncle or grandparents', () => {
    expect(circle('L1', 'C1')).toBe('RELATIVES');
    for (const his of ['D1', 'A2', 'A1', 'GA']) expect(circle('L1', his)).toBeUndefined();
  });

  it('a second marriage between the same families changes nothing for anyone but that couple\'s own circle', () => {
    const without = new FamilyGraph({ parents: PARENTS.filter(([, c]) => c !== 'N'), couples: COUPLES.filter(([a]) => a !== 'C2') });
    for (const viewer of ['L1', 'L2', 'D1', 'D2', 'D3', 'GA', 'A2', 'HA', 'S', 'E', 'XS']) {
      const before = classifyCircles(viewer, without, reach());
      const after = classifyCircles(viewer, graph, reach());
      const gained = [...after.keys()].filter((p) => !before.has(p));
      expect(gained.filter((p) => !['C2', 'K2', 'N'].includes(p))).toEqual([]);
    }
  });

  it('never walks on from a spouse who is not the viewer\'s own', () => {
    const chain = new FamilyGraph({
      parents: [['gp', 'p'], ['gp', 'aunt'], ['p', 'me'], ['inlaw', 'uncle'], ['inlaw', 'other']], couples: [['aunt', 'uncle'], ['other', 'far']],
    });
    const mine = classifyCircles('me', chain, reach(5));
    expect(mine.get('uncle')).toBe('RELATIVES');
    for (const id of ['inlaw', 'other', 'far']) expect(mine.has(id)).toBe(false);
  });

  it('a step-parent and a stepchild see each other, and nothing further from them', () => {
    const g = new FamilyGraph({
      parents: [['mum', 'kid'], ['dad', 'kid'], ['step', 'own'], ['kid', 'grandkid'], ['stepGran', 'step'], ['kidInLaw2', 'kidInLaw']],
      couples: [['mum', 'step'], ['kid', 'kidInLaw']],
    });
    const step = classifyCircles('step', g, reach(5));
    expect(step.get('kid')).toBe('RELATIVES');
    for (const id of ['grandkid', 'kidInLaw', 'kidInLaw2', 'dad']) expect(step.has(id)).toBe(false);
    const kid = classifyCircles('kid', g, reach(5));
    expect(kid.get('step')).toBe('RELATIVES');
    for (const id of ['own', 'stepGran']) expect(kid.has(id)).toBe(false);
  });

  it('a step-parent does not see a stepchild under 18', () => {
    const child: CircleSubject = { profileVisibility: 'VERIFIED_COMMUNITY', deceased: false, livingMinor: true, showInFamilyLine: false };
    expect(circle('S', 'L1')).toBe('RELATIVES');
    expect(circleSeen(circle('S', 'L1'), child)).toBeNull();
    expect(circleSeen(circle('B2', 'L1'), child)).toBe('CLOSE');
  });

  it('takes the closest way when cousins married', () => {
    const g = new FamilyGraph({
      parents: [['r', 'a'], ['r', 'b'], ['a', 'x'], ['b', 'y'], ['x', 'kid'], ['y', 'kid']], couples: [['x', 'y']],
    });
    expect(classifyCircles('x', g, reach()).get('y')).toBe('CLOSE');
    expect(classifyCircles('kid', g, reach()).get('r')).toBe('RELATIVES');
    expect(classifyCircles('a', g, reach()).get('kid')).toBe('CLOSE');
  });

  it('ends on a loop in the records', () => {
    const g = new FamilyGraph({ parents: [['a', 'b'], ['b', 'c'], ['c', 'a']], couples: [['a', 'a']] });
    expect(classifyCircles('a', g, reach()).size).toBe(3);
  });

  it.each([
    // N, furthest shared ancestor still RELATIVES, steps down from it
    [1, 1], [2, 2], [5, 5],
  ])('relatives setting %i reaches a shared ancestor %i up and one below the viewer', (n, up) => {
    const g = ladder(); // the viewer is p20; s(20-u)_d shares the ancestor u up and stands d below it
    const seen = classifyCircles('p20', g, reach(n));
    expect(seen.get(`s${20 - up}_${up + 1}`)).toBe('RELATIVES');
    expect(seen.get(`s${20 - up}_${up + 2}`)).toBe('LINE');
    expect(seen.get(`s${20 - up - 1}_1`)).toBe('LINE');
    expect(seen.get(`p${20 - up - 1}`)).toBe(n === 1 ? 'CLOSE' : 'RELATIVES'); // grandparents are always close
    expect(seen.get(`p${20 - up - 2}`)).toBe('LINE');
  });

  it.each([[2, 2], [15, 15], [null, 20]])('family line setting %s ends at a shared ancestor %i up', (limit, up) => {
    const seen = classifyCircles('p20', ladder(), reach(1, limit));
    expect(seen.get(`s${20 - up}_8`)).toBe('LINE');
    if (up < 20) expect(seen.has(`s${20 - up - 1}_1`)).toBe(false);
  });

  it('close family is the same at every setting', () => {
    for (const viewer of PEOPLE) {
      const close = (r: ReturnType<typeof reach>) => [...classifyCircles(viewer, graph, r)].filter(([, c]) => c === 'CLOSE').map(([id]) => id).sort();
      expect(close(reach(1, 2))).toEqual(close(reach(5, null)));
    }
  });
});

describe('what a person chose', () => {
  const person = (over: Partial<CircleSubject> = {}): CircleSubject => ({
    profileVisibility: 'VERIFIED_COMMUNITY', deceased: false, livingMinor: false, showInFamilyLine: false, ...over,
  });
  it.each([
    ['PRIVATE', null, null, null],
    ['IMMEDIATE_FAMILY', 'CLOSE', null, null],
    ['RELATIVES', 'CLOSE', 'RELATIVES', null],
    ['VERIFIED_COMMUNITY', 'CLOSE', 'RELATIVES', 'LINE'],
    ['anything else', null, null, null],
  ])('%s, and shown in the family line', (profileVisibility, close, relatives, line) => {
    const p = person({ profileVisibility, showInFamilyLine: true });
    expect([circleSeen('CLOSE', p), circleSeen('RELATIVES', p), circleSeen('LINE', p)]).toEqual([close, relatives, line]);
  });
  it('is not in the family line until they choose it or have passed away', () => {
    expect(circleSeen('LINE', person())).toBeNull();
    expect(circleSeen('LINE', person({ deceased: true }))).toBe('LINE');
    expect(circleSeen('LINE', person({ deceased: true, profileVisibility: 'RELATIVES' }))).toBeNull();
  });
  it('nothing opens a living child beyond close family', () => {
    for (const profileVisibility of ['PUBLIC', 'RELATIVES', 'VERIFIED_COMMUNITY']) {
      const child = person({ livingMinor: true, showInFamilyLine: true, profileVisibility });
      expect([circleSeen('CLOSE', child), circleSeen('RELATIVES', child), circleSeen('LINE', child)]).toEqual(['CLOSE', null, null]);
    }
  });
});

describe('a living child by any recorded date', () => {
  const now = new Date('2026-12-24T06:00:00Z'); // BS 2083-09-09
  it.each([
    [{ birth_date_ad: '2008-12-25' }, true], [{ birth_date_ad: '2008-12-24' }, false], [{ birth_year_bs: 2065 }, true], [{ birth_year_bs: 2064 }, false],
    [{ birth_date_bs: '2070-01-01' }, true], [{ birth_date_bs: '2050-01-01' }, false], [{}, false], [{ is_minor_protected: true }, true],
    [{ is_minor_protected: true, living_status: 'DECEASED' }, false], [{ birth_date_ad: '1990-01-01', birth_date_bs: '2070-01-01' }, true],
  ])('%j -> %s', (facts, minor) => expect(isLivingMinor({ living_status: 'LIVING', ...facts }, now)).toBe(minor));
});
