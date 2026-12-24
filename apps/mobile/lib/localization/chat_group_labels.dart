const _chatGroupLabelsNe = <String, String>{
  'create': 'नयाँ समूह बनाउनुहोस्',
  'title': 'समूहको नाम',
  'description': 'समूहको विवरण',
  'search': 'नामबाट खोज्नुहोस्',
  'selected': 'छानिएका सदस्यहरू',
  'info': 'समूह जानकारी',
  'save': 'सुरक्षित गर्नुहोस्',
  'add': 'सदस्य थप्नुहोस्',
  'remove': 'हटाउनुहोस्',
  'promote': 'व्यवस्थापक बनाउनुहोस्',
  'demote': 'सदस्य बनाउनुहोस्',
  'transfer': 'समूह अरूलाई जिम्मा दिनुहोस्',
  'close': 'बन्द गर्नुहोस्',
  'confirm': 'पुष्टि गर्नुहोस्',
  'historyNote':
      'नयाँ थपिएका सदस्यले थपिएपछिका सन्देश मात्र देख्छन्।',
  'transferNote': 'समूह छाड्नुअघि समूह बनाउनेले अरू सदस्यलाई जिम्मा दिनुपर्छ।',
};

const _chatGroupLabelsEn = <String, String>{
  'create': 'Create private group',
  'title': 'Group name',
  'description': 'Description',
  'search': 'Search by name',
  'selected': 'Selected members',
  'info': 'Group information',
  'save': 'Save changes',
  'add': 'Add member',
  'remove': 'Remove',
  'promote': 'Make admin',
  'demote': 'Make member',
  'transfer': 'Pass group to member',
  'close': 'Close',
  'confirm': 'Confirm',
  'historyNote':
      'New members only see messages sent after they join.',
  'transferNote': 'The owner must pass the group to someone else before leaving.',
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
  'storage': 'सन्देश सुरक्षित गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
};

const _chatOutboxLabelsEn = <String, String>{
  'queued': 'Queued for sending',
  'failed': 'Sending stopped; review or discard',
  'retry': 'Retry queued message',
  'discard': 'Discard queued message',
  'confirmDiscard': 'Discard queued message?',
  'discardNote':
      'This does not remove a message already received by the server.',
  'storage': 'The message could not be saved. Please try again.',
};

Map<String, String> chatOutboxLabels({bool nepali = false}) =>
    nepali ? _chatOutboxLabelsNe : _chatOutboxLabelsEn;
