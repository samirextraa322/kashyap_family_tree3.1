/**
 * Before migration 126 everybody without a gotra was recorded as कश्यप. Such a value counts as recorded, but nobody
 * ever said it, so it opens nothing until an admin has confirmed it. True, false, or null when there is no gotra.
 */
export const gotraConfirmedSql = (person: string) => `(btrim(${person}.gotra) <> '' AND (${person}.gotra_checked_at IS NOT NULL
  OR ${person}.gotra <> 'कश्यप' OR ${person}.created_at >= (SELECT applied_at FROM schema_migrations WHERE version = '126')))`;
