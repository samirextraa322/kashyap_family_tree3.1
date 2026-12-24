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
  'remove': 'सूचीबाट हटाउनुहोस्',
  'submitted': 'दाबी दर्ता भएको छ',
  'unconfirmed': 'अनुरोध पुग्यो कि पुगेन थाहा भएन। उही अनुरोध फेरि पठाउनुहोस्।',
  'resubmit': 'सुधार पुनः पेश गर्नुहोस्',
  'resubmitUnconfirmed': 'सुधार पुष्टि भएन। स्थिति पुनः लोड गर्नुहोस्',
  'reloadBeforeCorrection': 'फेरि परिवर्तन गर्नुअघि वर्तमान स्थिति लोड गर्नुहोस्',
  'additionalEvidence': 'थप प्रमाण',
  'evidenceCategory': 'यो के हो?',
  'evidenceRetained': 'पहिले पठाएका प्रमाण सुरक्षित रहन्छन्',
  'statusTitle': 'दाबीको वर्तमान स्थिति',
  'statusRefresh': 'स्थिति पुनः लोड',
  'statusUnavailable': 'दाबी स्थिति उपलब्ध भएन। पुनः प्रयास गर्नुहोस्',
  'correctionReview':
      'समीक्षकले सच्याउन अनुरोध गरेका छन्। तलको निर्देशन पढ्नुहोस्',
  'otherPending': 'पहिलेको दाबी समाधान गर्न मेरा दाबी खोल्नुहोस्',
  'rejectedNext':
      'समीक्षाको कारण पढ्नुहोस्। सही व्यक्ति खोज्न अघिल्लो पृष्ठमा फर्कनुहोस् वा सहयोगका लागि प्रशासकलाई सम्पर्क गर्नुहोस्।',
  'check': 'मेरो अनुरोध हेर्नुहोस्',
  'retry': 'फेरि पठाउनुहोस्',
  'retained': 'मूल विवरण राखिएको छ',
  'session': 'तपाईंको साइन इन बदलियो। दाबी फेरि खोल्नुहोस्',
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
  'remove': 'Remove from this submission',
  'submitted': 'Claim recorded; check current review status',
  'unconfirmed': 'We could not tell if your request arrived. Send the same request again.',
  'resubmit': 'Resubmit correction',
  'resubmitUnconfirmed': 'That may not have been sent. Refresh to check',
  'reloadBeforeCorrection': 'Refresh before sending another correction',
  'additionalEvidence': 'Additional evidence',
  'evidenceCategory': 'What is it?',
  'evidenceRetained': 'Previously submitted evidence is retained',
  'statusTitle': 'Current claim status',
  'statusRefresh': 'Refresh',
  'statusUnavailable': 'Claim status unavailable; retry',
  'correctionReview':
      'The reviewer requested corrections; read the instructions below',
  'otherPending': 'Open My claims to resolve the previous submission',
  'rejectedNext':
      'Read the review reason. Go back to search for the correct person, or contact an administrator for help.',
  'check': 'See my request',
  'retry': 'Send again',
  'retained': 'Original draft retained; retry the same submission',
  'session': 'Your sign-in changed. Open this page again.',
};

Map<String, String> claimLabels({bool nepali = false}) =>
    nepali ? _claimLabelsNe : _claimLabelsEn;

const _claimStatusLabelsNe = <String, String>{
  'DRAFT': 'मस्यौदा',
  'PENDING_TIER1': 'पहिलो समीक्षा बाँकी',
  'CORRECTION_REQUESTED': 'सुधार अनुरोध गरिएको',
  'RESUBMITTED': 'पुनः पेश गरिएको',
  'PENDING_TIER2': 'दोस्रो समीक्षा बाँकी',
  'ESCALATED': 'माथिल्लो समीक्षामा',
  'APPROVED': 'स्वीकृत',
  'REJECTED': 'अस्वीकृत',
  'DISPUTED': 'विवादमा',
  'SUPERSEDED': 'प्रतिस्थापित',
  'WITHDRAWN': 'फिर्ता लिइएको',
};

const _claimStatusLabelsEn = <String, String>{
  'DRAFT': 'Draft',
  'PENDING_TIER1': 'First review pending',
  'CORRECTION_REQUESTED': 'Corrections requested',
  'RESUBMITTED': 'Resubmitted',
  'PENDING_TIER2': 'Second review pending',
  'ESCALATED': 'Escalated for review',
  'APPROVED': 'Approved',
  'REJECTED': 'Rejected',
  'DISPUTED': 'Disputed',
  'SUPERSEDED': 'Superseded',
  'WITHDRAWN': 'Withdrawn',
};

Map<String, String> claimStatusLabels({bool nepali = false}) =>
    nepali ? _claimStatusLabelsNe : _claimStatusLabelsEn;
