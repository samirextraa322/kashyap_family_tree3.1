const _claimLabelsNe = <String, String>{
  'title': 'यो म हुँ',
  'description': 'यो परिवारसँग तपाईंको नाता के हो?',
  'truth': 'यो म नै हुँ र मैले लेखेको कुरा साँचो हो।',
  'submit': 'अनुरोध पठाउनुहोस्',
  'required': 'आफ्नो नाता लेख्नुहोस् र तलको कोठामा चिन्ह लगाउनुहोस्।',
  'notice':
      'पारिवारिक फोटो, निमन्त्रणा वा वंशावलीको पाना मात्र पठाउनुहोस्। नागरिकता, पासपोर्ट, बैंक वा स्वास्थ्यका कागजात नपठाउनुहोस्।',
  'noticeCheck': 'बुझेँ',
  'upload': 'फोटो छान्नुहोस्',
  'uploadFailed': 'फोटो पठाउन सकिएन। फेरि छान्नुहोस्।',
  'remove': 'हटाउनुहोस्',
  'submitted': 'तपाईंको अनुरोध पुग्यो।',
  'unconfirmed': 'अनुरोध पुग्यो कि पुगेन थाहा भएन। उही अनुरोध फेरि पठाउनुहोस्।',
  'resubmit': 'फेरि पठाउनुहोस्',
  'resubmitUnconfirmed': 'पठाइयो कि पठाइएन थाहा भएन। फेरि लोड गरेर हेर्नुहोस्।',
  'reloadBeforeCorrection': 'फेरि बदल्नुअघि नयाँ स्थिति हेर्नुहोस्।',
  'additionalEvidence': 'थप फोटो',
  'evidenceCategory': 'यो के हो?',
  'evidenceRetained': 'पहिले पठाएका फोटो सुरक्षित छन्।',
  'statusTitle': 'अनुरोधको स्थिति',
  'statusRefresh': 'फेरि लोड गर्नुहोस्',
  'statusUnavailable': 'अहिले स्थिति खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
  'correctionReview':
      'समीक्षकले केही सच्याउन भन्नुभएको छ। तल पढ्नुहोस्:',
  'otherPending': 'पहिलेको अनुरोध हेर्न प्रोफाइल अनुरोध खोल्नुहोस्।',
  'rejectedNext':
      'समीक्षाको कारण पढ्नुहोस्। सही व्यक्ति खोज्न अघिल्लो पृष्ठमा फर्कनुहोस् वा सहयोगका लागि व्यवस्थापकलाई सम्पर्क गर्नुहोस्।',
  'check': 'मेरो अनुरोध हेर्नुहोस्',
  'retry': 'फेरि पठाउनुहोस्',
  'retained': 'तपाईंले लेखेको कुरा सुरक्षित छ। फेरि पठाउनुहोस्।',
  'session': 'तपाईंको साइन इन बदलियो। यो पृष्ठ फेरि खोल्नुहोस्।',
};

const _claimLabelsEn = <String, String>{
  'title': 'This is me',
  'description': 'How are you related to this family?',
  'truth': 'This is me, and what I wrote is true.',
  'submit': 'Send request',
  'required': 'Write how you are related and tick the box below.',
  'notice':
      'Send only a family photo, an invitation or a page of a family record. Never send citizenship, passport, bank or health papers.',
  'noticeCheck': 'I understand',
  'upload': 'Choose a photo',
  'uploadFailed': 'The photo could not be sent. Please choose it again.',
  'remove': 'Remove',
  'submitted': 'Your request was sent.',
  'unconfirmed': 'We could not tell if your request arrived. Send the same request again.',
  'resubmit': 'Send again',
  'resubmitUnconfirmed': 'We could not tell if it was sent. Refresh to check.',
  'reloadBeforeCorrection': 'Refresh to see the latest status before editing again.',
  'additionalEvidence': 'Extra photo',
  'evidenceCategory': 'What is it?',
  'evidenceRetained': 'Photos you already sent are kept.',
  'statusTitle': 'Request status',
  'statusRefresh': 'Refresh',
  'statusUnavailable': 'Could not load the status. Please try again.',
  'correctionReview':
      'The reviewer asked for a small change. Please read below:',
  'otherPending': 'Open Profile requests to finish your earlier request.',
  'rejectedNext':
      'Read the review reason. Go back to search for the correct person, or contact a family admin for help.',
  'check': 'Check my request',
  'retry': 'Send again',
  'retained': 'What you wrote is kept. Please send it again.',
  'session': 'Your sign-in changed. Open this page again.',
};

Map<String, String> claimLabels({bool nepali = false}) =>
    nepali ? _claimLabelsNe : _claimLabelsEn;

const _claimStatusLabelsNe = <String, String>{
  'DRAFT': 'अधुरो',
  'PENDING_TIER1': 'जाँच बाँकी',
  'CORRECTION_REQUESTED': 'सच्याउन बाँकी',
  'RESUBMITTED': 'फेरि पठाइयो',
  'PENDING_TIER2': 'दोस्रो जाँच बाँकी',
  'ESCALATED': 'थप जाँचमा',
  'APPROVED': 'स्वीकृत',
  'REJECTED': 'अस्वीकृत',
  'DISPUTED': 'विवादमा',
  'SUPERSEDED': 'नयाँ अनुरोधले बदलियो',
  'WITHDRAWN': 'फिर्ता लिइयो',
};

const _claimStatusLabelsEn = <String, String>{
  'DRAFT': 'Draft',
  'PENDING_TIER1': 'Waiting for review',
  'CORRECTION_REQUESTED': 'Needs a change',
  'RESUBMITTED': 'Sent again',
  'PENDING_TIER2': 'Second review',
  'ESCALATED': 'With a senior reviewer',
  'APPROVED': 'Approved',
  'REJECTED': 'Not approved',
  'DISPUTED': 'Disputed',
  'SUPERSEDED': 'Replaced by a newer request',
  'WITHDRAWN': 'Withdrawn',
};

Map<String, String> claimStatusLabels({bool nepali = false}) =>
    nepali ? _claimStatusLabelsNe : _claimStatusLabelsEn;
