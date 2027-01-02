import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/review_features.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import 'blocked_people_screen.dart';
import 'chat_screen.dart';
import 'community_screen.dart';
import 'family_events_screen.dart';
import 'member_disputes_screen.dart';
import 'my_family_screen.dart';
import 'my_requests_screen.dart';
import 'nepali_calendar_screen.dart';
import 'notification_settings_screen.dart';
import 'person_invitation_screen.dart';
import 'profile_privacy_screen.dart';
import 'settings_screen.dart';
import 'start/ask_to_be_added_screen.dart';
import 'start/waiting_screen.dart';

/// Where an answer's single "open page" button goes.
enum HelpDestination {
  askToBeAdded,
  waiting,
  personInvitation,
  myFamily,
  myRequests,
  memberDisputes,
  profilePrivacy,
  community,
  blockedPeople,
  events,
  calendar,
  settings,
  notifications,
  messages,
}

/// One plain-language help question and its short answer.
class HelpItem {
  const HelpItem({
    required this.id,
    required this.questionEn,
    required this.questionNe,
    required this.stepsEn,
    required this.stepsNe,
    this.keywordsEn = const [],
    this.keywordsNe = const [],
    this.stepsEnWithoutPush,
    this.stepsNeWithoutPush,
    this.signedOut = false,
    this.destination,
    this.buttonEn,
    this.buttonNe,
    this.requiresChatAccount = false,
  });

  final String id;
  final String questionEn;
  final String questionNe;
  final List<String> stepsEn;
  final List<String> stepsNe;
  final List<String> keywordsEn;
  final List<String> keywordsNe;

  /// Said instead by a build that cannot send alerts to the phone, so no
  /// answer names a switch that is not on the page.
  final List<String>? stepsEnWithoutPush, stepsNeWithoutPush;
  final bool signedOut;
  final HelpDestination? destination;
  final String? buttonEn;
  final String? buttonNe;
  final bool requiresChatAccount;

  String question(bool nepali) => nepali ? questionNe : questionEn;

  List<String> steps(bool nepali, {bool push = true}) =>
      (push ? null : (nepali ? stepsNeWithoutPush : stepsEnWithoutPush)) ??
      (nepali ? stepsNe : stepsEn);

  String? buttonLabel(bool nepali) => nepali ? buttonNe : buttonEn;

  bool matches(String query,
      {required bool nepali, required String groupTitle, bool push = true}) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final words = trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final haystack = [
      groupTitle,
      question(nepali),
      ...steps(nepali, push: push),
      if (buttonLabel(nepali) case final label?) label,
      ...(nepali ? keywordsNe : keywordsEn),
    ].join(' ').toLowerCase();
    return words.every(haystack.contains);
  }
}

/// A quiet section of related help questions.
class HelpGroup {
  const HelpGroup({
    required this.id,
    required this.glyph,
    required this.titleEn,
    required this.titleNe,
    required this.items,
  });

  final String id;
  final AppGlyph glyph;
  final String titleEn;
  final String titleNe;
  final List<HelpItem> items;

  String title(bool nepali) => nepali ? titleNe : titleEn;
}

/// All 20 help questions in everyday language, checked against the live screens.
const List<HelpGroup> helpGroups = [
  HelpGroup(
    id: 'joining',
    glyph: AppGlyph.tree,
    titleEn: 'Joining',
    titleNe: 'जोडिनुहोस्',
    items: [
      HelpItem(
        id: 'find-myself',
        signedOut: true,
        questionEn: 'How do I find myself in the family tree?',
        questionNe: 'वंशवृक्षमा आफूलाई कसरी खोज्ने?',
        stepsEn: [
          'Open the “Tree” tab at the bottom.',
          'Type your name in Nepali or English.',
          'When you see your name, tap “This is my record”.',
          'Explain how you are related and wait for family confirmation.',
        ],
        stepsNe: [
          'तलको “वंशवृक्ष” ट्याब खोल्नुहोस्।',
          'नेपाली वा अङ्ग्रेजीमा आफ्नो नाम लेख्नुहोस्।',
          'आफ्नो नाम भेटेपछि “यो मेरो अभिलेख हो” थिच्नुहोस्।',
          'आफ्नो नाता लेखेर परिवारको पुष्टि पर्खनुहोस्।',
        ],
        keywordsEn: ['search', 'name', 'claim', 'join', 'record'],
        keywordsNe: ['खोज', 'नाम', 'आफू', 'जोडिन', 'अभिलेख'],
      ),
      HelpItem(
        id: 'not-in-tree',
        questionEn: 'What if I am not in the family tree?',
        questionNe: 'मेरो नाम वंशवृक्षमा छैन भने के गर्ने?',
        stepsEn: [
          'Tap “I am not listed: ask to be added” under search.',
          'Pick one relative in the tree, or write your parents’ names.',
          'Check your own name and birth date.',
          'Tap “Send to the family admin”.',
        ],
        stepsNe: [
          'खोजको तल “म सूचीमा छैन, थपिदिनुहोस्” थिच्नुहोस्।',
          'वंशवृक्षमा भएका एक जना आफन्त रोज्नुहोस् वा बुबा र आमाको नाम लेख्नुहोस्।',
          'आफ्नो नाम र जन्ममिति जाँच्नुहोस्।',
          '“व्यवस्थापकलाई पठाउनुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['missing', 'add me', 'not listed', 'new'],
        keywordsNe: ['नभेटिए', 'थप्ने', 'सूची', 'नयाँ'],
        destination: HelpDestination.askToBeAdded,
        buttonEn: 'Open “Ask to be added”',
        buttonNe: '“थपिदिन अनुरोध” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'invitation-or-code',
        signedOut: true,
        questionEn: 'I have an invitation or a family code',
        questionNe: 'मसँग निम्तो वा पारिवारिक कोड छ',
        stepsEn: [
          'If a relative sent a link, open it and tap “Yes, this is me”.',
          'For a short family code, open “Family connections” and tap “Use family code”.',
          'For the admin’s code, open “Family invitation” and tap “Paste code”.',
          'Then tap “Accept invitation”.',
        ],
        stepsNe: [
          'आफन्तले लिङ्क पठाउनुभएको भए खोलेर “हो, यो म हुँ” थिच्नुहोस्।',
          'छोटो पारिवारिक कोड छ भने “पारिवारिक सम्बन्ध” खोलेर “पारिवारिक कोड प्रयोग गर्नुहोस्” थिच्नुहोस्।',
          'व्यवस्थापकको कोड छ भने “परिवारको निमन्त्रणा” खोलेर “कोड टाँस्नुहोस्” थिच्नुहोस्।',
          'त्यसपछि “स्वीकार गर्नुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['invite', 'link', 'code', 'paste', 'token'],
        keywordsNe: ['निमन्त्रणा', 'निम्तो', 'लिङ्क', 'कोड', 'टाँस्ने'],
        destination: HelpDestination.personInvitation,
        buttonEn: 'Open “Family invitation”',
        buttonNe: '“परिवारको निमन्त्रणा” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'waiting-meaning',
        questionEn: 'What does waiting mean?',
        questionNe: 'पर्खाइमा छ भन्नुको अर्थ के हो?',
        stepsEn: [
          'A relative or the family admin still needs to check your request.',
          'Until they say yes, only you and the people who can answer see it.',
          'Open “What I asked” to tap “Send them a message yourself” or “Change it”.',
          'If it was a mistake, tap “That was wrong, take it back”.',
        ],
        stepsNe: [
          'आफन्त वा परिवारका व्यवस्थापकले तपाईंको अनुरोध जाँच्न बाँकी छ।',
          'उहाँहरूले हुन्छ नभनेसम्म यो तपाईं र जवाफ दिन सक्ने व्यक्तिले मात्र देख्नुहुन्छ।',
          '“मेरो अनुरोध” खोलेर “आफैँ सन्देश पठाउनुहोस्” वा “बदल्नुहोस्” थिच्न सक्नुहुन्छ।',
          'गल्ती भएको भए “गलत भयो, फिर्ता लिनुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['pending', 'status', 'check', 'withdraw', 'cancel'],
        keywordsNe: ['पर्खाइ', 'स्थिति', 'फिर्ता', 'जवाफ', 'बाँकी'],
        destination: HelpDestination.waiting,
        buttonEn: 'Open “What I asked”',
        buttonNe: '“मेरो अनुरोध” खोल्नुहोस्',
      ),
    ],
  ),
  HelpGroup(
    id: 'messages',
    glyph: AppGlyph.chat,
    titleEn: 'Messages',
    titleNe: 'सन्देश',
    items: [
      HelpItem(
        id: 'send-message',
        questionEn: 'How do I send a message?',
        questionNe: 'सन्देश कसरी पठाउने?',
        stepsEn: [
          'At the top of “Home”, tap the “Messages” button.',
          'Tap the person or group you want to write to.',
          'Tap “Write a message” and type your words.',
          'Tap the round send button beside the box.',
        ],
        stepsNe: [
          '“होम” को माथि रहेको “सन्देश” बटन थिच्नुहोस्।',
          'जसलाई लेख्ने हो, त्यो व्यक्ति वा समूह थिच्नुहोस्।',
          '“सन्देश लेख्नुहोस्” थिचेर आफ्नो कुरा लेख्नुहोस्।',
          'बाकसको छेउमा रहेको गोलो पठाउने बटन थिच्नुहोस्।',
        ],
        keywordsEn: ['message', 'chat', 'write', 'talk', 'send'],
        keywordsNe: ['सन्देश', 'कुराकानी', 'लेख्ने', 'पठाउने', 'च्याट'],
        destination: HelpDestination.messages,
        buttonEn: 'Open “Messages”',
        buttonNe: '“सन्देश” खोल्नुहोस्',
        requiresChatAccount: true,
      ),
      HelpItem(
        id: 'send-photo',
        questionEn: 'How do I send a photo?',
        questionNe: 'फोटो कसरी पठाउने?',
        stepsEn: [
          'Open “Messages” and tap the person or group.',
          'Tap the paper clip beside the writing box.',
          'Choose a photo on your phone, up to 5 MB.',
          'Tap the round send button.',
        ],
        stepsNe: [
          '“सन्देश” खोलेर व्यक्ति वा समूह थिच्नुहोस्।',
          'लेख्ने बाकसको छेउको क्लिप चिन्ह थिच्नुहोस्।',
          'आफ्नो फोनबाट ५ एम.बी. सम्मको फोटो रोज्नुहोस्।',
          'गोलो पठाउने बटन थिच्नुहोस्।',
        ],
        keywordsEn: ['photo', 'picture', 'image', 'camera', 'attach', 'file'],
        keywordsNe: ['फोटो', 'तस्बिर', 'क्लिप', 'फाइल', 'पठाउने'],
        destination: HelpDestination.messages,
        buttonEn: 'Open “Messages”',
        buttonNe: '“सन्देश” खोल्नुहोस्',
        requiresChatAccount: true,
      ),
      HelpItem(
        id: 'send-voice',
        questionEn: 'How do I send my voice?',
        questionNe: 'आफ्नो आवाज कसरी पठाउने?',
        stepsEn: [
          'Open “Messages” and tap the person or group.',
          'While the writing box is empty, tap the red microphone beside it.',
          'The first time, tap “Continue” and allow the microphone.',
          'Speak, then tap “Send”. Tap “Delete” to throw it away.',
        ],
        stepsNe: [
          '“सन्देश” खोलेर व्यक्ति वा समूह थिच्नुहोस्।',
          'लेख्ने बाकस खाली हुँदा छेउको रातो माइक थिच्नुहोस्।',
          'पहिलो पटक “अगाडि बढ्नुहोस्” थिचेर माइक चलाउन दिनुहोस्।',
          'बोलिसकेपछि “पठाउनुहोस्” थिच्नुहोस्। नपठाउने भए “हटाउनुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['voice', 'audio', 'speak', 'record', 'microphone', 'mic'],
        keywordsNe: ['आवाज', 'बोल्ने', 'रेकर्ड', 'माइक', 'पठाउने'],
        destination: HelpDestination.messages,
        buttonEn: 'Open “Messages”',
        buttonNe: '“सन्देश” खोल्नुहोस्',
        requiresChatAccount: true,
      ),
      HelpItem(
        id: 'message-family',
        questionEn: 'How do I message someone in the family?',
        questionNe: 'परिवारका कसैलाई सन्देश कसरी पठाउने?',
        stepsEn: [
          'At the top of “Home”, tap the “Messages” button.',
          'Tap the pencil button, “New message”.',
          'Tap a name under “My family”, or use “Find a relative by name”.',
          'Write your message and send it.',
        ],
        stepsNe: [
          '“होम” को माथि रहेको “सन्देश” बटन थिच्नुहोस्।',
          'कलम चिन्ह भएको “नयाँ सन्देश” बटन थिच्नुहोस्।',
          '“मेरो परिवार” मा नाम थिच्नुहोस्, वा “आफन्तको नाम खोज्नुहोस्” प्रयोग गर्नुहोस्।',
          'सन्देश लेखेर पठाउनुहोस्।',
        ],
        keywordsEn: ['new', 'relative', 'family', 'someone', 'first', 'start'],
        keywordsNe: ['नयाँ', 'आफन्त', 'परिवार', 'कसैलाई', 'सुरु'],
        destination: HelpDestination.messages,
        buttonEn: 'Open “Messages”',
        buttonNe: '“सन्देश” खोल्नुहोस्',
        requiresChatAccount: true,
      ),
    ],
  ),
  HelpGroup(
    id: 'family',
    glyph: AppGlyph.family,
    titleEn: 'Family',
    titleNe: 'परिवार',
    items: [
      HelpItem(
        id: 'add-relative',
        questionEn: 'How do I add a relative, and who must say yes?',
        questionNe: 'नातेदार कसरी थप्ने, र कसले हुन्छ भन्नुपर्छ?',
        stepsEn: [
          'Open a person’s page and tap “Add relative”.',
          'Choose “Parent”, “Child”, or “Spouse”.',
          'Say whether they use the app or not.',
          'A close relative or the family admin must say yes before everyone sees them.',
        ],
        stepsNe: [
          'कुनै व्यक्तिको पृष्ठ खोलेर “नातेदार थप्नुहोस्” थिच्नुहोस्।',
          '“आमाबुबा”, “सन्तान” वा “जीवनसाथी” छान्नुहोस्।',
          'उहाँ एप चलाउनुहुन्छ कि चलाउनुहुन्न भन्नुहोस्।',
          'सबैलाई देखिनुअघि नजिकका नातेदार वा परिवारका व्यवस्थापकले पुष्टि गर्नुपर्छ।',
        ],
        keywordsEn: ['parent', 'child', 'spouse', 'confirm', 'approve', 'yes'],
        keywordsNe: ['आमाबुबा', 'छोरा', 'छोरी', 'जीवनसाथी', 'पुष्टि', 'थप्नु'],
        destination: HelpDestination.myFamily,
        buttonEn: 'Open “My relatives”',
        buttonNe: '“मेरा नातेदार” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'wrong-detail',
        questionEn: 'Something is wrong on a person’s page',
        questionNe: 'कुनै व्यक्तिको पृष्ठमा विवरण गलत छ',
        stepsEn: [
          'Open that person’s page, then go to “Profile” and “My requests”.',
          'Tap “Correct a detail”.',
          'Write what is right and tap “Send for review”.',
          'Check progress under “Additions and changes”.',
        ],
        stepsNe: [
          'पहिले त्यो व्यक्तिको पृष्ठ खोल्नुहोस्, अनि “प्रोफाइल” बाट “मेरा अनुरोधहरू” जानुहोस्।',
          '“विवरण सच्याउनुहोस्” थिच्नुहोस्।',
          'सही कुरा लेखेर “जाँच्न पठाउनुहोस्” थिच्नुहोस्।',
          'अवस्था हेर्न “थप र सच्याउने अनुरोध” खोल्नुहोस्।',
        ],
        keywordsEn: ['mistake', 'fix', 'edit', 'correct', 'name', 'date'],
        keywordsNe: ['गल्ती', 'सच्याउने', 'बिग्रेको', 'नाम', 'विवरण'],
        destination: HelpDestination.myRequests,
        buttonEn: 'Open “My requests”',
        buttonNe: '“मेरा अनुरोधहरू” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'wrong-person',
        questionEn: 'I am joined to the wrong person',
        questionNe: 'म गलत व्यक्तिसँग जोडिएँ',
        stepsEn: [
          'Open “My requests” and tap “I am joined to the wrong person”.',
          'Or tap the flag marked “Wrong person linked” on a person’s page.',
          'Write how you know and tap “Send to be checked”.',
          'Nothing changes until another trusted person decides.',
        ],
        stepsNe: [
          '“मेरा अनुरोधहरू” खोलेर “म गलत व्यक्तिसँग जोडिएँ” थिच्नुहोस्।',
          'वा त्यो व्यक्तिको पृष्ठमा “गलत व्यक्ति जोडिएको” चिह्न थिच्नुहोस्।',
          'तपाईंलाई कसरी थाहा भयो लेखेर “जाँचका लागि पठाउनुहोस्” थिच्नुहोस्।',
          'अर्को जिम्मेवार व्यक्तिले निर्णय नगरेसम्म केही बदलिँदैन।',
        ],
        keywordsEn: ['dispute', 'unlink', 'wrong profile', 'linked'],
        keywordsNe: ['गलत', 'जोडिएको', 'अर्को व्यक्ति', 'जाँच'],
        destination: HelpDestination.memberDisputes,
        buttonEn: 'Open “Wrong person linked”',
        buttonNe: '“गलत व्यक्ति जोडिएको” खोल्नुहोस्',
      ),
    ],
  ),
  HelpGroup(
    id: 'privacy',
    glyph: AppGlyph.lock,
    titleEn: 'Privacy',
    titleNe: 'गोपनीयता',
    items: [
      HelpItem(
        id: 'who-sees-details',
        questionEn: 'Who sees my details, or how do I hide my page?',
        questionNe: 'मेरो विवरण कसले देख्छ, वा मेरो पृष्ठ कसरी लुकाउने?',
        stepsEn: [
          'Open “Settings” and tap “Who can see my details”.',
          'Pick “Only me” to hide your page, or “Close family only”, “My relatives”, or “Whole family line”.',
          'Also choose who sees your phone number, address, and birthday.',
          'Choices save right away; tap “Undo” if you change your mind.',
        ],
        stepsNe: [
          '“सेटिङ” खोलेर “मेरो विवरण कसले देख्छ” थिच्नुहोस्।',
          'पृष्ठ लुकाउन “म मात्र”, वा “नजिकको परिवार मात्र”, “मेरा नातेदार” र “पूरै वंश” मध्ये एक छान्नुहोस्।',
          'फोन नम्बर, ठेगाना र जन्मदिन कसले देख्ने पनि छान्नुहोस्।',
          'छनोट तुरुन्तै राखिन्छ; बदल्नुपरे “पहिलेकै राख्नुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['hide', 'private', 'phone', 'address', 'birthday', 'see'],
        keywordsNe: ['लुकाउने', 'निजी', 'फोन', 'ठेगाना', 'जन्मदिन', 'सुरक्षा'],
        destination: HelpDestination.profilePrivacy,
        buttonEn: 'Open “Who can see my details”',
        buttonNe: '“मेरो विवरण कसले देख्छ” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'who-sees-post',
        questionEn: 'Who sees my post?',
        questionNe: 'मेरो पोस्ट कसले देख्छ?',
        stepsEn: [
          'On “Community”, tap the line under the writing box before posting.',
          'Choose “My relatives” or “Everyone in my family”.',
          'After posting, open the post menu and tap “Who can see it” to change it.',
          'If your page is set to “Only me”, relatives cannot see your post.',
        ],
        stepsNe: [
          '“समुदाय” मा पोस्ट लेख्नुअघि बाकसमुनिको हरफमा थिच्नुहोस्।',
          '“मेरा आफन्त” वा “मेरो परिवारका सबै जना” छान्नुहोस्।',
          'पोस्ट गरेपछि बदल्नुपरे पोस्टको मेनुमा “कसले देख्ने” थिच्नुहोस्।',
          'तपाईंको पृष्ठ “म मात्र” मा भए आफन्तले पोस्ट देख्न सक्दैनन्।',
        ],
        keywordsEn: ['post', 'share', 'audience', 'community', 'relatives'],
        keywordsNe: ['पोस्ट', 'साझा', 'समुदाय', 'आफन्त', 'सबै'],
        destination: HelpDestination.community,
        buttonEn: 'Open “Community”',
        buttonNe: '“समुदाय” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'block-or-report',
        questionEn: 'How do I block or report someone?',
        questionNe: 'कसैलाई कसरी रोक्ने वा रिपोर्ट गर्ने?',
        stepsEn: [
          'On a post menu, tap “Report” to send it for checking, or “Block” to hide each other.',
          'In a chat, open the menu and tap “Block messages”.',
          'To undo a block later, open “Blocked people” in “Settings”.',
          'Tap “Unblock” beside their name.',
        ],
        stepsNe: [
          'पोस्टको मेनुमा जाँचका लागि “रिपोर्ट” वा एकअर्काको सामग्री लुकाउन “रोक्नुहोस्” थिच्नुहोस्।',
          'कुराकानीमा मेनु खोलेर “सन्देश रोक्नुहोस्” थिच्नुहोस्।',
          'पछि रोक हटाउन “सेटिङ” भित्र “रोकिएका व्यक्ति” खोल्नुहोस्।',
          'उहाँको नामको छेउमा “फेरि खोल्नुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['block', 'unblock', 'report', 'abuse', 'stop', 'chat'],
        keywordsNe: ['रोक्ने', 'रिपोर्ट', 'उजुरी', 'हटाउने', 'सन्देश'],
        destination: HelpDestination.blockedPeople,
        buttonEn: 'Open “Blocked people”',
        buttonNe: '“रोकिएका व्यक्ति” खोल्नुहोस्',
        requiresChatAccount: true,
      ),
    ],
  ),
  HelpGroup(
    id: 'events',
    glyph: AppGlyph.event,
    titleEn: 'Events and calendar',
    titleNe: 'कार्यक्रम र पात्रो',
    items: [
      HelpItem(
        id: 'add-or-answer-event',
        questionEn: 'How do I add or answer an event?',
        questionNe: 'कार्यक्रम कसरी थप्ने वा जवाफ दिने?',
        stepsEn: [
          'Open “Events” at the bottom of the app.',
          'To add one, tap “Add event” at the bottom right (a calendar with a plus), fill in the details, and tap “Save”.',
          'To answer an event, tap “Going”, “Maybe”, or “Can’t go”.',
          'You can change your answer before the event day ends.',
        ],
        stepsNe: [
          'तलको “कार्यक्रम” ट्याब खोल्नुहोस्।',
          'नयाँ थप्न तल दायाँतिरको “कार्यक्रम थप्नुहोस्” (+ भएको पात्रो) थिचेर विवरण भरी “सुरक्षित गर्नुहोस्” थिच्नुहोस्।',
          'जवाफ दिन “जानेछु”, “सायद” वा “जान सक्दिन” थिच्नुहोस्।',
          'कार्यक्रमको दिन नसकिएसम्म जवाफ बदल्न सक्नुहुन्छ।',
        ],
        keywordsEn: ['event', 'reply', 'going', 'maybe', 'create', 'puja'],
        keywordsNe: ['कार्यक्रम', 'जवाफ', 'जानेछु', 'सायद', 'पूजा', 'भोज'],
        destination: HelpDestination.events,
        buttonEn: 'Open “Events”',
        buttonNe: '“कार्यक्रम” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'bs-ad-dates',
        signedOut: true,
        questionEn: 'How do Nepali and English dates work?',
        questionNe: 'नेपाली र अङ्ग्रेजी मिति कसरी हेर्ने?',
        stepsEn: [
          'Open “Events” and switch to “Calendar”.',
          'Each day shows the Nepali date beside the English date.',
          'Tap “Today” at the top to jump back to today.',
          'When picking a date, switch between “BS” and “AD”.',
        ],
        stepsNe: [
          '“कार्यक्रम” खोलेर “पात्रो” मा जानुहोस्।',
          'हरेक दिनमा नेपाली मिति र अङ्ग्रेजी मिति सँगै देखिन्छन्।',
          'आजको दिनमा फर्कन माथि “आज” थिच्नुहोस्।',
          'मिति छान्दा “वि.सं.” र “ई.सं.” बीच बदल्न सक्नुहुन्छ।',
        ],
        keywordsEn: ['nepali date', 'english date', 'calendar', 'bs', 'ad', 'today'],
        keywordsNe: ['मिति', 'पात्रो', 'वि.सं.', 'ई.सं.', 'आज'],
        destination: HelpDestination.calendar,
        buttonEn: 'Open “Calendar”',
        buttonNe: '“पात्रो” खोल्नुहोस्',
      ),
    ],
  ),
  HelpGroup(
    id: 'app',
    glyph: AppGlyph.settings,
    titleEn: 'App',
    titleNe: 'एप',
    items: [
      HelpItem(
        id: 'language-and-look',
        signedOut: true,
        questionEn: 'How do I change language, dark mode, or letter size?',
        questionNe: 'भाषा, अँध्यारो रूप वा ठूला अक्षर कसरी मिलाउने?',
        stepsEn: [
          'Open “Settings” and look under “App”.',
          'Under “Language”, choose English or Nepali.',
          'Under “Appearance”, pick “Same as phone”, “Light”, or “Dark”.',
          'For bigger letters, increase text size in your phone settings; the app follows it.',
        ],
        stepsNe: [
          '“सेटिङ” खोलेर “एप” भित्र हेर्नुहोस्।',
          '“भाषा” भित्र नेपाली वा अङ्ग्रेजी छान्नुहोस्।',
          '“रूप” भित्र “फोन अनुसार”, “उज्यालो” वा “अँध्यारो” छान्नुहोस्।',
          'ठूला अक्षरका लागि फोनकै सेटिङमा अक्षर ठूलो पार्नुहोस्; एपले त्यही पछ्याउँछ।',
        ],
        keywordsEn: ['language', 'dark', 'light', 'bigger', 'letters', 'text size', 'font'],
        keywordsNe: ['भाषा', 'अँध्यारो', 'उज्यालो', 'ठूला अक्षर', 'रूप'],
        destination: HelpDestination.settings,
        buttonEn: 'Open “Settings”',
        buttonNe: '“सेटिङ” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'no-signal',
        signedOut: true,
        questionEn: 'What happens when there is no signal?',
        questionNe: 'इन्टरनेट नचल्दा वा कमजोर हुँदा के हुन्छ?',
        stepsEn: [
          'Pages you already opened stay readable from what was last saved.',
          'A quiet line at the top tells you when that copy was saved.',
          'When your internet returns, the app tries again on its own.',
          'An answer to an event is sent by itself. For anything marked not sent, tap “Try again”.',
        ],
        stepsNe: [
          'पहिले खोलेका पृष्ठहरू सुरक्षित भएको विवरणबाट पढ्न सकिन्छ।',
          'माथिको सानो हरफले त्यो विवरण कहिले सुरक्षित भएको थियो भन्छ।',
          'इन्टरनेट आएपछि एपले आफैँ फेरि प्रयास गर्छ।',
          'कार्यक्रमको जवाफ आफैँ पठाइन्छ। नपठाइएको भनेर देखिने कुरामा “फेरि प्रयास गर्नुहोस्” थिच्नुहोस्।',
        ],
        keywordsEn: ['offline', 'internet', 'signal', 'slow', 'wifi', 'connection'],
        keywordsNe: ['इन्टरनेट', 'अफलाइन', 'कमजोर', 'जडान', 'सुरक्षित'],
      ),
      HelpItem(
        id: 'phone-alerts',
        questionEn: 'How do I turn phone alerts on or off?',
        questionNe: 'फोनमा आउने सूचना कसरी खोल्ने वा बन्द गर्ने?',
        stepsEn: [
          'Open “Settings” and tap “Notifications”.',
          'Turn “Notifications on this phone” on or off.',
          'Below it, pick which updates you want to hear about.',
          'If alerts arrive late, tap “Notifications arriving late?” there.',
        ],
        stepsNe: [
          '“सेटिङ” खोलेर “सूचनाहरू” थिच्नुहोस्।',
          '“यो फोनमा सूचना” खोल्नुहोस् वा बन्द गर्नुहोस्।',
          'त्यसमुनि कुन कुराको खबर चाहिन्छ छान्नुहोस्।',
          'सूचना ढिलो आए त्यहीँ “सूचना ढिलो आउँछ?” थिच्नुहोस्।',
        ],
        stepsEnWithoutPush: [
          'Open “Settings” and tap “Notifications”.',
          'Under “What to notify me about”, turn each kind on or off.',
          'There is no switch here for the whole phone. To silence the app, use your phone’s own settings.',
        ],
        stepsNeWithoutPush: [
          '“सेटिङ” खोलेर “सूचनाहरू” थिच्नुहोस्।',
          '“केको सूचना पाउने?” भित्र हरेक कुरा खोल्नुहोस् वा बन्द गर्नुहोस्।',
          'पूरै फोनका लागि यहाँ बटन छैन। एप चुप राख्न फोनकै सेटिङ प्रयोग गर्नुहोस्।',
        ],
        keywordsEn: ['alerts', 'notifications', 'late', 'sound', 'battery'],
        keywordsNe: ['सूचना', 'खबर', 'ढिलो', 'घण्टी', 'बन्द'],
        destination: HelpDestination.notifications,
        buttonEn: 'Open “Notifications”',
        buttonNe: '“सूचनाहरू” खोल्नुहोस्',
      ),
      HelpItem(
        id: 'password-or-delete',
        questionEn: 'How do I change my password or delete my account?',
        questionNe: 'पासवर्ड कसरी बदल्ने वा खाता कसरी हटाउने?',
        stepsEn: [
          'In “Settings”, tap “Password” and choose a new one, then tap “Change password”.',
          'If you do not see “Password”, tap “Link email” first.',
          'To delete your account, tap “Delete my account” at the bottom of “Settings”.',
          'Tap “Send me a code”, enter the code, and tap “Request account deletion”. Sign in within 30 days to cancel.',
        ],
        stepsNe: [
          '“सेटिङ” मा “पासवर्ड” थिचेर नयाँ पासवर्ड लेख्नुहोस् अनि “पासवर्ड बदल्नुहोस्” थिच्नुहोस्।',
          '“पासवर्ड” देखिएन भने पहिले “इमेल जोड्नुहोस्” थिच्नुहोस्।',
          'खाता हटाउन “सेटिङ” को तल “मेरो खाता हटाउनुहोस्” थिच्नुहोस्।',
          '“कोड पठाउनुहोस्” थिचेर कोड हाल्नुहोस् र “खाता हटाउन अनुरोध गर्नुहोस्” थिच्नुहोस्। ३० दिनभित्र साइन इन गरे रद्द हुन्छ।',
        ],
        keywordsEn: ['password', 'email', 'delete', 'remove', 'account', '30 days'],
        keywordsNe: ['पासवर्ड', 'इमेल', 'खाता', 'हटाउने', 'मेटाउने', '३० दिन'],
        destination: HelpDestination.settings,
        buttonEn: 'Open “Settings”',
        buttonNe: '“सेटिङ” खोल्नुहोस्',
      ),
    ],
  ),
];

/// Plain-language Help page with search and in-place answers.
class HelpScreen extends StatefulWidget {
  const HelpScreen({
    super.key,
    required this.api,
    this.onLanguageSelected,
    this.onEnablePush,
    this.onDisablePush,
    this.onSignOut,
  });

  final GenealogyApiService api;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final Future<void> Function()? onSignOut;

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  final TextEditingController _search = TextEditingController();
  final Set<String> _openIds = <String>{};

  /// The help address the server gives; nothing is shown while there is none.
  String? _email;

  @override
  void initState() {
    super.initState();
    _loadEmail();
  }

  Future<void> _loadEmail() async {
    try {
      // Somebody who cannot sign in needs the address most.
      final caps = _signedIn
          ? await widget.api.capabilities()
          : Capabilities.fromServer(
              await widget.api.requestJson('/capabilities'));
      final email = caps.publicHelpEmail;
      if (mounted) setState(() => _email = email);
    } catch (_) {
      // The answers above stand on their own.
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _signedIn => widget.api.authToken != null;

  /// The Notifications page shows its phone switch only when this is so.
  bool get _push => widget.onEnablePush != null;

  Widget? _pageFor(HelpDestination destination) => switch (destination) {
        HelpDestination.askToBeAdded => AskToBeAddedScreen(api: widget.api),
        HelpDestination.waiting => WaitingScreen(api: widget.api),
        HelpDestination.personInvitation =>
          PersonInvitationScreen(api: widget.api),
        HelpDestination.myFamily => MyFamilyScreen(api: widget.api),
        HelpDestination.myRequests => MyRequestsScreen(api: widget.api),
        HelpDestination.memberDisputes => MemberDisputesScreen(api: widget.api),
        HelpDestination.profilePrivacy =>
          ProfilePrivacyScreen(apiService: widget.api),
        HelpDestination.community => CommunityScreen(apiService: widget.api),
        HelpDestination.blockedPeople => widget.api.chatAccountId == null
            ? null
            : BlockedPeopleScreen(api: widget.api),
        HelpDestination.events =>
          FamilyEventsScreen(api: widget.api, showBackButton: true),
        HelpDestination.calendar =>
          NepaliCalendarScreen(api: widget.api, showBackButton: true),
        HelpDestination.settings => SettingsScreen(
            api: widget.api,
            onLanguageSelected: widget.onLanguageSelected,
            onEnablePush: widget.onEnablePush,
            onDisablePush: widget.onDisablePush,
            onSignOut: widget.onSignOut,
          ),
        HelpDestination.messages => widget.api.chatAccountId == null
            ? null
            : ChatScreen(apiService: widget.api),
        HelpDestination.notifications => NotificationSettingsScreen(
            apiService: widget.api,
            onEnablePush: widget.onEnablePush,
            onDisablePush: widget.onDisablePush,
          ),
      };

  void _openDestination(HelpDestination destination) {
    final page = _pageFor(destination);
    if (page == null) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
  }

  bool _showsButton(HelpItem item) {
    if (!_signedIn || item.destination == null) return false;
    if (item.requiresChatAccount && widget.api.chatAccountId == null) {
      return false;
    }
    return true;
  }

  void _toggle(String id) {
    setState(() {
      if (!_openIds.remove(id)) {
        _openIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final nepali = context.usesNepali;
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final query = _search.text;

    final visibleGroups = <(HelpGroup, List<HelpItem>)>[];
    for (final group in helpGroups) {
      final groupTitle = group.title(nepali);
      final items = group.items
          .where((item) => _signedIn || item.signedOut)
          .where((item) => item.matches(query,
              nepali: nepali, groupTitle: groupTitle, push: _push))
          .toList(growable: false);
      if (items.isNotEmpty) {
        visibleGroups.add((group, items));
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'मद्दत', en: 'Help')),
      ),
      body: ListView(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 32)),
        children: [
          TextField(
            key: const ValueKey('help-search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: copy(ne: 'के खोज्नुहुन्छ?', en: 'Search help'),
              prefixIcon: const AppIcon(AppGlyph.search, size: 20),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('help-search-clear'),
                      tooltip: copy(ne: 'खोज मेट्नुहोस्', en: 'Clear search'),
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const AppIcon(AppGlyph.close, size: 20),
                    ),
            ),
          ),
          const SizedBox(height: 24),
          if (visibleGroups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
              child: Column(
                children: [
                  AppIcon(AppGlyph.search, size: 32, color: colors.muted),
                  const SizedBox(height: 12),
                  Text(
                    copy(
                      ne: 'मिल्दो मद्दत भेटिएन। छोटो शब्द लेखेर हेर्नुहोस् वा खोज मेट्नुहोस्।',
                      en: 'We could not find a match. Try a shorter word or clear the search.',
                    ),
                    key: const ValueKey('help-empty'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge
                        ?.copyWith(color: colors.muted),
                  ),
                  const SizedBox(height: 12),
                  TextButton(style: context.redWords, 
                    key: const ValueKey('help-empty-clear'),
                    onPressed: () {
                      _search.clear();
                      setState(() {});
                    },
                    child: Text(
                      copy(ne: 'खोज मेट्नुहोस्', en: 'Clear search'),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final (group, items) in visibleGroups)
              _buildGroup(context, group, items, nepali: nepali),
          if (_email case final email?)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  copy(
                      ne: 'मद्दतका लागि यो इमेलमा लेख्नुहोस्:',
                      en: 'For help, write to this email:'),
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 4),
                SelectableText(email,
                    key: const ValueKey('help-email'),
                    style: theme.textTheme.bodyLarge),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context,
    HelpGroup group,
    List<HelpItem> items, {
    required bool nepali,
  }) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  if (!large) ...[
                    AppIcon(group.glyph, size: 22, color: colors.accent),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      group.title(nepali),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SoftCard(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, thickness: 1, color: colors.outline),
                  _buildQuestion(context, items[i], nepali: nepali),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestion(
    BuildContext context,
    HelpItem item, {
    required bool nepali,
  }) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final isOpen = _openIds.contains(item.id);
    final steps = item.steps(nepali, push: _push);
    final buttonLabel = item.buttonLabel(nepali);
    final showButton = _showsButton(item) && buttonLabel != null;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: isOpen,
          child: InkWell(
            key: ValueKey('help-question-${item.id}'),
            onTap: () => _toggle(item.id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.question(nepali),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 12),
                    AnimatedRotation(
                      turns: isOpen ? 0.25 : 0,
                      duration: duration,
                      child: AppIcon(
                        AppGlyph.next,
                        size: 20,
                        color: isOpen ? colors.accent : colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (isOpen)
          Padding(
            key: ValueKey('help-answer-${item.id}'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${localDigits('${i + 1}', nepali: nepali)}.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            steps[i],
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (showButton) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton(
                      key: ValueKey('help-open-${item.id}'),
                      onPressed: () => _openDestination(item.destination!),
                      child: Text(buttonLabel),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
