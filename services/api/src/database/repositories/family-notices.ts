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
  FAMILY_BRANCH_ADMIN_ADDED: { ne: 'तपाईं अब एउटा शाखाको व्यवस्थापक हुनुहुन्छ।', en: 'You now look after a branch of your family.' },
  FAMILY_BRANCH_ADMIN_REMOVED: { ne: 'शाखाका व्यवस्थापकमा परिवर्तन भएको छ।', en: 'The admins of a branch have changed.' },
  FAMILY_BRANCH_PRIVATE: { ne: 'एउटा शाखा अब निजी छ। अरू शाखाले यसका मानिस देख्दैनन्।', en: 'A branch is now private. Other branches do not see its people.' },
  FAMILY_BRANCH_OPEN: { ne: 'एउटा शाखा अब सबै परिवारका लागि खुला छ।', en: 'A branch is open to the whole family again.' },
  FAMILY_BRANCH_MOVED: { ne: 'परिवारका शाखामा फेरबदल भएको छ। ७ दिनभित्र फिर्ता गर्न सकिन्छ।', en: 'The branches of your family were changed. It can be undone for 7 days.' },
  FAMILY_BRANCH_MOVE_UNDONE: { ne: 'शाखाको फेरबदल फिर्ता गरिएको छ।', en: 'A change of branches was undone.' },
  FAMILY_BRANCH_NEEDS_ADMIN: { ne: 'एउटा शाखामा व्यवस्थापक छैन। नयाँ व्यवस्थापक चाहिएको छ।', en: 'A branch has no admin. It needs a new one.' },
  FAMILY_BRANCH_NEW_ADMIN: { ne: 'शाखामा नयाँ व्यवस्थापक तोकिएको छ।', en: 'A branch has a new admin.' },
  FAMILY_BRANCH_ADMIN_OFFERED: { ne: 'शाखा हेरचाह गर्न कसैले तयारी देखाउनुभएको छ।', en: 'Somebody has offered to look after a branch.' },
  FAMILY_CONNECTION_ENDED: { ne: 'दुई परिवारको सम्बन्ध हटाइएको छ।', en: 'A connection between two families was ended.' },
  DISTANT_SECOND_YES_NEEDED: { ne: 'टाढाको आफन्तको परिचय पुष्टि गर्न तपाईंको सहमति चाहिएको छ। कृपया हेर्नुहोस्।', en: 'A second yes is needed for a distant relative. Please look.' },
  DISTANT_SECOND_YES_ANSWERED: { ne: 'टाढाको आफन्तको अनुरोधको जवाफ आएको छ। कृपया हेर्नुहोस्।', en: 'A distant relative request was answered. Please check.' },
  UNPLACED_MEMBER_WAITING: { ne: 'एक जना सदस्य वृक्षमा स्थानको पर्खाइमा हुनुहुन्छ। कृपया हेर्नुहोस्।', en: 'Someone is waiting for a place in the family tree. Please look.' },
  UNPLACED_MEMBER_PLACED: { ne: 'वृक्षमा तपाईंको स्थान भेटिएको छ। स्वागत छ!', en: 'Your place in the family tree has been found. Welcome!' },
  FAMILY_CODE_JOIN_UNDONE: { ne: 'स्वीकृति फिर्ता लिइयो। तपाईंको अनुरोध फेरि पर्खाइमा छ।', en: 'Your approval was undone. Your request is waiting again.' },
  FAMILY_CODE_JOIN_WAITING: { ne: 'परिवारको कोडबाट कसैले जोडिन अनुरोध गर्नुभएको छ। कृपया हेर्नुहोस्।', en: 'Someone asked to join using a family code. Please check.' },
  FAMILY_CODE_JOIN_APPROVED: { ne: 'स्वागत छ! तपाईंको अनुरोध स्वीकृत भएको छ।', en: 'Welcome! Your request to join has been approved.' },
  FAMILY_CODE_JOIN_DECLINE_UNDONE: { ne: 'अस्वीकार फिर्ता लिइयो। तपाईंको अनुरोध फेरि जवाफको पर्खाइमा छ।', en: 'The refusal was undone. Your request is waiting for an answer again.' },
  FAMILY_CODE_JOIN_DECLINED: { ne: 'परिवारमा जोडिने तपाईंको अनुरोध स्वीकृत भएन।', en: 'Your request to join was not approved.' },
  FAMILY_CODE_JOIN_ENDED: { ne: 'परिवारमा जोडिने तपाईंको अनुरोध समाप्त भएको छ।', en: 'Your request to join has ended.' },
  FAMILY_CODE_JOIN_CHAT_MESSAGE: { ne: 'परिवारमा जोडिने अनुरोधबारे नयाँ सन्देश आएको छ।', en: 'There is a new message about a request to join.' },
};

export const isFamilyNotice = (action: string): boolean => action in FAMILY_NOTICES;

/** An applicant's own request ended without them getting in: the only notice of that family they may still have. */
export const OWN_RESULT_NOTICES = ['FAMILY_CODE_JOIN_DECLINED', 'FAMILY_CODE_JOIN_ENDED'];
