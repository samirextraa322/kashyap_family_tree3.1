import {
  Gender, LivingStatus, PersonDetailDto, PersonSummaryDto, PrivacyVisibility, SpouseStatus, TreeNodeDto, ParentType,
} from '@kashyap/contracts';
import type { DatabaseService } from '../../database/database.service';
import { ConnectedPerson, connectedPeople } from '../../database/repositories/family-door';

/**
 * How somebody of a connected family is shown: a short card and nothing else. No address, phone, dates, places,
 * gotra, writing or account, whatever their settings would let a relative of their own family read. Who is shown
 * at all is decided in family-door.ts.
 */
export interface ConnectedCard {
  seen: ConnectedPerson;
  card: PersonSummaryDto;
  names: PersonDetailDto['names'];
}

export async function connectedCards(db: DatabaseService, accountId: string | undefined): Promise<Map<string, ConnectedCard>> {
  const seen = await connectedPeople(db, accountId);
  if (!seen.size) return new Map();
  const ids = [...seen.keys()];
  const [people, names] = await Promise.all([
    db.query<{ id: string; gender: Gender; living_status: LivingStatus; generation: number; birth_year_bs: number | null; dob_visibility: string }>(
      'SELECT id, gender, living_status, generation, birth_year_bs, dob_visibility FROM persons WHERE id = ANY($1::uuid[])', [ids]),
    db.query<{ person_id: string; language: PersonDetailDto['names'][number]['language']; first_name: string; middle_name: string | null; last_name: string; full_name: string; is_primary: boolean }>(
      `SELECT person_id, language, first_name, middle_name, last_name, full_name, is_primary FROM person_names
        WHERE person_id = ANY($1::uuid[]) ORDER BY is_primary DESC, created_at`, [ids]),
  ]);
  return new Map(people.rows.map((p) => {
    const mine = names.rows.filter((n) => n.person_id === p.id);
    const named = (language: string) => mine.find((n) => n.language === language)?.full_name ?? mine[0]?.full_name;
    const who = seen.get(p.id)!;
    // The same choice about a birth year as inside one family (PrivacyEngineService.seesBirthYear).
    const year = p.dob_visibility !== 'PRIVATE' && (who.circle === 'CLOSE' || p.dob_visibility !== 'IMMEDIATE_FAMILY');
    return [p.id, {
      seen: who,
      card: {
        id: p.id,
        primaryNameNepali: named('ne') ?? 'अज्ञात',
        primaryNameEnglish: named('en') ?? 'Unknown',
        gender: p.gender,
        livingStatus: p.living_status,
        generation: p.generation,
        branchId: '',
        branchName: '',
        ...(year && p.birth_year_bs ? { birthYearBs: p.birth_year_bs } : {}),
        isClaimed: false,
        fromConnectedFamily: true,
      },
      names: mine.map((n) => ({
        language: n.language, firstName: n.first_name, middleName: n.middle_name ?? undefined, lastName: n.last_name,
        fullName: n.full_name, isPrimary: n.is_primary,
      })),
    }];
  }));
}

interface Link { id: string; kind: 'P' | 'S'; a: string; b: string; type: string | null }

/** The links among the shown people of one connection; none leads anywhere else. */
async function linksAmong(db: DatabaseService, cards: Map<string, ConnectedCard>, id: string): Promise<Link[]> {
  const connection = cards.get(id)!.seen.connectionId;
  const ids = [...cards.values()].filter((c) => c.seen.connectionId === connection).map((c) => c.card.id);
  return (await db.query<Link>(
    `SELECT id, 'P' AS kind, parent_id AS a, child_id AS b, parent_type AS type FROM parent_links
      WHERE parent_id = ANY($1::uuid[]) AND child_id = ANY($1::uuid[]) AND confidence = 'VERIFIED' AND parent_type IN ('BIOLOGICAL', 'ADOPTIVE')
     UNION ALL SELECT id, 'S', person_id, spouse_id, status FROM spouse_links
      WHERE person_id = ANY($1::uuid[]) AND spouse_id = ANY($1::uuid[]) AND confidence = 'VERIFIED'
        AND (status IS NULL OR status IN ('CURRENT', 'WIDOWED'))`, [ids])).rows;
}

const mates = (links: Link[], id: string) => links.filter((l) => l.kind === 'S' && (l.a === id || l.b === id));

export async function connectedDetail(db: DatabaseService, cards: Map<string, ConnectedCard>, id: string): Promise<PersonDetailDto> {
  const links = await linksAmong(db, cards, id);
  const { card, names } = cards.get(id)!;
  const parentLink = (link: Link, personId: string) =>
    ({ id: link.id, personId, parentType: link.type as ParentType, person: cards.get(personId)!.card });
  const married = new Map(mates(links, id).map((l) => [l.a === id ? l.b : l.a, l]));
  const parents = links.filter((l) => l.kind === 'P' && l.b === id).map((l) => parentLink(l, l.a));
  const parentIds = new Set(parents.map((p) => p.personId));
  const seenSiblings = new Set<string>();
  const siblings = links
    .filter((l) => l.kind === 'P' && l.b !== id && parentIds.has(l.a))
    .sort((a, b) => a.b.localeCompare(b.b) || a.id.localeCompare(b.id))
    .filter((l) => {
      if (seenSiblings.has(l.b)) return false;
      seenSiblings.add(l.b);
      return true;
    })
    .map((l) => parentLink(l, l.b));
  return {
    ...card,
    names,
    gotra: '',
    version: 0,
    isArchived: false,
    privacy: {
      phoneVisibility: PrivacyVisibility.PRIVATE, addressVisibility: PrivacyVisibility.PRIVATE, dobVisibility: PrivacyVisibility.PRIVATE,
    },
    parents,
    children: links.filter((l) => l.kind === 'P' && l.a === id).map((l) => parentLink(l, l.b)),
    siblings,
    spouses: [...married].map(([spouse, l]) => ({
      id: l.id, spousePersonId: spouse, status: (l.type ?? 'CURRENT') as SpouseStatus, person: cards.get(spouse)!.card,
    })),
  };
}

export async function connectedTree(
  db: DatabaseService, cards: Map<string, ConnectedCard>, rootId: string, up: number, down: number,
): Promise<TreeNodeDto> {
  const links = await linksAmong(db, cards, rootId);
  const drawn = new Set([rootId]);
  const fresh = (ids: string[]) => ids.filter((id) => !drawn.has(id) && !!drawn.add(id));
  const node = (id: string, parts: Partial<Pick<TreeNodeDto, 'spouses' | 'children' | 'ancestors'>> = {}): TreeNodeDto => {
    const { card } = cards.get(id)!;
    return {
      id, nameNepali: card.primaryNameNepali, nameEnglish: card.primaryNameEnglish, gender: card.gender,
      generation: card.generation, livingStatus: card.livingStatus, isClaimed: false, fromConnectedFamily: true,
      spouses: [], children: [], ancestors: [], ...parts,
      hasMoreAncestors: false, hasMoreDescendants: false, hiddenChildren: 0, hiddenAncestors: 0,
    };
  };
  const above = (id: string, steps: number): TreeNodeDto[] => steps <= 0 ? [] :
    fresh(links.filter((l) => l.kind === 'P' && l.b === id).map((l) => l.a))
      .map((parent) => node(parent, { ancestors: above(parent, steps - 1) }));
  const ancestors = above(rootId, up);
  const spousesOf = (id: string) => fresh(mates(links, id).map((l) => (l.a === id ? l.b : l.a))).map((s) => node(s));
  const spouses = spousesOf(rootId);
  const below = (id: string, steps: number): TreeNodeDto[] => steps <= 0 ? [] :
    fresh(links.filter((l) => l.kind === 'P' && l.a === id).map((l) => l.b))
      .map((child) => node(child, { spouses: spousesOf(child), children: below(child, steps - 1) }));
  return node(rootId, { ancestors, spouses, children: below(rootId, down) });
}
