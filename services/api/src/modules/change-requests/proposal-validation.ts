import { BadRequestException } from '@nestjs/common';
import { isUuid } from '../../common/validation/request-fields';
import { ChangeRequestType, Gender, LivingStatus } from '@kashyap/contracts';
import { assertLifeDates, isBsOnlyDate } from '../genealogy';

export const ADD_RELATIVE_TYPES = [
  'ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE', 'ADD_PARENT_LINK', 'ADD_SPOUSE_LINK',
] as const;

export function isAddRelativeType(type: unknown): boolean {
  return (ADD_RELATIVE_TYPES as readonly string[]).includes(type as string);
}

/** Keys that point at a person who is already in the tree. */
export const EXISTING_RELATIVE_KEYS = [
  'childPersonId', 'parentPersonId', 'parentId', 'spousePersonId', 'spouseId',
] as const;

/** Column widths, so an over-long value is a plain 400 and not a failed write at approval. */
export const PERSON_TEXT_LIMITS: Readonly<Record<string, number>> = {
  primaryNameNepali: 100,
  primaryNameEnglish: 100,
  birthPlace: 200,
  occupation: 150,
  education: 150,
  biography: 5000,
  currentAddress: 255,
  gotra: 100,
};

function fail(message: string): never {
  throw new BadRequestException(message);
}

/** Shape checks for a member's proposal. Runs on submit and on resubmit, before anything is stored. */
export function validateProposal(type: unknown, targetPersonId: unknown, proposed: unknown): Record<string, unknown> {
  if (!Object.values(ChangeRequestType).includes(type as ChangeRequestType)) fail('Unknown request type');
  if (targetPersonId !== undefined && targetPersonId !== null && targetPersonId !== '' && !isUuid(targetPersonId)) {
    fail('targetPersonId must be a person ID');
  }
  if (proposed !== undefined && proposed !== null && (typeof proposed !== 'object' || Array.isArray(proposed))) {
    fail('proposedChanges must be an object');
  }
  const changes = (proposed ?? {}) as Record<string, unknown>;
  if (type === 'MEMORIAL') return changes; // validated by the memorial rules
  if (type !== 'NEW_PERSON' && !targetPersonId) fail('targetPersonId is required');

  for (const [key, limit] of Object.entries(PERSON_TEXT_LIMITS)) {
    const value = changes[key];
    if (value === undefined || value === null) continue;
    if (typeof value !== 'string') fail(`${key} must be text`);
    if (value.length > limit) fail(`${key} is too long (at most ${limit} characters)`);
  }
  // Gotra is only ever set to what somebody says it is. Taking one away is an admin's correction, not a proposal.
  if (changes.gotra !== undefined && (typeof changes.gotra !== 'string' || !changes.gotra.trim())) fail('Write the gotra');
  for (const key of [...EXISTING_RELATIVE_KEYS, 'secondaryPersonId', 'mergedPersonId', 'secondParentPersonId']) {
    if (changes[key] !== undefined && changes[key] !== null && !isUuid(changes[key])) fail(`${key} must be a person ID`);
  }
  if (changes.secondParentPersonId != null && type !== 'ADD_CHILD') fail('Other parent is only supported when adding a child');
  if (changes.gender !== undefined && changes.gender !== null && !Object.values(Gender).includes(changes.gender as Gender)) {
    fail('Unknown gender');
  }
  if (
    changes.livingStatus !== undefined && changes.livingStatus !== null &&
    !Object.values(LivingStatus).includes(changes.livingStatus as LivingStatus)
  ) {
    fail('Unknown living status');
  }
  for (const key of ['birthYearBs', 'deathYearBs']) {
    const year = changes[key];
    if (year !== undefined && year !== null && (!Number.isInteger(year) || (year as number) < 1500 || (year as number) > 2200)) {
      fail(`${key} must be a four-digit BS year`);
    }
  }
  for (const key of ['birthDateBs', 'deathDateBs']) {
    if (changes[key] !== undefined && changes[key] !== null) isBsOnlyDate(changes[key] as string, null, key);
  }
  if (changes.birthDateAd !== undefined && changes.birthDateAd !== null) {
    const day = changes.birthDateAd;
    if (typeof day !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(day) || Number.isNaN(Date.parse(day)) ||
        new Date(day).toISOString().slice(0, 10) !== day) {
      fail('birthDateAd must be a date as YYYY-MM-DD');
    }
    assertLifeDates(day, null);
  }

  if (isAddRelativeType(type) && !EXISTING_RELATIVE_KEYS.some((key) => changes[key])) {
    const named = ['primaryNameNepali', 'primaryNameEnglish'].some(
      (key) => typeof changes[key] === 'string' && (changes[key] as string).trim().length > 0,
    );
    if (!named) fail('A name is required for the person being added');
  }
  return changes;
}
