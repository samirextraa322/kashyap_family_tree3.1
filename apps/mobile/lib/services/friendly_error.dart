import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'genealogy_api_service.dart';

/// Plain-language English and Nepali messages for known server error codes.
/// Never include raw error codes or English text in Nepali strings.
const Map<String, ({String ne, String en})> _errorCodeMessages = {
  'EVENT_DAYS_INVALID': (
    ne: 'कार्यक्रमको सूचीमा केही मिलेन। नाम र मिति हेर्नुहोस्।',
    en: 'Something in the list of programs is not right. Check the names and dates.',
  ),
  'EVENT_DAY_GUEST_NOT_INVITED': (
    ne: 'छानिएका एक जना यो कार्यक्रममा बोलाइएका छैनन्।',
    en: 'Someone you chose is not invited to this event.',
  ),
  'EVENT_DAY_NOT_FOUND': (
    ne: 'यो कार्यक्रम अब सूचीमा छैन।',
    en: 'This program is not on the list any more.',
  ),
  'EVENT_DAYS_CHANGED': (
    ne: 'अरू कसैले सूची बदल्नुभयो। नयाँ सूची हेर्नुहोस्।',
    en: 'Somebody else changed the list. Look at the new one.',
  ),
  'EVENT_TEMPLATE_LIMIT': (
    ne: 'परिवारका धेरै तरिका राखिसकिए। पुरानो एउटा हटाउनुहोस्।',
    en: 'Your family has kept as many as it can. Remove an old one first.',
  ),
  'EVENT_TEMPLATE_NOT_FOUND': (
    ne: 'यो तरिका अब छैन।',
    en: 'This one is not there any more.',
  ),
  'FAMILY_CODE_ADMINS_ONLY': (ne: 'परिवारका व्यवस्थापकले मात्र कोड बाँड्न सक्नुहुन्छ।', en: 'Only family admins can share the code.'),
  'MINOR_BIRTH_DATE_LOCKED': (
    ne: 'तपाईंको मितिअनुसार तपाईं १८ वर्ष नपुगेको हुनुहुन्छ, त्यसैले यो तपाईं आफैँ बदल्न सक्नुहुन्न। मिति गलत भए आफ्नो शाखाको एडमिनलाई सच्याउन भन्नुहोस्।',
    en: 'Your date says you are under 18, so you cannot change it yourself. If it is wrong, ask your branch admin to correct it.',
  ),
  'ADDITION_DOES_NOT_FIT': (
    ne: 'यो विवरण वंशवृक्षमा पहिले नै भएको कुरासँग मिलेन। एक पटक फेरि हेर्नुहोस्।',
    en: 'This does not match what is already in the tree. Please look at it once more.',
  ),
  'ADDITION_ALREADY_WAITING': (
    ne: 'यो व्यक्ति थप्न तपाईंले पहिले नै अनुरोध गर्नुभएको छ। पुष्टि हुन बाँकी छ।',
    en: 'You already asked to add this person. It is waiting to be confirmed.',
  ),
  'SECOND_PARENT_UNAVAILABLE': (
    ne: 'अहिले दुवै अभिभावकमा जोड्न मिलेन। अर्को अभिभावक फेरि छान्नुहोस् वा पछि थप्नुहोस्।',
    en: 'It cannot be added under both parents now. Choose the other parent again, or add them later.',
  ),
  'CHILD_HAS_TWO_PARENTS': (
    ne: 'यो सन्तानको अर्कै अभिभावक लेखिएको छ। परिवारको व्यवस्थापकसँग कुरा गर्नुहोस्।',
    en: 'This child already has another parent recorded. Please ask your family admin.',
  ),
  'WAITING_PERSON_ADDED': (
    ne: 'उहाँ वंशवृक्षमा थपिइसक्नुभयो। वंशवृक्ष फेरि खोलेर त्यहीँबाट थप्नुहोस्।',
    en: 'They are in the family tree now. Open the tree again and add from there.',
  ),
  'WAITING_PERSON_CLOSED': (
    ne: 'जसमा थप्दै हुनुहुन्थ्यो, उहाँ अब पर्खाइमा हुनुहुन्न। वंशवृक्ष फेरि खोल्नुहोस्।',
    en: 'The person you are adding to is not waiting any more. Open the tree again.',
  ),
  'TOO_MANY_OPEN_ADDITIONS': (
    ne: 'धेरै अनुरोध पुष्टि हुन बाँकी छन्। केही पुष्टि भएपछि फेरि थप्नुहोस्।',
    en: 'Many of your additions are still waiting to be confirmed. Add more after some are done.',
  ),
  'ACCOUNT_UNAVAILABLE': (
    ne: 'यो खाता अहिले जोडिन सक्दैन। पछि फेरि प्रयास गर्नुहोस्।',
    en: 'This account cannot join right now. Please try again later.',
  ),
  'ADMIN_CHAT_WAITING_ONLY': (
    ne: 'व्यवस्थापकले स्थान खोज्न पर्खाइमा रहेका व्यक्तिलाई मात्र सन्देश पठाउन सक्नुहुन्छ।',
    en: 'Admins can message only while a person is waiting for a place.',
  ),
  'ADMIN_REQUIRED': (
    ne: 'यो काम परिवार वा शाखाका व्यवस्थापकले मात्र गर्न सक्नुहुन्छ।',
    en: 'Only a family or branch admin can do this.',
  ),
  'ADULT_AGE_NOT_KNOWN': (
    ne: 'यसरी जोडिनुअघि तपाईंको जन्म मिति राख्नुपर्छ।',
    en: 'Your birth date is needed before joining this way.',
  ),
  'ALREADY_ANSWERED': (
    ne: 'अर्का आफन्तले यस अनुरोधको जवाफ दिइसक्नुभएको छ।',
    en: 'Another relative already answered this request.',
  ),
  'ALREADY_IN_FAMILY': (
    ne: 'तपाईंको स्थान परिवारको वृक्षमा पहिले नै छ।',
    en: 'You already have a place in a family tree.',
  ),
  'ALREADY_UNPLACED': (
    ne: 'तपाईं पहिले नै स्थान खोज्न पर्खाइमा हुनुहुन्छ।',
    en: 'You are already waiting for a place.',
  ),
  'CANNOT_ACCEPT_OWN_INVITE': (
    ne: 'तपाईं आफैंले पठाएको निम्तो स्वीकार गर्न सक्नुहुन्न।',
    en: 'You cannot accept your own invitation.',
  ),
  'CONTENT_ALREADY_REMOVED': (
    ne: 'यो बीचमा हटाइएको वा रद्द भएको छ, त्यसैले यसलाई राख्ने निर्णय भएन।',
    en: 'This was removed or cancelled meanwhile, so it was not kept.',
  ),
  'CHAT_BLOCKED': (
    ne: 'अहिले यो कुराकानीमा सन्देश पठाउन सकिँदैन।',
    en: 'Messages cannot be sent in this chat right now.',
  ),
  'DISTANT_INVITE_EXPIRED': (
    ne: 'यो निम्तोको म्याद सकियो। नयाँ निम्तो माग्नुहोस्।',
    en: 'This invitation expired. Ask for a fresh invite.',
  ),
  'DISTANT_INVITE_UNAVAILABLE': (
    ne: 'यो निम्तो अब काम गर्दैन। आफन्तलाई नयाँ निम्तो पठाउन भन्नुहोस्।',
    en: 'This invitation does not work any more. Ask your relative for a new one.',
  ),
  'DISTANT_JOIN_NOT_FOUND': (
    ne: 'यो अनुरोध अब फेला परेन।',
    en: 'This request was not found.',
  ),
  'MEMORIAL_ALREADY_PENDING': (
    ne: 'यो व्यक्तिको लागि अर्को अनुरोध पहिले नै पर्खाइमा छ।',
    en: 'Another request for this person is already waiting.',
  ),
  'MINOR_NOT_ALLOWED': (
    ne: '१८ वर्षभन्दा कम उमेरका सदस्य नजिकको परिवारबाट मात्र जोडिन सक्नुहुन्छ।',
    en: 'People under 18 can only join through close family.',
  ),
  'MIT_FRIEND_LIMIT_REACHED': (
    ne: 'एक पटकमा बढीमा १० जना मित वा नजिकका साथी र खुला निम्ता मात्र राख्न सकिन्छ।',
    en: 'You can have at most 10 active mit or close friends and open invitations at a time.',
  ),
  'NO_ADMIN_AVAILABLE': (
    ne: 'अहिले कुराकानीका लागि परिवारका व्यवस्थापक उपलब्ध हुनुहुन्न।',
    en: 'No family admin is available to chat right now.',
  ),
  'NO_APPLICANT': (
    ne: 'यो निम्तो कसैले अझै स्वीकार गर्नुभएको छैन।',
    en: 'Nobody has accepted this invitation yet.',
  ),
  'UNDO_NOT_POSSIBLE': (
    ne: 'यो अब फिर्ता लिन मिल्दैन।',
    en: 'This can no longer be undone.',
  ),
  'NO_SECOND_CONFIRMATION_PERSON': (
    ne: 'अरू कसैले पनि पुष्टि गर्नुपर्छ। पहिले अर्को व्यवस्थापक वा नजिकको आफन्तलाई निम्तो पठाउनुहोस्।',
    en: 'Somebody else must also confirm. Invite a second admin or a closer relative first.',
  ),
  'PATH_CIRCULAR': (
    ne: 'यो बाटो पहिले नै राखिएका व्यक्तिमा फेरि फर्कियो। दोहोरिएको चरण हटाउनुहोस् वा स्थान थाहा छैन छान्नुहोस्।',
    en: 'This path goes back to someone already listed. Remove the repeated step or choose place not known yet.',
  ),
  'PATH_TOO_LONG': (
    ne: 'यो बाटो धेरै लामो भयो। बरु स्थान थाहा छैन छान्नुहोस्।',
    en: 'This path is too long. Choose place not known yet instead.',
  ),
  'PERSON_ALREADY_CLAIMED': (
    ne: 'यो व्यक्ति पहिले नै जोडिसक्नुभएको छ।',
    en: 'This person has already joined.',
  ),
  'PERSON_NOT_FOUND': (
    ne: 'यो व्यक्ति फेला परेनन्।',
    en: 'This person was not found.',
  ),
  'QR_TRIAL': (
    ne: 'तपाईं भर्खरै जोडिनुभएको हो। ७ दिनपछि वा अर्का आफन्तले चिनेको पुष्टि गरेपछि यो खुल्नेछ।',
    en: 'You joined a short time ago. This opens after 7 days, or when another relative says they know you.',
  ),
  'REQUESTER_NOT_LINKED': (
    ne: 'पहिले आफ्नो परिवारको विवरणसँग खाता जोड्नुहोस्।',
    en: 'Link your account to your family record first.',
  ),
  'SECOND_YES_NOT_ALLOWED': (
    ne: 'नजिकको आफन्त वा व्यवस्थापकले मात्र यो व्यक्तिलाई पुष्टि गर्न सक्नुहुन्छ।',
    en: 'Only a closer relative or an admin can confirm this person.',
  ),
  'SECOND_YES_SELF_NOT_ALLOWED': (
    ne: 'निम्तो पठाउने वा नयाँ आउने व्यक्ति आफैंले दोस्रो सहमति दिन सक्नुहुन्न।',
    en: 'Neither the inviter nor the newcomer can give the second yes.',
  ),
  'SIBLING_NEEDS_PARENT': (
    ne: 'पहिले उहाँका आमा वा बुबालाई एक चरणको रूपमा थप्नुहोस्, अनि उहाँलाई तिनको सन्तान बनाउनुहोस्।',
    en: 'Add their parent as a step first, then add this person as that parent’s child.',
  ),
  'UNPLACED_ALREADY_HANDLED': (
    ne: 'अर्का व्यवस्थापकले यो काम गरिसक्नुभएको छ। नयाँ विवरण हेरेर फेरि जाँच्नुहोस्।',
    en: 'Another admin just handled this person. Refresh to check.',
  ),
  'UNPLACED_INVITE_UNAVAILABLE': (
    ne: 'यो निम्तो अब काम गर्दैन। नयाँ निम्तो माग्नुहोस्।',
    en: 'This invitation does not work any more. Ask for a fresh invite.',
  ),
  'UNPLACED_LIMIT_REACHED': (
    ne: 'एक पटकमा स्थान खोज्न पर्खाइमा रहेका व्यक्ति र खुला निम्ता मिलाएर बढीमा ५ मात्र राख्न सकिन्छ।',
    en: 'You can have at most 5 waiting people and open invitations at a time.',
  ),
  'UNPLACED_NOT_FOUND': (
    ne: 'तपाईं अहिले स्थान खोज्न पर्खाइमा हुनुहुन्न।',
    en: 'You are not waiting for a place right now.',
  ),
  'USE_CLOSE_RELATIVE_INVITE': (
    ne: 'उहाँ नजिकका आफन्त हुनुहुन्छ। सामान्य निम्तो प्रयोग गर्नुहोस्।',
    en: 'This is a close relative. Use the normal invite.',
  ),
  'WAITS_FOR_EARLIER_RELATIVE': (
    ne: 'यो अनुमोदन गर्नुअघि अघिल्लो आफन्तलाई अनुमोदन गर्नुहोस्।',
    en: 'Approve the earlier relative first before approving this one.',
  ),
};

/// Turns any failure into plain words with a next step, in one language.
/// Server texts are technical and English only, so they are never shown.
String friendlyError(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  if (isConnectionProblem(error)) {
    return say('इन्टरनेट जडान भएन। जडान जाँचेर फेरि प्रयास गर्नुहोस्।',
        'No connection. Check your internet and try again.');
  }
  if (error is ApiRequestException && error.errorCode != null) {
    final mapped = _errorCodeMessages[error.errorCode];
    if (mapped != null) return nepali ? mapped.ne : mapped.en;
  }
  return switch (failureStatus(error)) {
    400 || 422 => say('यो विवरण स्वीकार भएन। जाँचेर फेरि प्रयास गर्नुहोस्।',
        'Something here was not accepted. Check it and try again.'),
    401 => say('तपाईंको साइन इन सकिएको छ। फेरि साइन इन गर्नुहोस्।',
        'Your sign-in has ended. Please sign in again.'),
    403 => say('तपाईंलाई यो गर्ने अनुमति छैन।',
        'You do not have permission to do this.'),
    404 || 410 => say('यो अब उपलब्ध छैन।', 'This is no longer available.'),
    409 => say('यो अरू कसैले परिवर्तन गरेको छ। नयाँ विवरण हेरेर फेरि प्रयास गर्नुहोस्।',
        'This was changed in the meantime. Refresh and try again.'),
    413 => say('यो फाइल धेरै ठूलो छ। सानो फाइल छान्नुहोस्।',
        'This file is too large. Choose a smaller one.'),
    415 => say('यस्तो फाइल मिल्दैन। अर्को फाइल छान्नुहोस्।',
        'This type of file does not work. Choose another one.'),
    429 => say('धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
        'Too many tries. Wait a little and try again.'),
    final status? when status >= 500 => say(
        'हाम्रो तर्फबाट समस्या भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
        'Something went wrong on our side. Try again in a little while.'),
    _ => say('यो काम पूरा भएन। फेरि प्रयास गर्नुहोस्।',
        'That did not work. Please try again.'),
  };
}

/// The request never got an answer, so nothing the person typed is at fault.
bool isConnectionProblem(Object error) =>
    error is SocketException ||
    error is http.ClientException ||
    error is TimeoutException;

/// The server's status for a failed request, when there was an answer.
int? failureStatus(Object error) {
  if (error is ApiRequestException) {
    return error.statusCode;
  }
  // Older calls put the status in brackets at the end of the message.
  final match = RegExp(r'\((\d{3})\)$').firstMatch(error.toString());
  return match == null ? null : int.parse(match[1]!);
}

/// Said when an answer or a change could not leave the phone. What was typed
/// stays on the screen.
String offlineMessage({required bool nepali}) => nepali
    ? 'तपाईं अफलाइन हुनुहुन्छ। इन्टरनेट आएपछि फेरि प्रयास गर्नुहोस्।'
    : 'You are offline. Try again when you have internet.';
