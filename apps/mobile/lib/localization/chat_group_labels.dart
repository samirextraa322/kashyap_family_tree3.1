const _chatGroupLabelsNe = <String, String>{
  'create': 'निजी समूह बनाउनुहोस्',
  'title': 'समूह शीर्षक',
  'description': 'समूह विवरण',
  'search': 'सदस्य खोज्नुहोस्',
  'selected': 'छानिएका सदस्यहरू',
  'info': 'समूह जानकारी',
  'save': 'परिवर्तन सुरक्षित गर्नुहोस्',
  'add': 'सदस्य थप्नुहोस्',
  'remove': 'हटाउनुहोस्',
  'promote': 'व्यवस्थापक बनाउनुहोस्',
  'demote': 'सदस्य बनाउनुहोस्',
  'transfer': 'स्वामित्व हस्तान्तरण',
  'close': 'बन्द गर्नुहोस्',
  'confirm': 'पुष्टि गर्नुहोस्',
  'historyNote':
      'नयाँ वा पुनः थपिएका निजी समूह सदस्यले सदस्यता पछिका सन्देश मात्र देख्छन्।',
  'transferNote': 'समूह छाड्नुअघि मालिकले स्वामित्व अर्को सदस्यलाई दिनुपर्छ।',
};

const _chatGroupLabelsEn = <String, String>{
  'create': 'Create private group',
  'title': 'Group title',
  'description': 'Group description',
  'search': 'Find group members',
  'selected': 'Selected members',
  'info': 'Group information',
  'save': 'Save group settings',
  'add': 'Add member',
  'remove': 'Remove',
  'promote': 'Make admin',
  'demote': 'Make member',
  'transfer': 'Transfer ownership',
  'close': 'Close',
  'confirm': 'Confirm',
  'historyNote':
      'New or restored private-group members see messages sent after joining.',
  'transferNote': 'The owner must transfer ownership before leaving.',
};

Map<String, String> chatGroupLabels({bool nepali = false}) =>
    nepali ? _chatGroupLabelsNe : _chatGroupLabelsEn;

const _chatReceiptLabelsNe = <String, String>{
  'sent': 'पठाइयो',
  'delivered': 'प्राप्त भयो',
  'read': 'पढियो',
};

const _chatReceiptLabelsEn = <String, String>{
  'sent': 'Sent',
  'delivered': 'Delivered',
  'read': 'Read',
};

Map<String, String> chatReceiptLabels({bool nepali = false}) =>
    nepali ? _chatReceiptLabelsNe : _chatReceiptLabelsEn;

const _chatOutboxLabelsNe = <String, String>{
  'queued': 'पठाउन बाँकी',
  'failed': 'पठाउन सकिएन; जाँच गर्नुहोस्',
  'retry': 'पुनः प्रयास',
  'discard': 'हटाउनुहोस्',
  'confirmDiscard': 'पठाउन बाँकी सन्देश हटाउने?',
  'discardNote': 'पहिले नै सर्भरमा पुगेको सन्देश यसले हटाउँदैन।',
  'storage': 'सन्देश सुरक्षित गर्न सकिएन वा सत्र परिवर्तन भयो। फेरि प्रयास गर्नुहोस्।',
};

const _chatOutboxLabelsEn = <String, String>{
  'queued': 'Queued for sending',
  'failed': 'Sending stopped; review or discard',
  'retry': 'Retry queued message',
  'discard': 'Discard queued message',
  'confirmDiscard': 'Discard queued message?',
  'discardNote':
      'This does not remove a message already received by the server.',
  'storage': 'Queue storage or session changed; retry after checking access.',
};

Map<String, String> chatOutboxLabels({bool nepali = false}) =>
    nepali ? _chatOutboxLabelsNe : _chatOutboxLabelsEn;
