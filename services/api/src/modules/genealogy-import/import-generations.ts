import type { GenealogyImportPayload } from '@kashyap/contracts';

/**
 * Computes effective generations for an imported family without changing recorded parents.
 * - Anyone with parents in the batch gets max(known parent generation) + 1.
 * - Someone with no parents in the batch who married into the family gets their spouse's generation.
 * - Founding parents (no parents, have children, and no spouse/co-parent with parents) start at Generation 1.
 * - Anyone whose generation still cannot be known gets null.
 */
export function computeImportedGenerations(
  payload: GenealogyImportPayload,
): Map<string, number | null> {
  const ids = new Set(payload.persons.map((p) => p.sourceId));
  const parentsByChild = new Map<string, string[]>();
  const childrenByParent = new Map<string, string[]>();
  const spousesByPerson = new Map<string, string[]>();
  const coParentsByPerson = new Map<string, string[]>();

  const push = (map: Map<string, string[]>, key: string, value: string) => {
    const list = map.get(key);
    if (list) {
      if (!list.includes(value)) list.push(value);
    } else {
      map.set(key, [value]);
    }
  };

  for (const link of payload.parentLinks) {
    if (!ids.has(link.parentSourceId) || !ids.has(link.childSourceId)) continue;
    if (link.parentSourceId === link.childSourceId) continue;
    push(parentsByChild, link.childSourceId, link.parentSourceId);
    push(childrenByParent, link.parentSourceId, link.childSourceId);
  }

  for (const parents of parentsByChild.values()) {
    if (parents.length > 1) {
      for (const a of parents) {
        for (const b of parents) {
          if (a !== b) push(coParentsByPerson, a, b);
        }
      }
    }
  }

  for (const u of payload.unions ?? []) {
    if (!ids.has(u.partner1SourceId) || !ids.has(u.partner2SourceId)) continue;
    if (u.partner1SourceId === u.partner2SourceId) continue;
    push(spousesByPerson, u.partner1SourceId, u.partner2SourceId);
    push(spousesByPerson, u.partner2SourceId, u.partner1SourceId);
  }

  // Detect who has at least one parent inside the batch (i.e. not a root / married-in).
  const hasParents = (id: string) => (parentsByChild.get(id)?.length ?? 0) > 0;
  const hasChildren = (id: string) => (childrenByParent.get(id)?.length ?? 0) > 0;

  // For each person, determine whether any ancestor-linked spouse/co-parent exists in the batch.
  const hasAncestorViaParent = new Map<string, boolean>();
  const visiting = new Set<string>();
  const checkAnc = (id: string): boolean => {
    const cached = hasAncestorViaParent.get(id);
    if (cached !== undefined) return cached;
    if (visiting.has(id)) return false;
    visiting.add(id);
    const result = hasParents(id);
    visiting.delete(id);
    hasAncestorViaParent.set(id, result);
    return result;
  };
  for (const id of ids) checkAnc(id);

  // Founding ancestors: no parents, have children, and neither an explicit spouse nor a co-parent has parents.
  const gen = new Map<string, number | null>();
  for (const id of ids) {
    if (hasParents(id) || !hasChildren(id)) continue;
    const spouses = spousesByPerson.get(id) ?? [];
    const coParents = coParentsByPerson.get(id) ?? [];
    const marriedToDescendant = [...spouses, ...coParents].some((s) => hasAncestorViaParent.get(s));
    if (!marriedToDescendant) {
      gen.set(id, 1);
    }
  }

  // Iterative fixed-point propagation along parent links and explicit spouse links.
  const sortedIds = Array.from(ids).sort();
  for (let round = 0; round < 100; round++) {
    let changed = false;
    for (const id of sortedIds) {
      if (hasParents(id)) {
        const parentGens = (parentsByChild.get(id) ?? [])
          .map((p) => gen.get(p))
          .filter((g): g is number => typeof g === 'number');
        if (parentGens.length > 0) {
          const next = Math.min(Math.max(...parentGens) + 1, 100);
          if (gen.get(id) !== next) {
            gen.set(id, next);
            changed = true;
          }
        }
      } else {
        const spouseGens = (spousesByPerson.get(id) ?? [])
          .slice()
          .sort()
          .map((s) => gen.get(s))
          .filter((g): g is number => typeof g === 'number');
        if (spouseGens.length > 0) {
          const next = spouseGens[0];
          if (gen.get(id) === undefined || gen.get(id) === null) {
            gen.set(id, next);
            changed = true;
          }
        }
      }
    }
    if (!changed) break;
  }

  // Final result: computed generation if known; otherwise keep an explicit generation ONLY
  // for non-married-in people; married-in spouses without a known spouse generation become null.
  const result = new Map<string, number | null>();
  for (const p of payload.persons) {
    const computed = gen.get(p.sourceId);
    if (typeof computed === 'number') {
      result.set(p.sourceId, computed);
    } else if (!hasParents(p.sourceId) && (spousesByPerson.get(p.sourceId)?.length ?? 0) > 0) {
      result.set(p.sourceId, null);
    } else {
      result.set(p.sourceId, p.generation ?? null);
    }
  }
  return result;
}
