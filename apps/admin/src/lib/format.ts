import { clsx, type ClassValue } from 'clsx';
import { twMerge } from 'tailwind-merge';

export function cn(...inputs: ClassValue[]): string {
  return twMerge(clsx(inputs));
}

const ENUM_LABELS: Record<string, string> = {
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
  TIER1_VERIFIED: 'Tier 1 verified',
  TIER2_APPROVED: 'Tier 2 approved',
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
