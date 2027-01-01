import { BadRequestException, HttpException, HttpStatus } from '@nestjs/common';
import type { FamilyCodeJoinRelation } from '@kashyap/contracts';

export const FCJOIN_MAX_OPEN_PER_ACCOUNT_FAMILY = 1;
export const FCJOIN_MAX_TRIES_PER_FAMILY_30_DAYS = 3;
export const FCJOIN_TRY_WINDOW_DAYS = 30;
export const FCJOIN_MAX_WAITING_PER_FAMILY = 20;
export const FCJOIN_UNDO_WINDOW_DAYS = 7;
export const FCJOIN_REMIND_DAY3_DAYS = 3;
export const FCJOIN_REMIND_DAY7_DAYS = 7;
export const FCJOIN_MANUAL_REMIND_GAP_HOURS = 24;
export const FCJOIN_NAME_MAX_LENGTH = 120;
export const FCJOIN_NOTE_MAX_LENGTH = 300;
export const FCJOIN_REASON_MAX_LENGTH = 300;
export const FCJOIN_CHAT_MAX_LENGTH = 2000;

export const FCJOIN_ALLOWED_RELATIONS: ReadonlySet<FamilyCodeJoinRelation> = new Set([
  'CHILD',
  'PARENT',
  'SIBLING',
  'SPOUSE',
]);

export const FCJOIN_NOTICE_WAITING = 'FAMILY_CODE_JOIN_WAITING';
export const FCJOIN_NOTICE_APPROVED = 'FAMILY_CODE_JOIN_APPROVED';
export const FCJOIN_NOTICE_DECLINED = 'FAMILY_CODE_JOIN_DECLINED';
export const FCJOIN_NOTICE_DECLINE_UNDONE = 'FAMILY_CODE_JOIN_DECLINE_UNDONE';
export const FCJOIN_NOTICE_ENDED = 'FAMILY_CODE_JOIN_ENDED';
export const FCJOIN_NOTICE_CHAT_MESSAGE = 'FAMILY_CODE_JOIN_CHAT_MESSAGE';

export class FamilyCodeJoinRateLimitException extends HttpException {
  constructor(errorCode: string, readonly retryAfterSeconds: number) {
    super(
      {
        statusCode: HttpStatus.TOO_MANY_REQUESTS,
        errorCode,
        message: 'Too many attempts. Please try again later.',
      },
      HttpStatus.TOO_MANY_REQUESTS,
    );
  }
}

export function cleanRequiredName(value: unknown): string {
  if (typeof value !== 'string') {
    throw new BadRequestException({ errorCode: 'NAME_INVALID', message: 'Enter your name' });
  }
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/u.test(value)) {
    throw new BadRequestException({ errorCode: 'TEXT_INVALID', message: 'Remove control characters' });
  }
  const trimmed = value.normalize('NFC').replace(/\s+/g, ' ').trim();
  if (/[<>]|(?:https?:|www\.)/iu.test(trimmed)) {
    throw new BadRequestException({ errorCode: 'NAME_INVALID', message: 'Enter a name without links or markup' });
  }
  if (!trimmed || ![...trimmed].some((ch) => /\p{L}/u.test(ch))) {
    throw new BadRequestException({ errorCode: 'NAME_INVALID', message: 'Enter your name' });
  }
  if ([...trimmed].length > FCJOIN_NAME_MAX_LENGTH) {
    throw new BadRequestException({
      errorCode: 'NAME_TOO_LONG',
      message: `Keep your name under ${FCJOIN_NAME_MAX_LENGTH} characters`,
    });
  }
  return trimmed;
}

export function cleanOptionalText(value: unknown, maxLength: number, errorCode = 'TEXT_TOO_LONG'): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') {
    throw new BadRequestException({ errorCode: 'TEXT_INVALID', message: 'Expected text' });
  }
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/u.test(value)) {
    throw new BadRequestException({ errorCode: 'TEXT_INVALID', message: 'Remove control characters' });
  }
  const trimmed = value.normalize('NFC').replace(/\s+/g, ' ').trim();
  if (!trimmed) return null;
  if ([...trimmed].length > maxLength) {
    throw new BadRequestException({ errorCode, message: `Keep it under ${maxLength} characters` });
  }
  return trimmed;
}

export function parseRelation(value: unknown): FamilyCodeJoinRelation {
  if (typeof value !== 'string' || !FCJOIN_ALLOWED_RELATIONS.has(value as FamilyCodeJoinRelation)) {
    throw new BadRequestException({
      errorCode: 'INVALID_RELATION',
      message: 'Choose child, parent, brother or sister, or spouse',
    });
  }
  return value as FamilyCodeJoinRelation;
}

export function parseNameLanguage(value: unknown): 'ne' | 'en' {
  if (value === undefined || value === null || value === '') return 'en';
  if (value === 'ne' || value === 'en') return value;
  throw new BadRequestException({ errorCode: 'INVALID_LANGUAGE', message: 'Choose ne or en' });
}

export function firstNameOf(fullName: string | null | undefined): string | null {
  if (!fullName) return null;
  const trimmed = fullName.trim();
  if (!trimmed) return null;
  return trimmed.split(/\s+/)[0] || null;
}

export function fcJoinDirectKey(requestId: string, userA: string, userB: string): string {
  const [first, second] = [userA.toLowerCase(), userB.toLowerCase()].sort();
  return `fcjoin:${requestId.toLowerCase()}:${first}:${second}`;
}
