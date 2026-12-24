// ============================================================================
// Genealogy Change Request Contracts
// ============================================================================

import { ChangeRequestType, ChangeRequestStatus } from './enums.js';

export interface SubmitChangeRequestDto {
  targetPersonId?: string;
  branchId?: string;
  type: ChangeRequestType;
  proposedChanges: Record<string, any>;
  reason: string;
  evidenceAssetIds?: string[];
}

export interface VisualDiffFieldDto {
  field: string;
  fieldLabelNepali: string;
  fieldLabelEnglish: string;
  oldValue: any;
  newValue: any;
  changeType: 'MODIFIED' | 'ADDED' | 'REMOVED';
}

export interface ProposedRelationshipDto {
  action: 'ADD' | 'REMOVE';
  relationship: 'PARENT' | 'CHILD' | 'SPOUSE';
  relative: { personId: string } | { proposedName?: string };
}

export interface VisualDiffDto {
  fields: VisualDiffFieldDto[];
  graphImpact?: {
    affectedParents?: string[];
    affectedSpouses?: string[];
    affectedChildren?: string[];
    generationShift?: number;
    proposedRelationship?: ProposedRelationshipDto;
    relationshipPreview?: { before: boolean; after: boolean };
  };
}

export interface ChangeRequestDetailDto {
  /** The requester's waiting addition: who can finish it. */
  confirmation?: 'RELATIVE' | 'ADMIN';
  /** Why an admin has it, when only the requester can fix that. */
  confirmationReason?: 'REQUESTER_BIRTH_DATE_MISSING';
  /** Set when a person they can already see looks like the one being added. */
  similarPersonExists?: boolean;
  id: string;
  type: ChangeRequestType;
  status: ChangeRequestStatus;
  targetPersonId?: string;
  branchId?: string | null;
  requesterUserId: string;
  baseVersion: number;
  version: number;
  proposedChanges: Record<string, any>;
  currentSnapshot?: Record<string, any>;
  visualDiff?: VisualDiffDto;
  reason: string;
  correctionNotes?: string;
  resubmissionCount: number;
  reviewNotes?: string;
  reviewedByUserId?: string;
  reviewedAt?: string;
  createdAt: string;
  updatedAt: string;
}

export interface ReviewChangeRequestDto {
  status: ChangeRequestStatus.APPROVED | ChangeRequestStatus.REJECTED;
  reviewNotes: string;
}

export interface ResubmitChangeRequestDto {
  proposedChanges: Record<string, any>;
  reason?: string;
}
