/** Counting along recorded parent links. Pure: the caller passes only links between people the viewer may see. */
export interface FamilyLink {
  parentId: string;
  childId: string;
  /** The parent is recorded as male. */
  father: boolean;
  branchId: string | null;
}

/**
 * The oldest forefather on record: from father to father, as far as the visible links go. With two recorded
 * fathers the one in the viewer's branch is followed; if that does not settle it we stop rather than guess.
 */
export function forefatherOf(personId: string, branchId: string | null, links: readonly FamilyLink[]): { id: string; back: number } | null {
  const fathers = new Map<string, FamilyLink[]>();
  for (const link of links) if (link.father) fathers.set(link.childId, [...(fathers.get(link.childId) ?? []), link]);
  const walked = new Set([personId]);
  let at = personId;
  for (;;) {
    let next = fathers.get(at) ?? [];
    if (next.length > 1) next = next.filter((link) => link.branchId !== null && link.branchId === branchId);
    if (next.length !== 1 || walked.has(next[0].parentId)) break;
    at = next[0].parentId;
    walked.add(at);
  }
  return walked.size > 1 ? { id: at, back: walked.size - 1 } : null;
}

/** How many generations the longest line from parent to child holds. One person alone is one generation. */
export function generationsIn(people: readonly string[], links: readonly FamilyLink[]): number {
  const waitingFor = new Map<string, number>(people.map((id) => [id, 0]));
  const children = new Map<string, string[]>();
  for (const { parentId, childId } of links) {
    waitingFor.set(childId, (waitingFor.get(childId) ?? 0) + 1);
    children.set(parentId, [...(children.get(parentId) ?? []), childId]);
  }
  // Level by level from people without parents here. A wrong loop in the data is never entered.
  let level = [...waitingFor].filter(([, parents]) => parents === 0).map(([id]) => id);
  let generations = 0;
  while (level.length) {
    generations++;
    const next: string[] = [];
    for (const id of level) for (const child of children.get(id) ?? []) {
      const left = waitingFor.get(child)! - 1;
      waitingFor.set(child, left);
      if (left === 0) next.push(child);
    }
    level = next;
  }
  return generations;
}
