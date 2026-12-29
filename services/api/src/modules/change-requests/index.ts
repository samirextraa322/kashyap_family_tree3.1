/** Public surface of the change-requests module. */
export { applyAddition, finalizeApproval } from './apply-addition';
export type { AdditionChanges } from './apply-addition';
export type { ChangeRequestRecord } from './change-requests.service';
export { FamilyAddService } from './family-add.service';
export { confirmationCandidatesSql, confirmationBranchCandidatesSql } from './confirmation-sql';
export { confirmationFeedSql } from './confirmation-feed-sql';
