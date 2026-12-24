import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Who in the family sees this member. It narrows what the family allows and
/// never widens it, so there is no other choice here.
enum FamilyVisibility {
  close('IMMEDIATE_FAMILY', false),
  relatives('VERIFIED_COMMUNITY', false),
  line('VERIFIED_COMMUNITY', true);

  const FamilyVisibility(this.scope, this.showInFamilyLine);

  /// What the server keeps for this choice.
  final String scope;
  final bool showInFamilyLine;

  /// Null for a member who chose "only me" or an open page: that choice stays
  /// until they pick one of these.
  static FamilyVisibility? of(String? scope, bool showInFamilyLine) =>
      switch (scope) {
        'IMMEDIATE_FAMILY' => close,
        'RELATIVES' => relatives,
        'VERIFIED_COMMUNITY' => showInFamilyLine ? line : relatives,
        _ => null,
      };
}

class FamilyVisibilityChoice extends StatelessWidget {
  const FamilyVisibilityChoice(
      {super.key, required this.value, required this.onChanged});

  final FamilyVisibility? value;

  /// Null while nothing may be changed.
  final ValueChanged<FamilyVisibility>? onChanged;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final change = onChanged;
    final choices = [
      (
        FamilyVisibility.close,
        copy(ne: 'नजिकको परिवार', en: 'Close family'),
        copy(
            ne: 'आमाबुबा, सन्तान, जीवनसाथी, दाजुभाइ, दिदीबहिनी, हजुरबुबा, हजुरआमा र नातिनातिना।',
            en: 'Parents, children, spouse, brothers, sisters, grandparents and grandchildren.'),
      ),
      (
        FamilyVisibility.relatives,
        copy(ne: 'नातेदार', en: 'Relatives'),
        copy(
            ne: 'नजिकको परिवार र अरू नातेदार।',
            en: 'Close family and your other relatives.'),
      ),
      (
        FamilyVisibility.line,
        copy(ne: 'पूरै वंश', en: 'Whole family line'),
        copy(
            ne: 'वंशमा मेरो नाम देखाउनुहोस्। टाढाका नातेदारले नाम र पुस्ता मात्र देख्छन्।',
            en: 'Show my name in the family line. Distant relatives see only your name and generation.'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            copy(
                ne: 'परिवारमा तपाईंलाई कसले देख्छ?',
                en: 'Who in the family sees you?'),
            style: Theme.of(context).textTheme.titleMedium),
        RadioGroup<FamilyVisibility>(
          groupValue: value,
          onChanged: (chosen) {
            if (chosen != null) change?.call(chosen);
          },
          child: Column(
            children: [
              for (final (choice, title, what) in choices)
                RadioListTile<FamilyVisibility>(
                  key: ValueKey('family-visibility-${choice.name}'),
                  value: choice,
                  enabled: change != null,
                  contentPadding: EdgeInsets.zero,
                  title: Text(title),
                  subtitle: Text(what),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
