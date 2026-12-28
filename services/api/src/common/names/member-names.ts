import { accountPersonSql } from '../family/request-place';
import type { PrivacyVisibility } from '@kashyap/contracts';
import type { MinorFacts } from '../privacy/known-minor';
import type { DatabaseService } from '../../database/database.service';
import type { PoolClient } from 'pg';

export interface MemberName {
  /** Primary name, or null when this account's name may not be shown. */
  name: string | null;
  nepali: string | null;
  english: string | null;
  /** With a `sees` rule: contact details kept to relatives may be shown to this viewer. */
  near?: boolean;
}

/** The Person behind an account, as the family rule needs it. */
export interface NamedPerson extends MinorFacts {
  id: string;
  branch_id?: string;
  claimed_user_id?: string;
  profile_visibility: PrivacyVisibility;
}
/** 'NEAR' and 'NAME' show the name; false hides it. */
export type SeesPerson = (person: NamedPerson) => 'NEAR' | 'NAME' | false;

export const HIDDEN_NAME: MemberName = { name: null, nepali: null, english: null };

/**
 * Names of members (post and comment authors, chat partners), by account id. A name is shown to fellow members only while the
 * account is active and holds a claimed, unarchived, unprotected Person whose profile is open to the community
 * (the rule group chats use, where people already share the chat). Members always see their own name.
 * With `sees` (community pages) the viewer's family circles decide instead. Everyone else is absent from the map.
 */
export async function memberNames(
  db: DatabaseService, accountIds: ReadonlyArray<string | null | undefined>, viewerId: string, client?: PoolClient, sees?: SeesPerson,
): Promise<Map<string, MemberName>> {
  const ids = [...new Set(accountIds.filter((id): id is string => !!id))];
  if (!ids.length) return new Map();
  const rows = (await db.query<{ id: string; person: NamedPerson; name: string | null; name_ne: string | null; name_en: string | null }>(
    memberNameRowsSql(), [ids, viewerId, !!sees], client)).rows;
  return new Map(rows.flatMap(row => {
    const name=memberNameFromRow(row,viewerId,sees);
    return name?[[row.id,name] as const]:[];
  }));
}

/** The `authorName*` fields of a post or comment. */
export function authorFields(names: ReadonlyMap<string, MemberName>, accountId: string | null | undefined) {
  const { name, nepali, english } = names.get(accountId ?? '') ?? HIDDEN_NAME;
  return { authorName: name, authorNameNepali: nepali, authorNameEnglish: english };
}

/** Shared single-statement projection for bounded aggregate feeds. */
export function memberNameRowsSql():string { return `SELECT u.id,
       json_build_object('id',person.id,'branch_id',person.branch_id,'claimed_user_id',person.claimed_user_id,
         'profile_visibility',person.profile_visibility,'living_status',person.living_status,'is_minor_protected',person.is_minor_protected,
         'birth_date_ad',person.birth_date_ad,'birth_date_bs',person.birth_date_bs,'birth_year_bs',person.birth_year_bs) AS person,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id AND n.language='ne' ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name_ne,
       (SELECT n.full_name FROM person_names n WHERE n.person_id=person.id AND n.language='en' ORDER BY n.is_primary DESC,n.id LIMIT 1) AS name_en
     FROM user_accounts u JOIN persons person ON person.id=${accountPersonSql('u')}
     WHERE u.id=ANY($1::uuid[]) AND u.deleted_at IS NULL AND person.is_archived=FALSE
       AND person.is_claimed=TRUE AND person.claimed_user_id=u.id
       AND (u.id=$2 OR (u.is_active=TRUE AND u.is_suspended=FALSE AND person.is_minor_protected=FALSE
         AND ($3 OR person.profile_visibility IN ('PUBLIC','VERIFIED_COMMUNITY','RELATIVES'))))`; }
export interface MemberNameRow {id:string;person:NamedPerson;name:string|null;name_ne:string|null;name_en:string|null}
export function memberNameFromRow(row:MemberNameRow,viewerId:string,sees?:SeesPerson):MemberName|undefined {
  const seen=!sees?'NAME':row.id===viewerId?'NEAR':sees(row.person);
  if(!seen)return undefined;
  return {name:row.name,nepali:row.name_ne,english:row.name_en,...(sees?{near:seen==='NEAR'}:{})};
}
