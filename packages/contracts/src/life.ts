/** R1-8 / LIFE-01: upcoming family birthdays visible to the signed-in member (AD dates only). */
export interface UpcomingBirthdayDto {
  personId: string;
  /** Gregorian celebration date, YYYY-MM-DD (28 Feb for a 29 Feb birth in a non-leap year). */
  date: string;
  daysAway: number;
  /** Primary display name when the member may see the profile; null otherwise. */
  displayName: string | null;
  /** The name in each language, so the app can show the one the member reads; null when not recorded. */
  displayNameNepali: string | null;
  displayNameEnglish: string | null;
  /** Version of the Person's photo, only when this member may see it. */
  photoVersion?: string;
  /** False when a message could not reach them (no account, or under 18). */
  canMessage?: boolean;
}

export interface UpcomingBirthdaysDto {
  /** False while BIRTHDAY_NOTIFICATIONS_ENABLED is off; items is then empty. */
  enabled: boolean;
  items: UpcomingBirthdayDto[];
}
