import { forefatherOf, generationsIn, type FamilyLink } from './vansha';
import { PREPARED_ARTICLES } from './prepared-articles';

const link = (parentId: string, childId: string, father = true, branchId = 'b'): FamilyLink => ({ parentId, childId, father, branchId });

describe('counting along the vansha', () => {
  it('goes from father to father and never through a mother', () => {
    expect(forefatherOf('me', 'b', [link('dad', 'me'), link('mum', 'me', false), link('mumsdad', 'mum'), link('grand', 'dad')])).toEqual({ id: 'grand', back: 2 });
    expect(forefatherOf('me', 'b', [link('mum', 'me', false), link('mumsdad', 'mum')])).toBeNull();
  });
  it('stops instead of guessing between two recorded fathers', () => {
    expect(forefatherOf('me', 'b', [link('one', 'me'), link('two', 'me')])).toBeNull();
    expect(forefatherOf('me', 'b', [link('one', 'me'), link('two', 'me', true, 'other')])).toEqual({ id: 'one', back: 1 });
  });
  it('ends on a loop in the records', () => {
    expect(forefatherOf('a', 'b', [link('b', 'a'), link('a', 'b')])).toEqual({ id: 'b', back: 1 });
    expect(generationsIn(['a', 'b', 'c'], [link('b', 'a'), link('a', 'b')])).toBe(1);
  });
  it('counts the longest line from parent to child', () => {
    expect(generationsIn(['me'], [])).toBe(1);
    expect(generationsIn(['g', 'p', 'me', 'x'], [link('g', 'p'), link('p', 'me'), link('x', 'me'), link('g', 'me')])).toBe(3);
  });
});

describe('prepared articles', () => {
  it('each has both languages, a readable length and at least two sources with a link', () => {
    expect(PREPARED_ARTICLES.length).toBeGreaterThanOrEqual(8);
    for (const a of PREPARED_ARTICLES) {
      expect(a.sources.length).toBeGreaterThanOrEqual(2);
      expect(new Set(a.sources.map((s) => new URL(s.url).hostname)).size).toBeGreaterThanOrEqual(2);
      const words = a.contentEnglish.split(/\s+/).length;
      expect(words).toBeGreaterThanOrEqual(110);
      expect(words).toBeLessThanOrEqual(210);
      expect(a.contentNepali).not.toMatch(/[A-Za-z]{3}/);
    }
  });
  it('gives no rule about who may marry, impurity or rank', () => {
    for (const a of PREPARED_ARTICLES) {
      expect(`${a.contentEnglish} ${a.contentNepali}`).not.toMatch(/\bcaste|impur|jutho|same gotra|higher|lower|जात\s|जुठो|सूतक|सगोत्र/i);
    }
  });
});
