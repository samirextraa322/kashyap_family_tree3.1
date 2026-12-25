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
  /** Instead of targetPersonId: one of the sender's own additions that is still waiting. */
  waitsForRequestId?: string;
  /** Optional UUID so a retry after a lost reply never creates a second request. */
  clientRequestId?: string;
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
  confirmation?: AdditionWaitsFor;
  /** The sender's own earlier addition this one hangs on. */
  waitsForRequestId?: string;
  /** Closed without a decision of its own, because of the addition it hung on. */
  closedBecause?: AdditionClosedBecause;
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

/** Who has to act next. FIRST: another addition by the same person must be added before this one is asked. */
export type AdditionWaitsFor = 'RELATIVE' | 'ADMIN' | 'FIRST';
export type AdditionClosedBecause = 'FIRST_REFUSED' | 'FIRST_TAKEN_BACK' | 'NOT_POSSIBLE';

/** One of the caller's own additions that is not in the tree yet. Nobody else is ever sent this. */
export interface MyWaitingAdditionDto {
  id: string;
  type: 'ADD_PARENT' | 'ADD_CHILD' | 'ADD_SPOUSE';
  /** Whom they are added to: a person in the tree, or another waiting addition. */
  personId: string | null;
  waitsForRequestId: string | null;
  name: { ne?: string; en?: string };
  gender: string;
  livingStatus: string;
  waitingFor: AdditionWaitsFor;
  /** Relatives who can confirm it, closest first; only those the caller may see. */
  canConfirm: { personId: string; name: { ne?: string; en?: string } }[];
}

export type AdditionConfirmStatus = 'CONFIRMED' | 'ALREADY_DONE' | 'NEEDS_ADMIN' | 'NOT_WAITING' | 'FAILED';

/** The answer for each addition of one "yes". One that could not be added never undoes the others. */
export interface ConfirmAdditionsResultDto {
  results: { id: string; status: AdditionConfirmStatus }[];
}
