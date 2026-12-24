const _myClaimLabelsNe = <String, String>{
  'title': 'प्रोफाइल अनुरोधहरू',
  'empty': 'तपाईंले अहिलेसम्म कुनै अनुरोध पठाउनुभएको छैन।',
  'pending': 'मूल दाबीको नतिजा पुष्टि हुन बाँकी छ',
  'recover': 'फेरि पठाउनुहोस्',
  'recoveryUnconfirmed': 'अनुरोध पुग्यो कि पुगेन थाहा भएन। फेरि पठाउनुहोस्।',
  'resolve': 'जाँच्नुहोस् वा बन्द गर्नुहोस्',
  'resolveExplanation':
      'अनुरोध पुगेको भए त्यसको अवस्था खुल्छ। नपुगेको भए यो प्रयास बन्द हुन्छ र नयाँ पठाउन सकिन्छ। पुगिसकेको अनुरोध मेटिँदैन।',
  'resolveConfirm': 'जाँच्नुहोस्',
  'resolveCancel': 'फर्कनुहोस्',
  'resolveUnconfirmed':
      'अहिले जाँच्न सकिएन। तपाईंको विवरण सुरक्षित छ; फेरि प्रयास गर्नुहोस्।',
  'closed': 'त्यो प्रयास बन्द भयो। अब नयाँ अनुरोध पठाउन सकिन्छ।',
  'reload': 'ताजा सूची',
  'unavailable': 'अनुरोधहरू देखाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
  'session': 'खाता बदलियो। यो पृष्ठ फेरि खोल्नुहोस्।',
  'reference': 'अनुरोध नं.',
  'limit': 'नयाँ अनुरोध पहिले',
  'older': 'पुराना अनुरोध',
  'olderPage': 'पुराना अनुरोधहरू',
};

const _myClaimLabelsEn = <String, String>{
  'title': 'Profile requests',
  'empty': 'You have not sent a request yet.',
  'pending': 'We could not check if your earlier request was sent',
  'recover': 'Send again',
  'recoveryUnconfirmed': 'We could not tell if your request arrived. Please send it again.',
  'resolve': 'Check or close it',
  'resolveExplanation':
      'If your request arrived, its status opens. If not, this attempt is closed and you can send a new one. A request that arrived is never deleted.',
  'resolveConfirm': 'Check now',
  'resolveCancel': 'Go back',
  'resolveUnconfirmed':
      'We could not check just now. Your details are kept; please try again.',
  'closed': 'That attempt is closed. You can send a new request.',
  'reload': 'Refresh list',
  'unavailable': 'Your requests could not be loaded. Please try again.',
  'session': 'Your account changed. Please open this page again.',
  'reference': 'Request no.',
  'limit': 'Newest first',
  'older': 'Older requests',
  'olderPage': 'Older requests',
};

Map<String, String> myClaimLabels({bool nepali = false}) =>
    nepali ? _myClaimLabelsNe : _myClaimLabelsEn;
