import { accountPersonSql } from '../../common/family/request-place';
import type { PoolClient } from 'pg';
import { gotraConfirmedSql } from '../genealogy';
import { isMemberRole, standings } from './cultural-people';

/** What a family can write about itself on "Our roots". The order is the order on the page. */
export const FAMILY_TOPICS = ['KULDEVTA', 'VILLAGE', 'PRAVAR', 'CUSTOMS', 'SURNAME'] as const;
export type FamilyTopic = (typeof FAMILY_TOPICS)[number];
/** Longest text. Texts are told, not written as essays. */
export const FAMILY_TEXT_MAX = 2000;
export const TOPIC_TITLES: Record<FamilyTopic, { ne: string; en: string }> = {
  KULDEVTA: { ne: 'कुलदेवता', en: 'Kuldevta' },
  VILLAGE: { ne: 'पुर्ख्यौली थलो', en: 'Original village' },
  PRAVAR: { ne: 'प्रवर', en: 'Pravar' },
  CUSTOMS: { ne: 'हाम्रो घरको चलन', en: 'Family customs' },
  SURNAME: { ne: 'थरको इतिहास', en: 'History of the surname' },
};
export const isFamilyTopic = (value: unknown): value is FamilyTopic => FAMILY_TOPICS.includes(value as FamilyTopic);
export const familyCategory = (topic: FamilyTopic) => `FAMILY_${topic}`;

/** Where a member's own family record stands. This alone decides which family texts are theirs. */
export interface FamilyPlace {
  personId: string;
  /** A linked, active member. A linked account that is not a member yet reads no family texts. */
  member: boolean;
  branchId: string | null;
  branchNepali: string | null;
  branchEnglish: string | null;
  gotra: string | null;
  gotraConfirmed: boolean;
  generation: number | null;
}

/** Null for an account that is not in the tree. With `lock` the record cannot change before the commit. */
export async function familyPlace(client: PoolClient, userId: string, lock = false): Promise<FamilyPlace | null> {
  const me = (await standings(client, [userId])).get(userId);
  if (!me) return null;
  const row = (await client.query<Omit<FamilyPlace, 'member'>>(
    `SELECT p.id AS "personId", p.branch_id AS "branchId", b.name_nepali AS "branchNepali", b.name_english AS "branchEnglish",
            nullif(btrim(p.gotra), '') AS gotra, p.generation,
            coalesce(${gotraConfirmedSql('p')}, FALSE) AS "gotraConfirmed"
       FROM user_accounts u JOIN persons p ON p.id = ${accountPersonSql('u')} AND p.is_archived = FALSE
       LEFT JOIN branches b ON b.id = p.branch_id
      WHERE u.id = $1 ${lock ? 'FOR SHARE OF p' : ''}`, [userId])).rows[0];
  return row ? { ...row, member: me.ready && isMemberRole(me.roles) } : null;
}

export interface FamilyScope { family_branch_id: string | null; family_gotra: string | null }

/** The gotra a member shares texts under; null when it is unknown or nobody confirmed it. */
export const sharedGotra = (place: FamilyPlace) => (place.gotraConfirmed ? place.gotra : null);

export function belongsTo(place: FamilyPlace | null, scope: FamilyScope): boolean {
  if (!place?.member) return false;
  if (scope.family_branch_id) return scope.family_branch_id === place.branchId;
  const gotra = sharedGotra(place);
  return !!gotra && !!scope.family_gotra && scope.family_gotra.toLowerCase() === gotra.toLowerCase();
}
