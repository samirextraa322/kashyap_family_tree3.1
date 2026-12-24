import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../localization/my_claim_labels.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import 'change_request_screen.dart';
import 'claim_profile_screen.dart';
import 'my_change_requests_screen.dart';
import 'my_claims_screen.dart';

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
    Widget link(IconData icon, String title, VoidCallback onTap) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap);
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'मेरा अनुरोधहरू', en: 'My requests'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (api.authToken != null) ...[
          link(
              Icons.assignment_ind_outlined,
              myClaimLabels(nepali: nepali)['title']!,
              () => open(MyClaimsScreen(api: api))),
          link(
              Icons.edit_note,
              copy(ne: 'मेरा संशोधनहरू', en: 'My corrections'),
              () => open(MyChangeRequestsScreen(api: api))),
          const Divider(),
        ],
        if (person == null)
          Text(copy(
              ne: 'विवरण सच्याउन वा "यो म हुँ" भन्न वंशवृक्षमा त्यो व्यक्ति खोल्नुहोस्।',
              en: 'To correct a detail or say “this is me”, open the person in the family tree.'))
        else ...[
          Text(person.displayName(nepali),
              style: Theme.of(context).textTheme.titleMedium),
          link(
              Icons.verified_user_outlined,
              copy(ne: 'यो म हुँ', en: 'This is me'),
              () => open(ClaimProfileScreen(
                  personId: person.id,
                  photoVersion: person.photoVersion,
                  personName: person.displayName(nepali),
                  apiService: api))),
          link(
              Icons.edit_document,
              copy(ne: 'विवरण सच्याउनुहोस्', en: 'Correct a detail'),
              () => open(ChangeRequestScreen(
                  personId: person.id,
                  personName: person.displayName(nepali),
                  apiService: api))),
        ],
      ]),
    );
  }
}
