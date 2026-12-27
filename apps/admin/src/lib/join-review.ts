import type { FamilyCodeJoinRequestDto, FamilyCodeJoinAdminDecisionDto } from '@kashyap/contracts';
import { ApiError } from './api-client';

export const ALONE_EXPLANATION = 'You are the only one who can confirm in this family, so your yes counts at once. You can undo it for 7 days.';
export const BRANCH_JOIN_EXPLANATION = 'Two open branches become one open branch; nobody loses access to the family. The selected admins will look after the combined branch.';
export function joinReviewError(error: unknown): string {
  const code = error instanceof ApiError ? error.code : undefined;
  switch (code) {
    case 'UNDO_NOT_POSSIBLE': return 'This decision can no longer be undone. Refresh to see the latest information.';
    case 'DECISION_NOT_FOUND': return 'This decision is no longer available to you. Refresh the list.';
    case 'CHILD_REVIEW_REQUIRED': return error instanceof ApiError && error.details?.reason === 'NO_OTHER_CONFIRMING_ACCOUNT'
      ? 'A child needs another person to confirm. No other eligible person is available yet. Ask another family admin to help.'
      : 'A child needs another eligible person to confirm. Ask another family admin to review this request.';
    case 'SECOND_REVIEWER_MUST_DIFFER': return 'You already said yes. One more admin must also say yes.';
    case 'CHILD_PLACEMENT_CHANGED': return 'The place differs from the first yes. Keep the saved place, or ask them to withdraw and send a new request to change it.';
    case 'REQUEST_ALREADY_DECIDED': case 'INVALID_REQUEST_STATE': return 'Somebody already answered this request. Refresh to see their answer.';
    default: return 'We could not confirm that this saved. Refresh before trying again.';
  }
}
export function requestName(request: FamilyCodeJoinRequestDto): string {
  return request.proposedName || request.targetPersonName || 'Name unavailable';
}
export function requestSays(request: FamilyCodeJoinRequestDto): string {
  if (request.kind === 'CLAIM_EXISTING') return `I am ${request.targetPersonName || 'the person in this place'}.`;
  const relation = request.relationToRelative?.toLowerCase();
  return relation ? `I am ${request.relativePersonName || 'this relative'}'s ${relation}.` : 'Relationship unavailable';
}
export function approvalPlacement(request: FamilyCodeJoinRequestDto): FamilyCodeJoinAdminDecisionDto {
  return request.firstApprovalPlacement ?? { decision: 'APPROVE' };
}
export function familyCodeEnabled(value: unknown): boolean {
  return !!value && typeof value === 'object' && 'familyCodeJoin' in value && value.familyCodeJoin === true;
}
