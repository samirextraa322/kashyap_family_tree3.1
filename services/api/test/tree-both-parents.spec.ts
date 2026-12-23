import { GenealogyService } from '../src/modules/genealogy/genealogy.service';

/** Fictional family: child <- father + mother (married) <- one parent each. */
const PARENTS: Record<string, string[]> = {
  child: ['father', 'mother'],
  father: ['paternal'],
  mother: ['maternal'],
};
const SPOUSES: Record<string, string[]> = { father: ['mother'], mother: ['father'] };

function service() {
  const person = (id: string) => ({ id, gender: 'OTHER', generation: 1, living_status: 'LIVING', is_claimed: false });
  const people = {
    resolveCanonicalPerson: async (id: string) => ({ person: person(id) }),
    findById: async (id: string) => person(id),
    findNamesByPersonId: async (id: string) => [{ language: 'en', full_name: id }],
  };
  const links = {
    getChildrenByParentId: async (id: string) =>
      Object.keys(PARENTS).filter((c) => PARENTS[c].includes(id)).map((child_id) => ({ child_id })),
    getParentsByChildId: async (id: string) => (PARENTS[id] ?? []).map((parent_id) => ({ parent_id })),
    getSpousesByPersonId: async (id: string) => (SPOUSES[id] ?? []).map((spouse_id) => ({ spouse_id })),
  };
  const privacy = { isRecordVisible: () => true, filterTreeNode: (node: unknown) => node };
  return new GenealogyService(people as never, links as never, { isAvailable: () => true, query: async () => ({ rows: [] }) } as never,
    {} as never, privacy as never, {} as never);
}

describe('family tree with married parents', () => {
  it('returns both parents as ancestors, each with their own parents', async () => {
    const tree = await service().getTree({ rootPersonId: 'child', ancestorGenerations: 2, descendantGenerations: 1 });
    expect(tree.ancestors!.map((p) => [p.id, p.ancestors!.map((a) => a.id)])).toEqual([
      ['father', ['paternal']],
      ['mother', ['maternal']],
    ]);
    expect(tree.ancestors!.flatMap((p) => p.spouses!)).toEqual([]);
  });

  it('still shows the spouse of the person in focus', async () => {
    const tree = await service().getTree({ rootPersonId: 'father', ancestorGenerations: 1, descendantGenerations: 1 });
    expect(tree.spouses!.map((p) => p.id)).toEqual(['mother']);
    expect(tree.children!.map((p) => p.id)).toEqual(['child']);
  });
});
