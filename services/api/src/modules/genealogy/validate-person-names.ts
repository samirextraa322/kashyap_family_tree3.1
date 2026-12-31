import { BadRequestException } from '@nestjs/common';

const VALID_LANGUAGES = new Set(['en', 'ne']);

/**
 * Validates person name entries before writing to `person_names` so missing or
 * invalid fields return HTTP 400 with a clear error code instead of a DB 500.
 */
export function validatePersonNames(names: unknown, required: boolean): void {
  if (names === undefined || names === null) {
    if (required) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_REQUIRED',
        message: 'At least one person name is required.',
      });
    }
    return;
  }
  if (!Array.isArray(names) || (required && names.length === 0)) {
    throw new BadRequestException({
      errorCode: 'PERSON_NAME_REQUIRED',
      message: 'At least one person name is required.',
    });
  }
  for (const entry of names) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_INVALID',
        message: 'Each person name must be an object.',
      });
    }
    const item = entry as Record<string, unknown>;
    if (typeof item.language !== 'string' || !VALID_LANGUAGES.has(item.language)) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_INVALID',
        message: 'Each person name must specify language "en" or "ne".',
      });
    }
    if (typeof item.firstName !== 'string' || !item.firstName.trim()) {
      throw new BadRequestException({
        errorCode: 'PERSON_FIRST_NAME_REQUIRED',
        message: 'First name is required for each person name.',
      });
    }
    if (item.firstName.length > 100) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_INVALID',
        message: 'First name must be 100 characters or fewer.',
      });
    }
    if (item.middleName !== undefined && item.middleName !== null) {
      if (typeof item.middleName !== 'string' || item.middleName.length > 100) {
        throw new BadRequestException({
          errorCode: 'PERSON_NAME_INVALID',
          message: 'Middle name must be 100 characters or fewer.',
        });
      }
    }
    if (typeof item.lastName !== 'string') {
      throw new BadRequestException({
        errorCode: 'PERSON_LAST_NAME_REQUIRED',
        message: 'Last name must be provided as text (use empty string for single-word names).',
      });
    }
    if (item.lastName.length > 100) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_INVALID',
        message: 'Last name must be 100 characters or fewer.',
      });
    }
    if (typeof item.fullName !== 'string' || !item.fullName.trim()) {
      throw new BadRequestException({
        errorCode: 'PERSON_FULL_NAME_REQUIRED',
        message: 'Full name is required for each person name.',
      });
    }
    if (item.fullName.length > 255) {
      throw new BadRequestException({
        errorCode: 'PERSON_NAME_INVALID',
        message: 'Full name must be 255 characters or fewer.',
      });
    }
  }
}
