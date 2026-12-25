import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Who sees this member. The family choices narrow what the family allows and
/// never widen it; [everyone] is an open page, no longer offered to anyone new.
enum FamilyVisibility {
  me('PRIVATE', false),
  close('IMMEDIATE_FAMILY', false),
  relatives('VERIFIED_COMMUNITY', false),
  line('VERIFIED_COMMUNITY', true),
  everyone('PUBLIC', false);

  const FamilyVisibility(this.scope, this.showInFamilyLine);

  /// What the server keeps for this choice.
  final String scope;
  final bool showInFamilyLine;

  static FamilyVisibility? of(String scope, bool showInFamilyLine) =>
      switch (scope) {
        'PRIVATE' => me,
        'IMMEDIATE_FAMILY' => close,
        'RELATIVES' => relatives,
        'VERIFIED_COMMUNITY' => showInFamilyLine ? line : relatives,
        'PUBLIC' => everyone,
        _ => null,
      };
}

class FamilyVisibilityChoice extends StatelessWidget {
  const FamilyVisibilityChoice(
      {super.key,
      required this.value,
      required this.onChanged,
      this.lineKnown = true,
      this.wasEveryone = false});

  /// Null when the saved choice could not be read.
  final FamilyVisibility? value;

  /// Null while nothing may be changed.
  final ValueChanged<FamilyVisibility>? onChanged;

  /// False when the server does not offer the family line yet.
  final bool lineKnown;

  /// The member chose "Anyone" in an earlier version and has not changed it.
  final bool wasEveryone;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final change = onChanged;
    final choices = [
      (
        FamilyVisibility.me,
        copy(ne: 'म मात्र', en: 'Only me'),
        copy(
            ne: 'परिवारको व्यवस्थापकले पनि देख्छन्। ठेगाना र जन्मदिन पनि अरूबाट लुक्छ।',
            en: 'Family admins see you too. Your address and birthday are also hidden from others.'),
      ),
      (
        FamilyVisibility.close,
        copy(ne: 'नजिकको परिवार मात्र', en: 'Close family only'),
        copy(
            ne: 'आमाबुबा, छोराछोरी, श्रीमान्/श्रीमती, दाजुभाइ, दिदीबहिनी, हजुरबुबा, हजुरआमा र नातिनातिना।',
            en: 'Parents, children, spouse, brothers, sisters, grandparents and grandchildren.'),
      ),
      (
        FamilyVisibility.relatives,
        copy(ne: 'मेरा नातेदार', en: 'My relatives'),
        copy(
            ne: 'नजिकको परिवार र अरू नातेदार।',
            en: 'Close family and your other relatives.'),
      ),
      if (lineKnown)
        (
          FamilyVisibility.line,
          copy(ne: 'पूरै वंश', en: 'Whole family line'),
          copy(
              ne: 'टाढाका नातेदारले तपाईंको नाम र पुस्ता मात्र देख्छन्।',
              en: 'Distant relatives see only your name and generation.'),
        ),
      if (wasEveryone)
        (
          FamilyVisibility.everyone,
          copy(ne: 'जोसुकैले', en: 'Anyone'),
          copy(
              ne: 'साइन इन नगरेका मानिसले पनि तपाईंको प्रोफाइल भेट्न सक्छन्।',
              en: 'People who have not signed in can also find your profile.'),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(copy(ne: 'मेरो नाम र विवरण', en: 'My name and details'),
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
                  // Beside the title, also when large text makes it tall.
                  titleAlignment: ListTileTitleAlignment.top,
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
