const _accountDeletionLabelsNe = <String, String>{
  'title': 'खाता हटाउने',
  'explanation':
      'तपाईं सबै फोनबाट साइन आउट हुनुहुनेछ र यो खाता फेरि चलाउन सक्नुहुन्न। वंशवृक्षमा तपाईंको नाम रहन्छ, त्यसैले आफन्तले गुमाउँदैनन्। विगतका स्वीकृति जस्ता राख्नैपर्ने अभिलेख पनि रहन्छन्।',
  'request': 'कोड पठाउनुहोस्',
  'code': '६ अङ्कको कोड',
  'confirm': 'हो, मेरो खाता हटाउनुहोस्',
  'delete': 'खाता हटाउनुहोस्',
  'unconfirmed': 'नतिजा पुष्टि भएन। आफ्नो खाता स्थिति जाँच्नुहोस्।',
  'session': 'तपाईंको साइन इन बदलियो। फेरि साइन इन गर्नुहोस्।',
  'done': 'खाता हटाइयो; वंशवृक्ष सुरक्षित छ।',
  'return': 'साइन इनमा फर्कनुहोस्',
};

const _accountDeletionLabelsEn = <String, String>{
  'title': 'Delete my account',
  'explanation':
      'You will be signed out everywhere and cannot use this account again. Your place in the family tree stays, so your relatives do not lose it. Records we must keep, such as past approvals, also stay.',
  'request': 'Send me a code',
  'code': 'Six-digit code',
  'confirm': 'Yes, delete my account',
  'delete': 'Delete account',
  'unconfirmed':
      'Outcome unconfirmed. Check your account status before trying again.',
  'session': 'Your sign-in changed. Sign in again.',
  'done': 'Your account is deleted. The family tree is safe.',
  'return': 'Return to sign in',
};

Map<String, String> accountDeletionLabels({bool nepali = false}) =>
    nepali ? _accountDeletionLabelsNe : _accountDeletionLabelsEn;
