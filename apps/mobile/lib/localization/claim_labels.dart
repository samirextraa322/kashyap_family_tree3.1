const _claimLabelsNe = <String, String>{
  'title': 'प्रोफाइल दाबी',
  'description': 'सम्बन्ध तथा चिनारी विवरण',
  'truth': 'सत्यताको घोषणा',
  'submit': 'दाबी पेश गर्नुहोस्',
  'required': 'सत्यताको घोषणा र सम्बन्ध विवरण अनिवार्य छन्',
  'notice':
      'सीमित पारिवारिक प्रमाण मात्र पठाउनुहोस्। नागरिकता/पासपोर्ट, वित्तीय, स्वास्थ्य वा अन्य निषेधित कागजात नपठाउनुहोस्।',
  'noticeCheck': 'मैले प्रमाणसम्बन्धी सूचना पढेको छु',
  'upload': 'प्रमाण छान्नुहोस्',
  'uploadFailed': 'प्रमाण उपलब्ध भएन',
  'remove': 'सूचीबाट हटाउनुहोस्',
  'submitted': 'दाबी दर्ता भएको छ',
  'unconfirmed': 'दाबी पुष्टि भएन। मूल दाबी पुनः प्रयास गर्नुहोस्',
  'resubmit': 'सुधार पुनः पेश गर्नुहोस्',
  'resubmitUnconfirmed': 'सुधार पुष्टि भएन। स्थिति पुनः लोड गर्नुहोस्',
  'reloadBeforeCorrection': 'फेरि परिवर्तन गर्नुअघि वर्तमान स्थिति लोड गर्नुहोस्',
  'additionalEvidence': 'थप प्रमाण',
  'evidenceCategory': 'प्रमाण प्रकार',
  'evidenceRetained': 'पहिले पठाएका प्रमाण सुरक्षित रहन्छन्',
  'statusTitle': 'दाबीको वर्तमान स्थिति',
  'statusRefresh': 'स्थिति पुनः लोड',
  'statusUnavailable': 'दाबी स्थिति उपलब्ध भएन। पुनः प्रयास गर्नुहोस्',
  'correctionReview':
      'समीक्षकले सच्याउन अनुरोध गरेका छन्। तलको निर्देशन पढ्नुहोस्',
  'otherPending': 'पहिलेको दाबी समाधान गर्न मेरा दाबी खोल्नुहोस्',
  'rejectedNext':
      'समीक्षाको कारण पढ्नुहोस्। सही व्यक्ति खोज्न अघिल्लो पृष्ठमा फर्कनुहोस् वा सहयोगका लागि प्रशासकलाई सम्पर्क गर्नुहोस्।',
  'check': 'दाबी स्थिति जाँच्नुहोस्',
  'retry': 'मूल दाबी पुनः प्रयास',
  'retained': 'मूल विवरण राखिएको छ',
  'session': 'सत्र बदलियो। दाबी फेरि खोल्नुहोस्',
};

const _claimLabelsEn = <String, String>{
  'title': 'Claim Profile',
  'description': 'Relationship Description',
  'truth': 'Statement of Truth',
  'submit': 'Submit Claim',
  'required': 'Confirm the statement and enter relationship details',
  'notice':
      'Send limited family evidence only. Do not upload citizenship/passport scans, financial, medical or other prohibited documents.',
  'noticeCheck': 'I have read the evidence notice',
  'upload': 'Choose evidence image',
  'uploadFailed': 'Evidence upload unconfirmed; choose again to retry',
  'remove': 'Remove from this submission',
  'submitted': 'Claim recorded; check current review status',
  'unconfirmed': 'Claim unconfirmed; retry the original submission',
  'resubmit': 'Resubmit correction',
  'resubmitUnconfirmed': 'Correction unconfirmed; reload status',
  'reloadBeforeCorrection': 'Reload current status before another correction',
  'additionalEvidence': 'Additional evidence',
  'evidenceCategory': 'Evidence category',
  'evidenceRetained': 'Previously submitted evidence is retained',
  'statusTitle': 'Current claim status',
  'statusRefresh': 'Reload status',
  'statusUnavailable': 'Claim status unavailable; retry',
  'correctionReview':
      'The reviewer requested corrections; read the instructions below',
  'otherPending': 'Open My claims to resolve the previous submission',
  'rejectedNext':
      'Read the review reason. Go back to search for the correct person, or contact an administrator for help.',
  'check': 'Check claim status',
  'retry': 'Retry original claim',
  'retained': 'Original draft retained; retry the same submission',
  'session': 'Session changed; reopen claim',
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
