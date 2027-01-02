'use client';

/**
 * What the portal keeps in this tab for the signed-in person. It goes when that sign-in ends, however it ends.
 * Only these keys are ever touched.
 */
const STORY_DRAFT = 'culture-draft:';
const OWN_KEYS = [STORY_DRAFT, 'kashyap_calendar_pending_create'];
/** The sign-in this tab's drafts were written under, for a tab that was asleep while it ended. */
const SIGN_IN_KEY = 'kashyap_drafts_sign_in';
const GENERATION_KEY = 'kashyap_chat_outbox_generation';
const SIGNED_OUT_KEY = 'kashyap_admin_signed_out';

function keys(prefixes: string[]): string[] {
  return Array.from({ length: window.sessionStorage.length }, (_, i) => window.sessionStorage.key(i) ?? '')
    .filter((key) => prefixes.some((prefix) => key.startsWith(prefix)));
}

export function clearPortalDrafts() {
  try {
    keys(OWN_KEYS).forEach((key) => window.sessionStorage.removeItem(key));
  } catch {
    /* A blocked store holds nothing. */
  }
}

export function hasStoryDraft(): boolean {
  try {
    return keys([STORY_DRAFT]).length > 0;
  } catch {
    return false;
  }
}

/** Remembers the current sign-in as the owner of what this tab keeps. */
export function adoptDrafts() {
  try {
    window.sessionStorage.setItem(SIGN_IN_KEY, window.localStorage.getItem(GENERATION_KEY) ?? '');
  } catch {
    /* Nothing is kept without storage. */
  }
}

/** On opening a page: drafts of a sign-in that has ended since they were written are removed. */
export function dropEndedDrafts() {
  try {
    const owner = window.sessionStorage.getItem(SIGN_IN_KEY);
    if (window.localStorage.getItem(SIGNED_OUT_KEY) || (owner !== null && owner !== (window.localStorage.getItem(GENERATION_KEY) ?? ''))) {
      clearPortalDrafts();
    }
  } catch {
    return;
  }
  adoptDrafts();
}
