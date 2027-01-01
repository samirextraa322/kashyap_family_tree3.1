import { clsx, type ClassValue } from 'clsx';
import { twMerge } from 'tailwind-merge';

export function cn(...inputs: ClassValue[]): string {
  return twMerge(clsx(inputs));
}

const ENUM_LABELS: Record<string, string> = {
  GENEALOGY_RESTORE_PERSON: 'Person brought back',
  // Roles
  SUPER_ADMIN: 'Super Admin',
  CENTRAL_ADMIN: 'Central Admin',
  BRANCH_ADMIN: 'Branch Admin',
  BRANCH_VERIFIER: 'Branch Verifier',
  REGISTERED_USER: 'Member',
  GUEST: 'Guest',
  CULTURAL_MODERATOR: 'Cultural Moderator',
  MODERATOR: 'Moderator',

  // Common statuses
  PENDING: 'Pending',
  SUBMITTED: 'Submitted',
  IN_REVIEW: 'In review',
  PENDING_REVIEW: 'Pending review',
  PENDING_APPROVAL: 'Pending approval',
  APPROVED: 'Approved',
  REJECTED: 'Rejected',
  VOUCHED: 'Vouched',
  PENDING_TIER1: 'First review',
  PENDING_TIER2: 'Final approval',
  TIER1_VERIFIED: 'First review complete',
  TIER2_APPROVED: 'Final approval',
  CORRECTION_REQUESTED: 'Correction requested',
  CORRECTION_REQUIRED: 'Correction required',
  DISPUTED: 'Disputed',
  ESCALATED: 'Escalated',
  ACTIVE: 'Active',
  INACTIVE: 'Inactive',
  ARCHIVED: 'Archived',
  SUSPENDED: 'Suspended',
  REVOKED: 'Revoked',
  EXPIRED: 'Expired',
  DRAFT: 'Draft',
  PUBLISHED: 'Published',
  HIDDEN: 'Hidden',
  REMOVED: 'Removed',
  LOCKED: 'Locked',
  OPEN: 'Open',
  CLOSED: 'Closed',
  RESOLVED: 'Resolved',
  DISMISSED: 'Dismissed',
  COMPLETE: 'Complete',
  COMPLETED: 'Completed',
  FAILED: 'Failed',
  RUNNING: 'Running',
  PAUSED: 'Paused',
  CANCELLED: 'Cancelled',
  CANCELED: 'Canceled',
  QUEUED: 'Queued',
  PROCESSING: 'Processing',
  READY: 'Ready',
  AVAILABLE: 'Available',
  UNAVAILABLE: 'Unavailable',
  UNKNOWN: 'Unknown',
  UNVERIFIED: 'Unverified',
  VERIFIED: 'Verified',
  NOT_REQUIRED: 'Not required',
  NOT_APPLICABLE: 'Not applicable',

  // Scope
  GLOBAL: 'Platform-wide',
  BRANCH: 'Assigned branches',
  FAMILY: 'Family',
  FAMILY_ONLY: 'Family only',
  PRIVATE: 'Private',
  PUBLIC: 'Public',
  PUBLIC_BRANCH: 'Branch members',

  // Person attributes
  LIVING: 'Living',
  DECEASED: 'Deceased',
  MALE: 'Male',
  FEMALE: 'Female',
  OTHER: 'Other',
  BIOLOGICAL: 'Biological',
  ADOPTIVE: 'Adoptive',
  STEP: 'Step',
  CURRENT: 'Current',
  DIVORCED: 'Divorced',
  WIDOWED: 'Widowed',

  // RSVP / actions
  GOING: 'Going',
  MAYBE: 'Maybe',
  DECLINED: 'Declined',

  // Audit / delivery / settings
  TEST_DISABLED: 'Disabled (test)',
  DISABLED: 'Disabled',
  ENABLED: 'Enabled',
  CONFIGURED: 'Configured',
  NOT_CONFIGURED: 'Not configured',
  HEALTHY: 'Healthy',
  DEGRADED: 'Degraded',
  HELD: 'Held',
  SENT: 'Sent',
  DELIVERED: 'Delivered',
  DROPPED: 'Dropped',
  SUPPRESSED: 'Suppressed',
  RETRY: 'Retry',
  VALID: 'Valid',
  INVALID: 'Invalid',

  // Record types
  USER: 'Account',
  PERSON: 'Person',
  CLAIM: 'Claim',
  CHANGE_REQUEST: 'Change request',
  EVENT: 'Event',
  POST: 'Post',
  COMMENT: 'Comment',
  REPORT: 'Report',
  MEDIA: 'Media',
  MESSAGE: 'Message',
  POLICY: 'Policy',
  PRIVACY: 'Privacy',
  TERMS: 'Terms',
};

/**
 * Formats an API enum code (e.g. "SUPER_ADMIN", "CORRECTION_REQUESTED") into
 * a readable English label. Falls back to sentence-casing the code.
 * Never alters values sent back to the API.
 */
export function formatEnumLabel(code: string | null | undefined): string {
  if (!code) return 'Unavailable';
  const normalized = code.trim().toUpperCase();
  if (ENUM_LABELS[normalized]) return ENUM_LABELS[normalized];
  const words = code
    .trim()
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .toLowerCase();
  if (!words) return 'Unavailable';
  return words.charAt(0).toUpperCase() + words.slice(1);
}

export const BS_MONTH_NAMES_EN = [
  'Baisakh',
  'Jestha',
  'Ashar',
  'Shrawan',
  'Bhadra',
  'Ashwin',
  'Kartik',
  'Mangsir',
  'Poush',
  'Magh',
  'Falgun',
  'Chaitra',
] as const;

export function formatBsMonth(month: number | null | undefined): string {
  if (!month || month < 1 || month > 12) return 'Unavailable';
  return BS_MONTH_NAMES_EN[month - 1];
}

export function formatBsDate(
  year?: number | null,
  month?: number | null,
  day?: number | null,
): string {
  if (!year) return 'Unavailable';
  const monthLabel = month && month >= 1 && month <= 12 ? ` ${BS_MONTH_NAMES_EN[month - 1]}` : '';
  const dayLabel = day && day >= 1 && day <= 32 ? ` ${day}` : '';
  return `BS ${year}${monthLabel}${dayLabel}`;
}

export function formatGeneration(generation?: number | null): string {
  if (typeof generation !== 'number' || !Number.isFinite(generation) || generation <= 0) {
    return 'Generation unavailable';
  }
  return `Generation ${generation}`;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value?: string | null): boolean {
  if (!value) return false;
  return UUID_RE.test(value.trim());
}

/**
 * Formats an ISO timestamp consistently in readable English using Nepal time (Asia/Kathmandu).
 */
export function formatDateTimeNepal(
  value?: string | number | Date | null,
  options?: { includeTime?: boolean; labelZone?: boolean },
): string {
  if (value === null || value === undefined || value === '') return 'Unavailable';
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return 'Unavailable';

  const includeTime = options?.includeTime ?? true;
  const labelZone = options?.labelZone ?? includeTime;

  try {
    const formatted = new Intl.DateTimeFormat('en-GB', {
      timeZone: 'Asia/Kathmandu',
      year: 'numeric',
      month: 'short',
      day: 'numeric',
      ...(includeTime ? { hour: '2-digit', minute: '2-digit', hour12: true } : {}),
    }).format(date);
    return labelZone ? `${formatted} (Nepal time)` : formatted;
  } catch {
    return date.toLocaleString();
  }
}

export function formatDateOnly(value?: string | number | Date | null): string {
  return formatDateTimeNepal(value, { includeTime: false, labelZone: false });
}

/**
 * Converts camelCase or snake_case technical tokens to plain English sentence case.
 */
export function formatPlainLabel(code?: string | null): string {
  if (!code) return 'Unavailable';
  const raw = code.trim();
  if (!raw) return 'Unavailable';
  if (ENUM_LABELS[raw.toUpperCase()]) return ENUM_LABELS[raw.toUpperCase()];
  const spaced = raw
    .replace(/([a-z0-9])([A-Z])/g, '$1 $2')
    .replace(/[._-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
  if (!spaced) return 'Unavailable';
  return spaced.charAt(0).toUpperCase() + spaced.slice(1);
}
