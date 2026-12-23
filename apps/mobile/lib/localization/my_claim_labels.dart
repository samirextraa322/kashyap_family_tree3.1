const _myClaimLabelsNe = <String, String>{
  'title': 'मेरा दाबीहरू',
  'empty': 'तपाईंका दाबीहरू छैनन्',
  'pending': 'मूल दाबीको नतिजा पुष्टि हुन बाँकी छ',
  'recover': 'मूल दाबी पुनः प्रयास',
  'recoveryUnconfirmed': 'दाबी पुष्टि भएन। मूल दाबी पुनः प्रयास गर्नुहोस्',
  'resolve': 'बाँकी दाबी जाँच / बन्द',
  'resolveExplanation':
      'दाबी दर्ता भएमा त्यसको स्थिति खोलिन्छ। दर्ता नभएमा मूल पुनः प्रयास पहिचान स्थायी रूपमा बन्द हुन्छ। दर्ता भइसकेको दाबी रद्द वा मेटिँदैन।',
  'resolveConfirm': 'जाँच गरेर पुनः प्रयास बन्द गर्नुहोस्',
  'resolveCancel': 'फर्कनुहोस्',
  'resolveUnconfirmed':
      'दाबीको समाधान पुष्टि भएन। मूल विवरण सुरक्षित छ; फेरि जाँच गर्नुहोस्',
  'closed': 'मूल पुनः प्रयास बन्द भयो। अब नयाँ दाबी पेश गर्न सकिन्छ',
  'reload': 'हालसालैका दाबीहरू',
  'unavailable': 'दाबीहरू उपलब्ध भएनन्। पुनः प्रयास गर्नुहोस्',
  'session': 'सत्र बदलियो। मेरा दाबीहरू फेरि खोल्नुहोस्',
  'reference': 'दाबी सन्दर्भ:',
  'limit': 'हालसालैका दाबीहरू पहिले, एक पृष्ठमा बढीमा १००',
  'older': 'पुराना दाबीहरू',
  'olderPage': 'पुराना दाबीहरूको पृष्ठ',
};

const _myClaimLabelsEn = <String, String>{
  'title': 'My claims',
  'empty': 'You have no claims',
  'pending': 'Original claim outcome remains unconfirmed',
  'recover': 'Retry original claim',
  'recoveryUnconfirmed': 'Claim unconfirmed; retry the original submission',
  'resolve': 'Resolve or close pending claim',
  'resolveExplanation':
      'If recorded, open its status. Otherwise permanently close the original retry identity. This does not cancel or delete a recorded claim.',
  'resolveConfirm': 'Check and close retry',
  'resolveCancel': 'Go back',
  'resolveUnconfirmed':
      'Resolution unconfirmed; original intent retained. Check again.',
  'closed': 'Original retry identity closed; you may submit a new claim',
  'reload': 'Latest claims',
  'unavailable': 'Claims unavailable; retry',
  'session': 'Session changed; reopen My claims',
  'reference': 'Claim reference:',
  'limit': 'Newest first, up to 100 per page',
  'older': 'Older claims',
  'olderPage': 'Older claims page',
};

Map<String, String> myClaimLabels({bool nepali = false}) =>
    nepali ? _myClaimLabelsNe : _myClaimLabelsEn;
