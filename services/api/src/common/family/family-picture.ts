/** Authenticated endpoint rechecks live source-family membership, including with the switch off. */
export function familyPictureUrl(familyId: string, assetId: string | null | undefined): string | null {
  return assetId ? `/families/${familyId}/picture?assetId=${assetId}&variant=display` : null;
}
