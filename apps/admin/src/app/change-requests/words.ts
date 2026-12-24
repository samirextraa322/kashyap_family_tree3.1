import { ErrorCode, VisualDiffFieldDto } from '@kashyap/contracts';
import { ApiError } from '../../lib/api-client';
import { formatEnumLabel, isUuid } from '../../lib/format';

/** Long ids mean nothing to a volunteer; the people they point at are named elsewhere on the page. */
export function showField(field: VisualDiffFieldDto): boolean {
  return ![field.oldValue, field.newValue].some((value) => typeof value === 'string' && isUuid(value));
}

export function fieldLabel(field: VisualDiffFieldDto): string {
  if (field.fieldLabelEnglish && field.fieldLabelEnglish !== field.field) return field.fieldLabelEnglish;
  return formatEnumLabel(field.field.replace(/([a-z])([A-Z])/g, '$1 $2'));
}

export function plainValue(value: unknown): string {
  if (value === null || value === undefined || value === '') return 'Empty';
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (Array.isArray(value)) return value.map(plainValue).join(', ') || 'Empty';
  if (typeof value === 'object') {
    const record = value as Record<string, unknown>;
    if (typeof record.fullName === 'string') return record.fullName;
    return Object.entries(record)
      .filter(([, v]) => !(typeof v === 'string' && isUuid(v)))
      .map(([key, v]) => `${formatEnumLabel(key.replace(/([a-z])([A-Z])/g, '$1 $2'))}: ${plainValue(v)}`)
      .join(', ') || 'Details not shown';
  }
  const text = String(value);
  return /^[A-Z][A-Z_]+$/.test(text) ? formatEnumLabel(text) : text;
}

export function reviewError(error: ApiError | undefined): string {
  if (error?.code === ErrorCode.SELF_VERIFICATION_PROHIBITED) {
    return 'You cannot decide this one: it is about you or your close family. Another administrator has to.';
  }
  if (error?.code === ErrorCode.BRANCH_MISMATCH) return 'This request belongs to a branch you do not look after.';
  if (error?.status === 409) return 'The record has changed since this was asked. Press Refresh.';
  if (error && error.status < 500) return `That did not save: ${error.message}`;
  return 'That did not save. Press Refresh and try again.';
}
