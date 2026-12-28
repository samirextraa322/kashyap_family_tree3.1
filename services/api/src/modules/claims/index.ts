/** Public surface of the claims module. */
export { assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson, undoApprovedJoin } from './person-join';
export type { ApprovedJoin, JoiningAccount, JoiningPerson } from './person-join';

export { accountPersonInFamily } from './person-join';
