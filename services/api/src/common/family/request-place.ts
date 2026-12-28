import { ForbiddenException } from '@nestjs/common';
import { AsyncLocalStorage } from 'async_hooks';

/** Request lifetime only. Authentication populates this from the canonical live reader. */
export interface RequestPlace {
  accountId: string;
  familyId: string;
  personId: string | null;
}
const policies = new Set<() => boolean>();
/** Registered for the lifetime of the server, including workers and socket handlers. */
export function registerFamilySqlPolicy(enabled: () => boolean): () => void {
  policies.add(enabled);
  return () => { policies.delete(enabled); };
}
export const familySqlScopeEnabled = (): boolean => [...policies].some(enabled => enabled());
const requests = new AsyncLocalStorage<{ place?: RequestPlace }>();
export const runFamilyRequest = <T>(next: () => T): T => requests.run({}, next);
export function setRequestPlace(place: RequestPlace): void {
  const request = requests.getStore();
  if (request) request.place = place;
}
export const requestPlace = (): RequestPlace | undefined => requests.getStore()?.place;

/** SQL fragments contain only server-validated UUIDs, never request text. No extra database read. */
export function selectedFamilySql(): string | undefined {
  const place = requestPlace();
  if (!place && familySqlScopeEnabled()) {
    throw new ForbiddenException({ errorCode: 'FAMILY_NOT_CHOSEN', message: 'Family SQL requires an explicit family context.' });
  }
  return place ? `'${place.familyId}'::uuid` : undefined;
}

/** Canonical account-to-person projection inside the selected family. Legacy SQL stays byte-for-byte off. */
export function accountPersonSql(account: string): string {
  const family = selectedFamilySql();
  return family
    ? `(SELECT place.person_id FROM family_memberships place WHERE place.account_id = ${account}.id AND place.family_id = ${family} AND place.status = 'ACTIVE')`
    : `${account}.person_id`;
}
