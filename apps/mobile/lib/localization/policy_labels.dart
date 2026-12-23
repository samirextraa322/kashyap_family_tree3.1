const _policyLabelsNe = <String, String>{
  'title': 'नीति र सहमति',
  'unavailable': 'नीति अनुपलब्ध छ',
  'unconfirmed': 'पुष्टि भएन',
  'reload': 'पुनः लोड',
  'noApprovedPolicy': 'स्वीकृत नीति उपलब्ध छैन',
  'select': 'मैले यो संस्करण पढेर स्वीकार गर्छु',
  'confirm': 'स्वीकार पुष्टि',
  'acknowledged': 'स्वीकार गरिएको',
  'sessionChanged': 'सत्र बदलियो',
};

const _policyLabelsEn = <String, String>{
  'title': 'Policies',
  'unavailable': 'Policies unavailable; reload to retry',
  'unconfirmed': 'Unconfirmed; retry this acknowledgement or reload',
  'reload': 'Reload policies',
  'noApprovedPolicy': 'Approved policy unavailable',
  'select': 'I have read and acknowledge this version',
  'confirm': 'Confirm acknowledgement',
  'acknowledged': 'Acknowledged',
  'sessionChanged': 'Session changed; reopen policies',
};

Map<String, String> policyLabels({bool nepali = false}) =>
    nepali ? _policyLabelsNe : _policyLabelsEn;
