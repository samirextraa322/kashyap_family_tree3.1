/** Words shared by the story list, the editor and its phone preview. */
export const CATEGORY_LABELS: Record<string, { en: string; ne: string }> = {
  FESTIVAL: { en: 'Festival', ne: 'चाडपर्व' },
  CEREMONY: { en: 'Ceremony', ne: 'संस्कार' },
  VILLAGE_HISTORY: { en: 'Village and family history', ne: 'गाउँ र परिवारको इतिहास' },
  PROVERB: { en: 'Proverb', ne: 'उखान' },
  CHILDREN_WORDS: { en: 'Words for children', ne: 'बालबालिकाका लागि शब्द' },
  RECIPE: { en: 'Recipe', ne: 'खानेकुरा बनाउने तरिका' },
  STORY: { en: 'Story', ne: 'कथा' },
  HERITAGE: { en: 'Learn: gotra, vansha and kul', ne: 'वंश र परम्परा' },
};

/** What a family writes about itself on "Our roots" in the app. */
export const FAMILY_TOPICS: Record<string, string> = {
  KULDEVTA: 'Kuldevta',
  VILLAGE: 'Original village',
  PRAVAR: 'Pravar',
  CUSTOMS: 'Family customs',
  SURNAME: 'History of the surname',
};
/** Whom a family text is for, in plain words. */
export const familyAudience = (gotra: string | null | undefined, branch: string | null | undefined) =>
  gotra ? `For the gotra ${gotra}` : `For the branch ${branch ?? 'without a name'}`;

export const categoryLabel = (category: string) => CATEGORY_LABELS[category]?.en ?? 'Older story, no category yet';

export const NEEDS_RELIED_ON = ['FESTIVAL', 'CEREMONY'];

export const WRITER_ROLES = ['SUPER_ADMIN', 'CENTRAL_ADMIN', 'CULTURAL_HISTORIAN'];
export const ADMIN_ROLES = ['SUPER_ADMIN', 'CENTRAL_ADMIN'];
