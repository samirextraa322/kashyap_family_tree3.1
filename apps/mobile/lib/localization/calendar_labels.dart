const _calendarLabelsNe = <String, String>{
  'required': 'मिति र समय छान्नुहोस्',
  'titleRequired': 'शीर्षक लेख्नुहोस्',
  'resolveCreate': 'बाँकी सिर्जना जाँच वा बन्द गर्नुहोस्',
  'createRecovered': 'पहिले सुरक्षित कार्यक्रम भेटियो।',
  'createClosed': 'कार्यक्रम बनेको छैन; अब नयाँ सुरु गर्न सक्नुहुन्छ।',
  'createFailed':
      'कार्यक्रम सुरक्षित भएको पुष्टि भएन। उही कार्यक्रम पुनः प्रयास गर्न सुरक्षित थिच्नुहोस् वा पात्रोको बाँकी सिर्जना पुनः प्रयास बटन थिच्नुहोस्।',
  'audienceExpired':
      'छानिएको समूहको म्याद सकियो। फेरि समूह छान्नुहोस् वा स्पष्ट रूपमा हटाउनुहोस्।',
  'create': 'कार्यक्रम थप्नुहोस्',
  'title': 'शीर्षक',
  'eventType': 'कार्यक्रम प्रकार',
  'generalEvent': 'सामान्य कार्यक्रम',
  'communityMeeting': 'सामुदायिक बैठक',
  'description': 'विवरण',
  'location': 'स्थान',
  'detailsAudience': 'यी विवरण कार्यक्रम हेर्न पाउने सबैलाई देखिन्छन्।',
  'titleLimit': 'शीर्षक १–२५५ अक्षरको हुनुपर्छ',
  'descriptionLimit': 'विवरण १०,००० अक्षरभन्दा लामो हुन सक्दैन',
  'locationLimit': 'स्थान २५५ अक्षरभन्दा लामो हुन सक्दैन',
  'reasonLimit': 'रद्द गर्ने कारण ५–१,००० अक्षरको हुनुपर्छ',
  'editFailed': 'कार्यक्रम सुरक्षित गर्न सकिएन।',
  'reloadRequired':
      'मस्यौदा यहाँ राखिएको छ। हालको कार्यक्रम फेरि लोड गरेर समीक्षा गर्नुहोस्।',
  'closeReload': 'मस्यौदा हटाएर फेरि लोड गर्नुहोस्',
  'time': 'मिति (ई.सं.) र समय',
  'reminder': 'एक घण्टा पहिले सम्झना',
  'save': 'सुरक्षित गर्नुहोस्',
  'close': 'बन्द गर्नुहोस्',
  'edit': 'कार्यक्रम सम्पादन',
  'cancel': 'कार्यक्रम रद्द',
  'reason': 'रद्द गर्नुको कारण',
  'cancelled': 'रद्द भएको',
  'attendance': 'उपस्थिति',
  'dateNote': 'अङ्ग्रेजी (ई.सं.) मिति र नेपाल समय (UTC+05:45)।',
};

const _calendarLabelsEn = <String, String>{
  'required': 'Choose the date and time',
  'titleRequired': 'Enter a title',
  'resolveCreate': 'Recover or close pending creation',
  'createRecovered': 'The existing event was recovered.',
  'createClosed': 'No event was created; you can start again.',
  'createFailed':
      'Saving was not confirmed. Retry the same event with Save or the calendar’s retry button.',
  'audienceExpired':
      'Selected audience expired. Choose it again or explicitly clear it.',
  'create': 'Add event',
  'title': 'Title',
  'eventType': 'Event type',
  'generalEvent': 'General event',
  'communityMeeting': 'Community meeting',
  'description': 'Details',
  'location': 'Venue',
  'detailsAudience':
      'Details and venue are visible to everyone permitted to view this event.',
  'titleLimit': 'Title must contain 1–255 characters',
  'descriptionLimit': 'Details must not exceed 10,000 characters',
  'locationLimit': 'Venue must not exceed 255 characters',
  'reasonLimit': 'Cancellation reason must contain 5–1,000 characters',
  'editFailed': 'Could not save this event.',
  'reloadRequired':
      'Draft retained here. Reload and review the current event before editing again.',
  'closeReload': 'Discard draft and reload',
  'time': 'Date (AD) and time',
  'reminder': 'Reminder one hour before',
  'save': 'Save',
  'close': 'Close',
  'edit': 'Edit event',
  'cancel': 'Cancel event',
  'reason': 'Cancellation reason',
  'cancelled': 'Cancelled',
  'attendance': 'Attendance',
  'dateNote': 'English (AD) date and Nepal time (UTC+05:45).',
};

Map<String, String> calendarLabels({bool nepali = false}) =>
    nepali ? _calendarLabelsNe : _calendarLabelsEn;
