import type { FamilyJoinProfileChoice } from './families.js';
// ============================================================================
// Claim & Verification Contracts
// ============================================================================

import { ClaimStatus, DisputeStatus } from './enums.js';
import { PersonSummaryDto } from './genealogy.js';

export interface SubmitClaimDto {
  /** Optional private name/photo choice while several-family joining is enabled. */
  joinProfile?: FamilyJoinProfileChoice;
  /** Account-bound retry identity for initial claim creation. */
  creationKey?: string;
  targetPersonId: string;
  relationshipDescription: string;
  knownFamilyMembers?: string[];
  evidenceAttachments?: Array<{
    mediaAssetId: string;
    description?: string;
    documentType: 'family_photo' | 'event_invitation' | 'elder_voucher' | 'address_receipt' | 'clan_record' | 'other';
  }>;
  statementOfTruth: boolean;
}

/** Resolves one retained initial-create identity; the complete original body is required. */
export interface ResolveClaimCreationDto extends SubmitClaimDto {
  creationKey: string;
}

export type ClaimCreationResolutionDto =
  | { outcome: 'CREATED'; claimId: string }
  | { outcome: 'ABANDONED' };

export interface ClaimEvidenceAttachmentDto {
  id: string;
  mediaAssetId: string;
  mediaUrl?: string;
  documentType: string;
  description?: string;
  disputeId?: string;
  createdAt: string;
}

export type ClaimReviewBlock =
  | 'OWN_CLAIM'
  | 'CLOSE_FAMILY'
  | 'FIRST_REVIEWER'
  | 'SUPER_ADMIN_ONLY'
  | 'OTHER_BRANCH';

export interface ClaimDetailDto {
  id: string;
  targetPersonId: string;
  targetPerson: PersonSummaryDto;
  claimantUserId: string;
  claimantPhoneNumber: string;
  /** Sent only to someone allowed to review this claim. */
  claimantName?: string;
  claimantEmail?: string;
  tier1ReviewerName?: string;
  /** Why this viewer may not take the next decision; absent when they may. */
  reviewBlock?: ClaimReviewBlock;
  status: ClaimStatus;
  relationshipDescription: string;
  knownFamilyMembers?: any;
  statementOfTruth: boolean;
  tier1ReviewedBy?: string;
  tier1ReviewedAt?: string;
  tier1Decision?: string;
  tier1Notes?: string;
  tier2ReviewedBy?: string;
  tier2ReviewedAt?: string;
  tier2Decision?: string;
  tier2Notes?: string;
  correctionRequestNotes?: string;
  resubmissionCount: number;
  evidenceAttachments: ClaimEvidenceAttachmentDto[];
  version: number;
  createdAt: string;
  updatedAt: string;
}

export interface Tier1ReviewClaimDto {
  decision: 'VOUCHED' | 'REJECTED' | 'CORRECTION_REQUESTED' | 'ESCALATED';
  notes: string;
}

export interface Tier2ReviewClaimDto {
  decision: 'APPROVED' | 'REJECTED' | 'CORRECTION_REQUESTED' | 'ESCALATED';
  notes: string;
}

export interface RequestClaimCorrectionDto {
  notes: string;
}

export interface ResubmitClaimDto {
  /** Current claim version observed by the client; omitted only by legacy callers. */
  expectedVersion?: number;
  relationshipDescription?: string;
  knownFamilyMembers?: string[];
  evidenceAttachments?: Array<{
    mediaAssetId: string;
    description?: string;
    documentType: 'family_photo' | 'event_invitation' | 'elder_voucher' | 'address_receipt' | 'clan_record' | 'other';
  }>;
  statementOfTruth: boolean;
}

export interface FileClaimDisputeDto {
  reason: string;
  evidenceAttachments?: Array<{
    mediaAssetId: string;
    description?: string;
    documentType: string;
  }>;
}

export interface ClaimDisputeDetailDto {
  id: string;
  claimId: string;
  disputantUserId: string;
  disputantPhoneNumber?: string;
  reason: string;
  status: DisputeStatus;
  resolutionNotes?: string;
  resolvedByUserId?: string;
  resolvedAt?: string;
  createdAt: string;
  updatedAt: string;
}

/** Existing adjudication outcomes; RESOLVED upholds the dispute and safely unlinks the claim. */
export interface ResolveClaimDisputeDto {
  decision: 'DISMISSED' | 'RESOLVED';
  notes: string;
}

/** A member supplies a visible Person, never an opponent's private claim ID. */
export interface SubmitMemberDisputeDto extends FileClaimDisputeDto { submissionKey: string; }
/** Only the submitting account's case; opponent/reviewer identities and evidence URLs are excluded. */
export interface MemberDisputeSummaryDto {
  id: string;
  targetPersonId: string;
  reason: string;
  status: DisputeStatus;
  resolutionNotes?: string;
  createdAt: string;
  updatedAt: string;
}
export interface MemberDisputePageDto { items: MemberDisputeSummaryDto[]; nextCursor: string | null; }
export type MemberDisputeResolutionDto =
  | { outcome: 'CREATED'; dispute: MemberDisputeSummaryDto }
  | { outcome: 'ABANDONED' };
