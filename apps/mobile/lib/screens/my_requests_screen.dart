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
    void open(Widget page) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    void forPerson(Widget Function(PersonSummary) page) {
      final person = selectedPerson;
      if (person == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(copy(
                ne: 'कृपया पहिले व्यक्ति चयन गर्नुहोस्',
                en: 'Please select a person first'))));
        return;
      }
      open(page(person));
    }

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
              copy(ne: 'मेरा संशोधनहरू', en: 'My change requests'),
              () => open(MyChangeRequestsScreen(api: api))),
          const Divider(),
        ],
        Text(copy(
            ne: 'यी दुई कामका लागि पहिले खोजीबाट व्यक्ति छान्नुहोस्।',
            en: 'For the two actions below, first choose a person from search.')),
        link(
            Icons.verified_user_outlined,
            copy(ne: 'प्रोफाइल अभिलेखमा दाबी', en: 'Claim a profile record'),
            () => forPerson((person) => ClaimProfileScreen(
                personId: person.id,
                personName: person.displayName(nepali),
                apiService: api))),
        link(
            Icons.edit_document,
            copy(ne: 'संशोधन अनुरोध', en: 'Request a correction'),
            () => forPerson((person) => ChangeRequestScreen(
                personId: person.id,
                personName: person.displayName(nepali),
                apiService: api))),
      ]),
    );
  }
}
