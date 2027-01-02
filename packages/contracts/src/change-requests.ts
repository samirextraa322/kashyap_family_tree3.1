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
  /** The same for everyone the sender added together on "Add my close family". */
  familySendingId?: string;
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
  canConfirm: AdditionRelativeDto[];
  /** For one with an admin: relatives who can say yes too; asking also sends them a notice. */
  canAsk?: AdditionRelativeDto[];
  /** A relative said "Not right": it waits for a family admin. Who said so is never sent. */
  saidNotRight?: boolean;
  /** The admins who can decide it now, as far as the caller may see their names. */
  admins?: { name: { ne?: string; en?: string } }[];
}

export interface AdditionRelativeDto {
  personId: string;
  name: { ne?: string; en?: string };
  /** Reminded (or first told) in the last day: the next reminder may go from this time. */
  remindAfter?: string;
}

export type AdditionConfirmStatus = 'CONFIRMED' | 'ALREADY_DONE' | 'NEEDS_ADMIN' | 'NOT_WAITING' | 'FAILED';

/** The answer for each addition of one "yes". One that could not be added never undoes the others. */
export interface ConfirmAdditionsResultDto {
  results: { id: string; status: AdditionConfirmStatus }[];
}

export const FAMILY_SENDING_LIMIT = 12;

/** One row of "Add my close family". Without `of` it is the sender's own parent, spouse or child. */
export interface FamilySendingPersonDto {
  /** Explicitly chosen recorded spouse of the first parent; never inferred. */
  secondParentPersonId?: string;
  /** The row on the page; a mistake or a possible duplicate is reported against it. */
  key: string;
  relation: 'PARENT' | 'SPOUSE' | 'CHILD';
  /** For a parent's parent: a row of this sending, a person in the tree, or one of the sender's waiting additions. */
  of?: { key?: string; personId?: string; requestId?: string };
  /** "That is them": a parent or spouse who is already in the tree. */
  existingPersonId?: string;
  /** "It is somebody else", after a possible duplicate was shown. */
  notTheSame?: boolean;
  primaryNameNepali?: string;
  primaryNameEnglish?: string;
  gender?: string;
  livingStatus?: string;
  birthDateBs?: string;
  birthYearBs?: number;
  birthDateAd?: string;
}

export interface FamilySendingDto {
  /** Made by the app and kept until an answer arrives, so sending twice adds nobody twice. */
  sendingId: string;
  people: FamilySendingPersonDto[];
}

export type FamilySendingRowStatus = 'SENT' | 'DUPLICATE' | 'ALREADY_WAITING' | 'NEEDS_PARENT';

export interface FamilySendingResultDto {
  sendingId: string;
  people: {
    key: string;
    status: FamilySendingRowStatus;
    requestId?: string;
    confirmation?: AdditionWaitsFor;
    confirmationReason?: 'REQUESTER_BIRTH_DATE_MISSING';
    /** In the tree already: a founder who is alone has nobody to wait for. */
    added?: boolean;
    /** People the sender can already see who look like this row. */
    candidates?: { personId: string; name: { ne?: string; en?: string }; birthYearBs: number | null }[];
  }[];
}

/** "Approve all" for one family sending, or with `dryRun` only whether each could be approved. */
export interface FamilyApprovalDto {
  requesterUserId: string;
  sendingId: string;
  ids: string[];
  dryRun?: boolean;
  reviewNotes?: string;
}

export interface FamilyApprovalResultDto {
  approved: boolean;
  approvable: boolean;
  requests: { id: string; approvable: boolean; reason?: string }[];
}
