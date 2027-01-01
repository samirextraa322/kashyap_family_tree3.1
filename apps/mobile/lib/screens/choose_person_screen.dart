import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/person_finder.dart';

/// One question answered with the person search, for choosing somebody who is
/// already in the tree.
class ChoosePersonScreen extends StatelessWidget {
  const ChoosePersonScreen({
    super.key,
    required this.api,
    required this.title,
    required this.question,
    required this.onChosen,
    this.excludeId,
  });

  final GenealogyApiService api;
  final String title;
  final String question;
  final void Function(BuildContext context, PersonSummary person) onChosen;

  /// The person being compared, who cannot be chosen again.
  final String? excludeId;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text(question, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 16),
            PersonFinder(
              api: api,
              label: copy(ne: 'नामबाट खोज्नुहोस्', en: 'Search by name'),
              note: (person) {
                if (person.id == excludeId) {
                  return copy(
                      ne: 'यो त उही पाना हो।', en: 'This is the same page.');
                }
                if (person.nameOnly ||
                    person.askOnly ||
                    person.fromConnectedFamily) {
                  return copy(
                      ne: 'यहाँबाट छान्न मिल्दैन।',
                      en: 'Cannot be chosen here.');
                }
                return null;
              },
              trailing: (_) => const AppIcon(AppGlyph.next),
              onTap: (person) => onChosen(context, person),
            ),
          ],
        ),
      ),
    );
  }
}
