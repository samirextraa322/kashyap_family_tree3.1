import 'package:flutter/widgets.dart';

import 'launch_copy.dart';

/// Plain words for the codes the server uses. An unknown code gets a neutral
/// word, never the code itself.
String changeTypeLabel(BuildContext context, Object? type) {
  final copy = context.launchText;
  return switch (type) {
    'NEW_PERSON' => copy(ne: 'नयाँ व्यक्ति', en: 'New person'),
    'EDIT_PERSON' => copy(ne: 'विवरण संशोधन', en: 'Edit details'),
    'RECORD_DEATH' => copy(ne: 'मृत्यु दर्ता', en: 'Record a death'),
    'MEMORIAL' => copy(ne: 'स्मृति पृष्ठ', en: 'Memorial page'),
    'ADD_CHILD' => copy(ne: 'सन्तान थप', en: 'Add a child'),
    'ADD_PARENT' ||
    'ADD_PARENT_LINK' =>
      copy(ne: 'आमाबुबा थप', en: 'Add a parent'),
    'REMOVE_PARENT_LINK' =>
      copy(ne: 'आमाबुबासँगको सम्बन्ध हटाउने', en: 'Remove a parent link'),
    'ADD_SPOUSE' ||
    'ADD_SPOUSE_LINK' =>
      copy(ne: 'जीवनसाथी थप', en: 'Add a spouse'),
    'REMOVE_SPOUSE_LINK' =>
      copy(ne: 'जीवनसाथी सम्बन्ध हटाउने', en: 'Remove a spouse link'),
    'ADD_ME' => copy(ne: 'थपिदिन अनुरोध', en: 'Ask to be added'),
    'MERGE_PERSON' =>
      copy(ne: 'दोहोरिएका विवरण जोड्ने', en: 'Join duplicate records'),
    'BRANCH_TRANSFER' => copy(ne: 'शाखा परिवर्तन', en: 'Change of branch'),
    _ => copy(ne: 'परिवर्तन अनुरोध', en: 'Change request'),
  };
}

String changeStatusLabel(BuildContext context, Object? status) {
  final copy = context.launchText;
  return switch (status) {
    'SUBMITTED' => copy(ne: 'पठाइयो', en: 'Sent'),
    'PENDING' => copy(ne: 'समीक्षा बाँकी', en: 'Waiting for review'),
    'CORRECTION_REQUESTED' => copy(ne: 'सच्याउन बाँकी', en: 'Needs your changes'),
    'RESUBMITTED' => copy(ne: 'फेरि पठाइयो', en: 'Sent again'),
    'ESCALATED' =>
      copy(ne: 'थप समीक्षामा', en: 'With a senior reviewer'),
    'APPROVED' => copy(ne: 'स्वीकृत', en: 'Approved'),
    'REJECTED' => copy(ne: 'अस्वीकृत', en: 'Not approved'),
    'CONFLICT_DETECTED' =>
      copy(ne: 'अर्को विवरणसँग मिलेन', en: 'Does not match another record'),
    'SUPERSEDED' => copy(ne: 'नयाँ अनुरोधले बदलियो', en: 'Replaced by a newer request'),
    'WITHDRAWN' => copy(ne: 'फिर्ता लिइयो', en: 'Withdrawn'),
    'ON_HOLD' => copy(
        ne: 'अर्को व्यक्ति थपिन बाँकी',
        en: 'Waiting for another person to be added first'),
    _ => copy(ne: 'स्थिति उपलब्ध छैन', en: 'Status unavailable'),
  };
}

/// Null for an ordinary member: a name needs no label.
String? groupRoleLabel(BuildContext context, Object? role) {
  final copy = context.launchText;
  return switch (role) {
    'OWNER' => copy(ne: 'समूह बनाउने', en: 'Group owner'),
    'ADMIN' => copy(ne: 'समूह व्यवस्थापक', en: 'Group admin'),
    _ => null,
  };
}
