const _policyLabelsNe = <String, String>{
  'title': 'नियम र गोपनीयता',
  'unavailable': 'नियम खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
  'unconfirmed': 'सेभ भयो कि भएन थाहा भएन। फेरि प्रयास गर्नुहोस्।',
  'reload': 'पुनः लोड',
  'noApprovedPolicy': 'अहिले पढ्नुपर्ने कुनै नियम छैन।',
  'select': 'मैले पढेँ र स्वीकार गर्छु',
  'confirm': 'स्वीकार गर्नुहोस्',
  'acknowledged': 'स्वीकार गरिएको',
  'sessionChanged': 'तपाईंको साइन इन बदलियो',
};

const _policyLabelsEn = <String, String>{
  'title': 'Rules and privacy',
  'unavailable': 'The rules could not be opened. Please try again.',
  'unconfirmed': 'We could not tell if that was saved. Please try again.',
  'reload': 'Refresh',
  'noApprovedPolicy': 'There is nothing to read right now.',
  'select': 'I have read this and I agree',
  'confirm': 'Agree',
  'acknowledged': 'Agreed',
  'sessionChanged': 'Your sign-in changed. Open this page again.',
};

Map<String, String> policyLabels({bool nepali = false}) =>
    nepali ? _policyLabelsNe : _policyLabelsEn;
