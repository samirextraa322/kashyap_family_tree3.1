export const chatManagement = {
  create: 'Create private group',
  privateTitle: 'Private group title',
  title: 'Group title',
  description: 'Group description',
  search: 'Find group members',
  searchButton: 'Search members',
  selected: 'Selected members',
  info: 'Group information',
  refresh: 'Refresh group',
  save: 'Save group settings',
  add: 'Add member',
  remove: 'Remove',
  promote: 'Make admin',
  demote: 'Make member',
  transfer: 'Transfer ownership',
  close: 'Close',
  historyNote: 'New or restored private-group members see messages sent after joining.',
  transferNote: 'The owner must transfer ownership before leaving.',
} as const;

export const chatReceipts = {
  sent: 'Sent',
  delivered: 'Delivered',
  read: 'Read',
} as const;

export const chatOutboxLabels = {
  title: 'Queued messages',
  queued: 'Queued for sending',
  failed: 'Sending stopped; review or discard',
  retry: 'Retry queued message',
  discard: 'Discard queued message',
  discardNote:
    'Discard queued intent? This cannot unsend a message already received by the server.',
  storage: 'Secure message queue or session unavailable.',
} as const;
