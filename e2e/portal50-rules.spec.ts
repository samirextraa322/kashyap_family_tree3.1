import { test, expect } from '@playwright/test';
import { ALONE_EXPLANATION, BRANCH_JOIN_EXPLANATION, approvalPlacement, familyCodeEnabled, joinReviewError, requestName, requestSays } from '../apps/admin/src/lib/join-review';
import { reviewTime } from '../apps/admin/src/components/join-review/AloneDecisions';
import { ApiError } from '../apps/admin/src/lib/api-client';
import type { FamilyCodeJoinRequestDto } from '@kashyap/contracts';

const request = { kind: 'ADD_SELF', proposedName: 'Mina', relativePersonName: 'Hari', relationToRelative: 'CHILD' } as FamilyCodeJoinRequestDto;
test('PORTAL-50 capability requires an explicit true', () => {
  for (const value of [null, {}, [], { familyCodeJoin: 'true' }, { familyCodeJoin: false }]) expect(familyCodeEnabled(value)).toBe(false);
  expect(familyCodeEnabled({ familyCodeJoin: true })).toBe(true);
});
test('PORTAL-50 names and proposed relationships never fall back to contacts', () => {
  expect(requestName(request)).toBe('Mina');
  expect(requestSays(request)).toBe("I am Hari's child.");
  expect(requestName({ ...request, proposedName: null })).toBe('Name unavailable');
  expect(requestSays({ ...request, kind: 'CLAIM_EXISTING', targetPersonName: 'Mina' })).toBe('I am Mina.');
});
test('PORTAL-50 second yes uses the exact saved placement', () => {
  const firstApprovalPlacement = { decision: 'OTHER_PLACE' as const, existingPersonId: 'fictional-person' };
  expect(approvalPlacement({ ...request, firstApprovalPlacement })).toEqual(firstApprovalPlacement);
  expect(approvalPlacement(request)).toEqual({ decision: 'APPROVE' });
});
test('PORTAL-50 child, already answered and undo refusals have plain next steps', () => {
  const cases = [
    ['CHILD_REVIEW_REQUIRED', 'another eligible person'],
    ['SECOND_REVIEWER_MUST_DIFFER', 'You already said yes'],
    ['CHILD_PLACEMENT_CHANGED', 'withdraw and send a new request'],
    ['REQUEST_ALREADY_DECIDED', 'Somebody already answered'],
    ['UNDO_NOT_POSSIBLE', 'can no longer be undone'],
    ['DECISION_NOT_FOUND', 'no longer available'],
  ];
  for (const [code, text] of cases) expect(joinReviewError(new ApiError(409, code, 'raw refusal'))).toContain(text);
  expect(joinReviewError(new ApiError(409, 'CHILD_REVIEW_REQUIRED', '', undefined, { reason: 'NO_OTHER_CONFIRMING_ACCOUNT' }))).toContain('No other eligible person');
  expect(joinReviewError(new Error('secret'))).not.toContain('secret');
});
test('PORTAL-50 explanation states the seven-day window and family access accurately', () => {
  expect(ALONE_EXPLANATION).toBe('You are the only one who can confirm in this family, so your yes counts at once. You can undo it for 7 days.');
  expect(BRANCH_JOIN_EXPLANATION).toContain('nobody loses access to the family');
  expect(BRANCH_JOIN_EXPLANATION).toContain('selected admins');
});

test('PORTAL-50 undo dates show an English time and never guess a missing date', () => {
  expect(reviewTime('not-a-date')).toBe('Time unavailable');
  expect(reviewTime('2026-12-25T12:00:00Z')).toContain('25 Dec 2026');
});
