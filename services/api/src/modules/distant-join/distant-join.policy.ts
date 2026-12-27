import { BadRequestException } from '@nestjs/common';
import type { PathStepRelation, RelationPathStepDto } from '@kashyap/contracts';

export const MAX_PATH_HOPS = 8;
export const MAX_WAITING_PER_INVITER = 5;
export const MAX_MIT_FRIENDS_PER_INVITER = 10;
export const DISTANT_INVITE_DAYS = 14;
export const UNPLACED_INVITE_DAYS = 14;
export const UNKNOWN_NAME_EN = 'Name not known';
export const UNKNOWN_NAME_NE = 'नाम थाहा छैन';
export const TOKEN_PATTERN = /^[A-Za-z0-9_-]{32,64}$/;

const VALID_RELATIONS: ReadonlySet<string> = new Set(['SELF', 'PARENT', 'CHILD', 'SPOUSE', 'SIBLING']);
const VALID_GENDERS: ReadonlySet<string> = new Set(['MALE', 'FEMALE', 'OTHER', 'UNKNOWN']);
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function cleanOptionalText(value: unknown, maxLength: number): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new BadRequestException('Expected text');
  const trimmed = value.replace(/\s+/g, ' ').trim();
  if (!trimmed) return null;
  if ([...trimmed].length > maxLength) {
    throw new BadRequestException(`Keep it under ${maxLength} characters`);
  }
  return trimmed;
}

/**
 * Validates and normalises a step-by-step relation path (Part B).
 * - At most MAX_PATH_HOPS hops (so MAX_PATH_HOPS + 1 steps including SELF).
 * - No circular references (duplicate personId among existing steps).
 * - Forgotten or blank names stay null ("Name not known"), never invented.
 */
export function normalizePathSteps(raw: unknown, requireAtLeastOne = true): RelationPathStepDto[] {
  if (!Array.isArray(raw)) throw new BadRequestException('Path steps must be a list');
  if (requireAtLeastOne && raw.length === 0) throw new BadRequestException('Add at least one step');
  if (raw.length > MAX_PATH_HOPS + 1) {
    throw new BadRequestException({
      errorCode: 'PATH_TOO_LONG',
      message: `A path can have at most ${MAX_PATH_HOPS} steps. Choose "Place not known yet" instead.`,
    });
  }
  const seenPersons = new Set<string>();
  return raw.map((entry, idx) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
      throw new BadRequestException(`Invalid step at position ${idx + 1}`);
    }
    const item = entry as Record<string, unknown>;
    const relation = item.relation;
    if (typeof relation !== 'string' || !VALID_RELATIONS.has(relation)) {
      throw new BadRequestException(`Invalid relation at step ${idx + 1}`);
    }
    const rawPersonId = item.personId;
    let personId: string | null = null;
    if (rawPersonId !== undefined && rawPersonId !== null && rawPersonId !== '') {
      if (typeof rawPersonId !== 'string' || !UUID_PATTERN.test(rawPersonId)) {
        throw new BadRequestException(`Invalid person ID at step ${idx + 1}`);
      }
      personId = rawPersonId.toLowerCase();
      if (seenPersons.has(personId)) {
        throw new BadRequestException({
          errorCode: 'PATH_CIRCULAR',
          message: 'This path goes back to someone already listed. Remove the repeated step or choose "Place not known yet".',
        });
      }
      seenPersons.add(personId);
    }
    const isInTree = Boolean(item.isInTree && personId);
    const name = cleanOptionalText(item.name, 100);
    const relationLabel = cleanOptionalText(item.relationLabel, 80) ?? undefined;
    const rawGender = item.gender;
    const gender = typeof rawGender === 'string' && VALID_GENDERS.has(rawGender)
      ? (rawGender as 'MALE' | 'FEMALE' | 'OTHER' | 'UNKNOWN')
      : null;

    return {
      name,
      relation: relation as PathStepRelation,
      ...(relationLabel ? { relationLabel } : {}),
      personId,
      isInTree,
      isViewer: Boolean(item.isViewer),
      isTarget: Boolean(item.isTarget || idx === raw.length - 1),
      fillInLater: Boolean(item.fillInLater || (!isInTree && name === null)),
      gender,
    };
  });
}

/** Maps a path step relation to an existing genealogy_change_requests request_type. */
export function changeRequestTypeForStep(relation: PathStepRelation): 'ADD_PARENT' | 'ADD_CHILD' | 'ADD_SPOUSE' {
  if (relation === 'PARENT') return 'ADD_PARENT';
  if (relation === 'SPOUSE') return 'ADD_SPOUSE';
  return 'ADD_CHILD';
}
