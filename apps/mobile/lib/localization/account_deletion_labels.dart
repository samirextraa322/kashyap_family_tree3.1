const _accountDeletionLabelsNe = <String, String>{
  'title': 'खाता हटाउने',
  'explanation':
      'खाताको पहुँच हटाइन्छ र सबै सत्र बन्द हुन्छन्। वंशवृक्ष तथा आवश्यक प्रमाण स्वीकृत नीतिअनुसार रहन सक्छन्।',
  'request': 'प्रमाणीकरण कोड माग्नुहोस्',
  'code': '६ अङ्कको कोड',
  'confirm': 'खाता हटाउने अनुरोध पुष्टि गर्छु',
  'delete': 'खाता हटाउनुहोस्',
  'unconfirmed': 'नतिजा पुष्टि भएन। आफ्नो खाता स्थिति जाँच्नुहोस्।',
  'session': 'सत्र परिवर्तन भयो। फेरि साइन इन गर्नुहोस्।',
  'done': 'खाता हटाइयो; वंशवृक्ष सुरक्षित छ।',
  'return': 'साइन इनमा फर्कनुहोस्',
};

const _accountDeletionLabelsEn = <String, String>{
  'title': 'Account deletion',
  'explanation':
      'Account access and all sessions will end. Genealogy and required evidence may remain under approved policy.',
  'request': 'Request deletion code',
  'code': 'Deletion code',
  'confirm': 'I confirm account deletion',
  'delete': 'Delete account',
  'unconfirmed':
      'Outcome unconfirmed. Check your account status before trying again.',
  'session': 'Session changed. Sign in again.',
  'done': 'Account deleted; genealogy preserved.',
  'return': 'Return to sign in',
};

Map<String, String> accountDeletionLabels({bool nepali = false}) =>
    nepali ? _accountDeletionLabelsNe : _accountDeletionLabelsEn;
