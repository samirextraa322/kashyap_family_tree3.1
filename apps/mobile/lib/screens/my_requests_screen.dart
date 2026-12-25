import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../localization/my_claim_labels.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import 'change_request_screen.dart';
import 'claim_profile_screen.dart';
import 'member_disputes_screen.dart';
import 'my_change_requests_screen.dart';
import 'my_claims_screen.dart';
import '../widgets/look/look_parts.dart';

/// One menu entry for claims and corrections. Every destination keeps its own
/// server-side authorization.
class MyRequestsScreen extends StatelessWidget {
  const MyRequestsScreen({super.key, required this.api, this.selectedPerson});

  final GenealogyApiService api;
  final PersonSummary? selectedPerson;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final person = selectedPerson;
    void open(Widget page) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    Widget link(IconData icon, String title, VoidCallback onTap,
            {String? subtitle}) =>
        LinkRow(icon: icon, title: title, subtitle: subtitle, onTap: onTap);
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'मेरा अनुरोधहरू', en: 'My requests')),
      ),
      body: ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
        if (api.authToken != null) ...[
          RowsCard(children: [
          link(
              Icons.assignment_ind_outlined,
              myClaimLabels(nepali: nepali)['title']!,
              () => open(MyClaimsScreen(api: api)),
              subtitle: copy(
                  ne: 'कुनै प्रोफाइल आफ्नो हो भनी पठाएका अनुरोध',
                  en: 'Where you asked to be linked to a profile')),
          link(
              Icons.edit_note,
              copy(ne: 'थप र सच्याउने अनुरोध', en: 'Additions and changes'),
              () => open(MyChangeRequestsScreen(api: api)),
              subtitle: copy(
                  ne: 'परिवारको विवरण सच्याउन पठाएका अनुरोध',
                  en: 'Changes you asked for in family details')),
          ]),
          RowsCard(children: [
          link(
              Icons.person_off_outlined,
              copy(ne: 'म गलत व्यक्तिसँग जोडिएँ', en: 'I am joined to the wrong person'),
              () => open(MemberDisputesScreen(api: api)),
              subtitle: copy(
                  ne: 'व्यवस्थापकले जाँचेर सच्याउँछन्',
                  en: 'An admin looks and puts it right')),
          ]),
          const SizedBox(height: 16),
        ],
        if (person == null)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.colors.stone,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!large) ...[
                  AppIcon(AppGlyph.tree,
                      size: 22, color: context.colors.accent),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    copy(
                        ne: 'विवरण सच्याउन वा "यो म हुँ" भन्न वंशवृक्षमा त्यो व्यक्ति खोल्नुहोस्।',
                        en: 'To correct a detail or say “this is me”, open the person in the family tree.'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          )
        else ...[
          Text(person.displayName(nepali),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          RowsCard(children: [
          link(
              Icons.verified_user_outlined,
              copy(ne: 'यो म हुँ', en: 'This is me'),
              () => open(ClaimProfileScreen(
                  personId: person.id,
                  photoVersion: person.photoVersion,
                  personName: person.displayName(nepali),
                  apiService: api))),
          link(
              Icons.edit_note,
              copy(ne: 'विवरण सच्याउनुहोस्', en: 'Correct a detail'),
              () => open(ChangeRequestScreen(
                  personId: person.id,
                  personName: person.displayName(nepali),
                  apiService: api))),
          ]),
        ],
      ]),
    );
  }
}
