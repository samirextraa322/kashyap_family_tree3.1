/**
 * Public surface of the auth module (E0-4). Other modules import auth ONLY from here:
 *   import { JwtAuthGuard, CurrentUser, AuthenticatedUser, member } from '../auth';
 * Keep this thin: request-time guards, decorators and policies. Never export services or providers.
 */
export { JwtAuthGuard } from './guards/jwt-auth.guard';
export { OptionalJwtAuthGuard } from './guards/optional-jwt-auth.guard';
export { RolesGuard } from './guards/roles.guard';
export { BranchGuard } from './guards/branch.guard';
export { BranchReviewerGuard } from './guards/branch-reviewer.guard';
export { Roles, ROLES_KEY, FamilyAdmins } from './decorators/roles.decorator';
export { CurrentUser } from './decorators/current-user.decorator';
export type { AuthenticatedUser, UserRoleAssignment } from './decorators/current-user.decorator';
export { member, globalAdmin, canModerate, branchAccess, highestRole } from './membership.policy';
export { PRIVILEGED_ROLES, PRIVILEGED_SESSION_MAX_AGE_MS, privilegedSessionExpired } from './privileged-session.policy';
export { accountsWalledFrom, hiddenIds, withoutBranchHidden } from './family-wall';
export { HALF_APPROVED_ALLOWLIST, isHalfApprovedRouteAllowed, isPureHalfApprovedAccount } from './half-approved-wall';
export { SessionIssuer } from './session-issuer';

export type { FamilyContext } from './family-context';
export { requestSignin } from './request-signin';
export type { RequestSignin } from './request-signin';
