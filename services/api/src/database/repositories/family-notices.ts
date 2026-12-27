/** Who runs a family changed, or a connection between two families; the persons concerned are told, in the app and on their phone. */
export const FAMILY_NOTICES: Record<string, { ne: string; en: string }> = {
  FAMILY_ADMIN_ADDED: { ne: 'तपाईं अब परिवारको व्यवस्थापक हुनुहुन्छ।', en: 'You are now an admin of your family.' },
  FAMILY_ADMIN_REMOVED: { ne: 'परिवारका व्यवस्थापकमा परिवर्तन भएको छ।', en: 'The admins of your family have changed.' },
  FAMILY_OWNER_CHANGED: { ne: 'तपाईं अब परिवारको प्रमुख हुनुहुन्छ।', en: 'You are now the owner of your family.' },
  FAMILY_CONNECTION_ANSWERED: { ne: 'परिवार जोड्ने अनुरोधको जवाफ आयो। कसले दिनुभयो, हेर्नुहोस्।', en: 'Your ask to connect families was answered. Please check who answered.' },
  FAMILY_CONNECTION_TO_REVIEW: { ne: 'दुई परिवार जोड्ने सहमति भएको छ। कृपया हेर्नुहोस्।', en: 'A connection between two families was agreed. Please look.' },
  FAMILY_CONNECTION_DECLINED: { ne: 'परिवार जोड्ने अनुरोध स्वीकार भएन।', en: 'The ask to connect families was not accepted.' },
  FAMILY_CONNECTION_OBJECTED: { ne: 'परिवार जोड्ने कुरामा आपत्ति जनाइएको छ।', en: 'There is an objection to connecting the families.' },
  FAMILY_CONNECTION_OBJECTION_WITHDRAWN: { ne: 'परिवार जोड्ने अनुरोधमाथिको आपत्ति फिर्ता लिइएको छ।', en: 'An objection to connecting the families was taken back.' },
  FAMILY_CONNECTION_OPENED: { ne: 'दुई परिवार जोडिएका छन्।', en: 'The two families are now connected.' },
  FAMILY_CONNECTION_ENDED: { ne: 'दुई परिवारको सम्बन्ध हटाइएको छ।', en: 'A connection between two families was ended.' },
};

export const isFamilyNotice = (action: string): boolean => action in FAMILY_NOTICES;
