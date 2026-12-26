/** Who runs a family changed; the persons concerned are told, in the app and on their phone. */
export const FAMILY_NOTICES: Record<string, { ne: string; en: string }> = {
  FAMILY_ADMIN_ADDED: { ne: 'तपाईं अब परिवारको व्यवस्थापक हुनुहुन्छ।', en: 'You are now an admin of your family.' },
  FAMILY_ADMIN_REMOVED: { ne: 'परिवारका व्यवस्थापकमा परिवर्तन भएको छ।', en: 'The admins of your family have changed.' },
  FAMILY_OWNER_CHANGED: { ne: 'तपाईं अब परिवारको प्रमुख हुनुहुन्छ।', en: 'You are now the owner of your family.' },
};

export const isFamilyNotice = (action: string): boolean => action in FAMILY_NOTICES;
