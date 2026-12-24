import type { FamilyFixture } from './family-fixture';
import type { CircleReach, FamilyCircle, FamilyLinks } from '../../src/modules/genealogy/privacy/family-circles';

/**
 * TREE-CIRCLES: a made-up family and the written table of who stands in whose circle (settings at default).
 *
 *   GA + GB                         HA + HB                    XP
 *     A1 + X1                         B1 + Y1                    X1, XS
 *       C1 + K1 -> M                    K1, K2
 *       C2 + K2 -> N (adopted)        B2 + S (step-parent of the twins)
 *     A2, divorced from E               L1, L2 (twins of the same name)
 *       D1 (of A2 and E) -> D2 -> D3
 *
 * C1+K1 and C2+K2 are two marriages between the same two families.
 */
export const PARENTS = [
  ['GA', 'A1'], ['GB', 'A1'], ['GA', 'A2'], ['GB', 'A2'], ['XP', 'X1'], ['XP', 'XS'],
  ['A1', 'C1'], ['X1', 'C1'], ['A1', 'C2'], ['X1', 'C2'], ['A2', 'D1'], ['E', 'D1'], ['D1', 'D2'], ['D2', 'D3'],
  ['HA', 'B1'], ['HB', 'B1'], ['HA', 'B2'], ['HB', 'B2'], ['B1', 'K1'], ['Y1', 'K1'], ['B1', 'K2'], ['Y1', 'K2'],
  ['B2', 'L1'], ['B2', 'L2'], ['C1', 'M'], ['K1', 'M'], ['C2', 'N'], ['K2', 'N'],
] as const;
export const COUPLES = [['GA', 'GB'], ['A1', 'X1'], ['HA', 'HB'], ['B1', 'Y1'], ['B2', 'S'], ['C1', 'K1'], ['C2', 'K2']] as const;
export const DIVORCED = [['A2', 'E']] as const;
export const LINKS: FamilyLinks = { parents: PARENTS, couples: COUPLES };

/** viewer: [CLOSE besides themself, RELATIVES, LINE]. Anyone not named is not there at all. */
export const TABLE: Record<string, [string, string, string]> = {
  GA: ['GB A1 A2 C1 C2 D1', 'D2 D3 M N X1 K1 K2 XP', ''],
  GB: ['GA A1 A2 C1 C2 D1', 'D2 D3 M N X1 K1 K2 XP', ''],
  A1: ['GA GB X1 A2 C1 C2 M N', 'D1 K1 K2 XP XS B1 Y1', 'D2 D3'],
  X1: ['XP XS A1 C1 C2 M N', 'GA GB A2 D1 K1 K2 B1 Y1', ''],
  XP: ['X1 XS C1 C2', 'A1 GA GB M N K1 K2', ''],
  XS: ['XP X1', 'C1 C2 A1 K1 K2', 'M N'],
  A2: ['GA GB A1 D1 D2', 'C1 C2 X1 K1 K2 D3', 'M N'],
  E: ['D1 D2', 'D3', ''],
  C1: ['A1 X1 GA GB XP C2 K1 M', 'N A2 D1 D2 XS K2 B1 Y1', 'D3'],
  C2: ['A1 X1 GA GB XP C1 K2 N', 'M A2 D1 D2 XS K1 B1 Y1', 'D3'],
  D1: ['A2 E GA GB D2 D3', 'A1 C1 C2 M N X1 K1 K2', ''],
  D2: ['D1 D3 A2 E', 'GA GB', 'A1 C1 C2 M N X1 K1 K2'],
  D3: ['D2 D1', 'A2 E', 'GA GB A1 C1 C2 M N X1 K1 K2'],
  HA: ['HB B1 B2 K1 K2 L1 L2', 'M N Y1 S C1 C2', ''],
  HB: ['HA B1 B2 K1 K2 L1 L2', 'M N Y1 S C1 C2', ''],
  B1: ['HA HB Y1 B2 K1 K2 M N', 'L1 L2 S C1 C2 A1 X1', ''],
  Y1: ['B1 K1 K2 M N', 'HA HB B2 L1 L2 C1 C2 A1 X1', ''],
  B2: ['HA HB B1 S L1 L2', 'K1 K2 Y1 C1 C2', 'M N'],
  S: ['B2', 'HA HB B1 K1 K2 L1 L2', ''],
  K1: ['B1 Y1 HA HB K2 C1 M', 'N B2 L1 L2 S C2 A1 X1', ''],
  K2: ['B1 Y1 HA HB K1 C2 N', 'M B2 L1 L2 S C1 A1 X1', ''],
  L1: ['L2 B2 HA HB', 'B1 K1 K2 M N S Y1 C1 C2', ''],
  L2: ['L1 B2 HA HB', 'B1 K1 K2 M N S Y1 C1 C2', ''],
  M: ['C1 K1 A1 X1 B1 Y1', 'GA GB XP HA HB C2 N K2', 'XS A2 D1 D2 D3 B2 L1 L2 S'],
  N: ['C2 K2 A1 X1 B1 Y1', 'GA GB XP HA HB C1 M K1', 'XS A2 D1 D2 D3 B2 L1 L2 S'],
};
export const PEOPLE = Object.keys(TABLE);

export function expectedCircle(viewer: string, person: string): FamilyCircle | undefined {
  if (viewer === person) return 'CLOSE';
  const [close, relatives, line] = TABLE[viewer].map((row) => row.split(' '));
  return close.includes(person) ? 'CLOSE' : relatives.includes(person) ? 'RELATIVES' : line.includes(person) ? 'LINE' : undefined;
}
export const reach = (relativesGenerations = 2, lineGenerations: number | null = null): CircleReach => ({ relativesGenerations, lineGenerations });

// What each person chose. Everyone else keeps the default: seen as far as the circles, not on the family line.
export const DECEASED = ['GA', 'HA'];
export const ON_THE_LINE = ['D3', 'L1', 'S', 'C2'];
export const CHILDREN = ['M', 'N'];
export const CHOICE: Record<string, string> = { K2: 'IMMEDIATE_FAMILY', XS: 'PRIVATE', B2: 'RELATIVES', D2: 'PUBLIC' };

/** Puts the family on a database; gives each name its person id. */
export async function plantCircleFamily(f: FamilyFixture): Promise<Record<string, string>> {
  const id: Record<string, string> = {};
  for (const p of PEOPLE) {
    id[p] = await f.person(p === 'L1' || p === 'L2' ? 'Twin Same' : `${p} Madeup`, {
      visibility: CHOICE[p], living: DECEASED.includes(p) ? 'DECEASED' : 'LIVING', birth: CHILDREN.includes(p) ? '2020-01-01' : undefined,
    });
  }
  await f.db.query('UPDATE persons SET show_in_family_line = TRUE WHERE id = ANY($1)', [[...ON_THE_LINE, 'M'].map((p) => id[p])]);
  for (const [parent, child] of PARENTS) {
    await f.db.query("INSERT INTO parent_links (parent_id, child_id, parent_type, confidence) VALUES ($1,$2,$3,'VERIFIED')",
      [id[parent], id[child], child === 'N' ? 'ADOPTIVE' : 'BIOLOGICAL']);
  }
  for (const [a, b] of COUPLES) await f.spouses(id[a], id[b]);
  for (const [a, b] of DIVORCED) await f.db.query("INSERT INTO spouse_links (person_id, spouse_id, status, confidence) VALUES ($1,$2,'DIVORCED','VERIFIED')", [id[a], id[b]]);
  return id;
}
