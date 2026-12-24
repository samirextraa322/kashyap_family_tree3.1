export const RELATIVE_INVITE_DAYS = 7;
export const RELATIVE_INVITE_MAX_OPEN = 10;
export const RELATIVE_INVITE_MAX_PER_DAY = 20;
export const TOKEN_PATTERN = /^[A-Za-z0-9_-]{43}$/;

/** Enough for the inviter to recognise a contact they already know, not enough to learn a new one. */
export function maskedContact(email: string | null | undefined, phone: string | null | undefined): string | null {
  const parts = /^([^@]+)@([^@]+)\.([^.@]+)$/.exec(email ?? '');
  if (parts) return `${[...parts[1]][0]}…@${[...parts[2]][0]}…${parts[3]}`;
  return phone && phone.length >= 8 ? `…${phone.slice(-2)}` : null;
}
