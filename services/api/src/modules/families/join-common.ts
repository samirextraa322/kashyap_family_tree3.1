import { HttpException, Injectable, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { FamilyJoinErrorCode, FamilyNameDto } from '@kashyap/contracts';
import { isMinor, loadAccountBirthDate, todayInNepal } from '../profile';

/** The clock of the seven days. Tests move it; nothing else about time changes. */
@Injectable()
export class JoinClock {
  now(): Date { return new Date(); }
}

export const JOIN_DAYS = 7;
export const after = (now: Date, days = JOIN_DAYS): Date => new Date(now.getTime() + days * 86_400_000);

const REFUSALS: Partial<Record<FamilyJoinErrorCode, [status: number, en: string, ne: string]>> = {
  JOIN_ADMIN_REQUIRED: [403, 'Only a family admin can do this.', 'यो काम परिवारको व्यवस्थापकले मात्र गर्न सक्नुहुन्छ।'],
  JOIN_OWNER_REQUIRED: [403, 'Only the family owner can do this.', 'यो काम परिवारको प्रमुखले मात्र गर्न सक्नुहुन्छ।'],
  MINOR_NOT_ALLOWED: [403, 'This action is available from age 18.', 'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।'],
  ADULT_AGE_NOT_KNOWN: [403, 'Your birth date is needed for this.', 'यसका लागि तपाईंको जन्म मिति चाहिन्छ।'],
  ACCOUNT_CLOSING: [409, 'This account is being deleted.', 'यो खाता हटाइँदै छ।'],
  JOIN_ANCESTOR_NOT_AVAILABLE: [409, 'This record cannot be used. Choose another one.', 'यो विवरण प्रयोग गर्न मिल्दैन। अर्को छान्नुहोस्।'],
  JOIN_CODE_UNAVAILABLE: [404, 'This code does not work. Ask for a new one.', 'यो कोड चल्दैन। नयाँ कोड माग्नुहोस्।'],
  JOIN_NOT_FOUND: [404, 'Request not found.', 'अनुरोध फेला परेन।'],
  JOIN_SAME_FAMILY: [409, 'These are already in one family.', 'यी पहिले नै एउटै परिवारमा छन्।'],
  JOIN_ALREADY: [409, 'These families are already joined, or waiting to be.', 'यी परिवार पहिले नै जोडिएका छन् वा जोडिन पर्खिरहेका छन्।'],
  JOIN_NOT_COMPARED: [409, 'Both sides have not agreed to compare.', 'दुवै पक्ष विवरण तुलना गर्न अझै सहमत हुनुभएको छैन।'],
  JOIN_NOT_YOUR_TURN: [409, 'The family that invited says yes first.', 'पहिले निम्तो पठाउने परिवारले सहमति दिनुपर्छ।'],
  JOIN_NEEDS_SECOND_PERSON: [409, 'A different person must say yes for the other family.', 'अर्को परिवारका लागि फरक व्यक्तिले सहमति दिनुपर्छ।'],
  JOIN_NOT_WAITING: [409, 'This request is not waiting any more.', 'यो अनुरोध अब पर्खाइमा छैन।'],
  JOIN_CHANGED: [409, 'Something has changed. Both families need to say yes again.', 'केही बदलिएको छ। दुवै परिवारले फेरि सहमति दिनुपर्छ।'],
  JOIN_ANCESTRY_CYCLE: [409, 'These two records cannot be the same person: somebody would become their own ancestor.', 'यी दुई विवरण एउटै व्यक्तिका हुन सक्दैनन्: कोही आफ्नै पुर्खा बन्न जान्छ।'],
  JOIN_OBJECTION_OVER: [409, 'The days to object are over.', 'आपत्ति जनाउने समय सकियो।'],
  JOIN_NOT_ACTIVE: [409, 'These families are not joined.', 'यी परिवार जोडिएका छैनन्।'],
  JOIN_SEPARATION_OVER: [409, 'It is too late to cancel.', 'रद्द गर्ने समय सकियो।'],
  JOIN_TOO_MANY: [429, 'Too many invitations today. Try again tomorrow.', 'आज धेरै पटक निम्तो पठाइयो। भोलि फेरि प्रयास गर्नुहोस्।'],
  GROUP_NOT_FOUND: [404, 'Big family not found.', 'ठूलो परिवार फेला परेन।'],
  GROUP_NAME_INVALID: [400, 'Write a name.', 'नाम लेख्नुहोस्।'],
  GROUP_PICTURE_NOT_AVAILABLE: [409, 'This picture cannot be used.', 'यो तस्बिर प्रयोग गर्न मिल्दैन।'],
  GROUP_PROPOSAL_NOT_FOUND: [404, 'Proposal not found.', 'प्रस्ताव फेला परेन।'],
  GROUP_PROPOSAL_NEEDS_OTHER_BRANCH: [409, 'The owner of another family has to agree.', 'अर्को परिवारका प्रमुखले सहमति दिनुपर्छ।'],
  GROUP_PROPOSAL_OUTDATED: [409, 'The big family has changed since. Propose it again.', 'त्यसपछि ठूलो परिवार बदलियो। फेरि प्रस्ताव गर्नुहोस्।'],
};

export const refusal = (code: FamilyJoinErrorCode) => {
  const [status, message, messageNepali] = REFUSALS[code]!;
  return new HttpException({ statusCode: status, code, errorCode: code, message, messageNepali }, status);
};
export const familyNotFound = () => new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });

/** An account that works, is not being deleted and belongs to somebody known to be an adult. */
export async function assertAdult(tx: PoolClient, accountId: string): Promise<void> {
  const account = (await tx.query<{ closing: boolean }>(
    `SELECT deletion_effective_at IS NOT NULL AS closing FROM user_accounts
      WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL FOR SHARE`, [accountId])).rows[0];
  if (!account || account.closing) throw refusal('ACCOUNT_CLOSING');
  const minor = isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal());
  if (minor === true) throw refusal('MINOR_NOT_ALLOWED');
  if (minor === null) throw refusal('ADULT_AGE_NOT_KNOWN');
}

export type PlaceRole = 'OWNER' | 'ADMIN' | 'MEMBER';

/** The caller's role in the family they are acting for; a family they are not in does not exist for them. */
export async function roleIn(tx: PoolClient, accountId: string, familyId: string): Promise<PlaceRole> {
  const found = (await tx.query<{ role: PlaceRole }>(
    `SELECT m.role FROM family_memberships m JOIN families f ON f.id = m.family_id AND f.status = 'ACTIVE'
      WHERE m.account_id = $1 AND m.family_id = $2 AND m.status = 'ACTIVE' FOR SHARE OF m`, [accountId, familyId])).rows[0];
  if (!found) throw familyNotFound();
  return found.role;
}

export async function familyNames(tx: PoolClient, familyIds: readonly string[]): Promise<Map<string, FamilyNameDto>> {
  const found = (await tx.query<{ id: string; ne: string | null; en: string | null }>(
    'SELECT id, name_nepali AS ne, name_english AS en FROM families WHERE id = ANY($1::uuid[])', [familyIds])).rows;
  return new Map(found.map((f) => [f.id, { familyId: f.id, nameNepali: f.ne, nameEnglish: f.en }]));
}
