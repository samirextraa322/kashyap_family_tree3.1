import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';
import '../new_family/family_page_parts.dart';
import 'join_parts.dart';
import 'joins_screen.dart';

/// Separating takes seven days, and can be cancelled meanwhile.
class JoinSeparateScreen extends StatelessWidget {
  const JoinSeparateScreen(
      {super.key, required this.api, required this.joinId, this.familyId});

  final GenealogyApiService api;
  final String joinId;
  final String? familyId;

  Future<(Family, FamilyJoin)> _load() async {
    final family = await joinFamily(api, familyId);
    return (family, await JoinApi(api, family.id).join(joinId));
  }

  @override
  Widget build(BuildContext context) => JoinPage<(Family, FamilyJoin)>(
        api: api,
        title: context.launchText(ne: 'परिवार छुट्ट्याउने', en: 'Separate'),
        load: _load,
        builder: (context, data, page) {
          final (family, join) = data;
          final copy = context.launchText;
          return [
            JoinHeading(joinOtherName(context, join), center: true),
            const SizedBox(height: 12),
            JoinText(copy(
                ne: 'तपाईंको परिवार र उहाँहरूको परिवार फेरि अलग-अलग हुन्छन्।',
                en: 'Your family and theirs go back to being apart.')),
            const SizedBox(height: 16),
            JoinNote(
                copy(
                    ne: '७ दिनको सूचना। उहाँहरूलाई आजै थाहा हुन्छ। ७ दिनसम्म परिवार सँगै रहन्छन्, र भुल भएको भए रद्द गर्न सकिन्छ।',
                    en: 'Seven days’ notice. The other side is told now. The families stay together for 7 days, and it can be cancelled if it was a mistake.'),
                glyph: AppGlyph.clock),
            const SizedBox(height: 12),
            JoinNote(
                copy(
                    ne: 'केही मेटिँदैन। प्रत्येक परिवारको वंशवृक्ष, फोटो र मिति आफ्नै रहन्छन्। पछि फेरि जोड्न सकिन्छ।',
                    en: 'Nothing is deleted. Each family keeps its own tree, photos and dates. You can join again later.'),
                glyph: AppGlyph.shield),
            const SizedBox(height: 20),
            FamilyPrimaryButton(
                buttonKey: const Key('join-stay'),
                label: copy(ne: 'परिवार सँगै राख्नुहोस्', en: 'Keep the families together'),
                onPressed: () => Navigator.pop(context)),
            if (join.canSeparate) ...[
              const SizedBox(height: 10),
              FamilySecondaryButton(
                  buttonKey: const Key('join-separate-yes'),
                  refusal: true,
                  label: copy(ne: '७ दिनको सूचना दिएर छुट्टिने', en: 'Separate with 7 days’ notice'),
                  onPressed: page.busy
                      ? null
                      : () async {
                          final done = await page.run(() =>
                              JoinApi(api, family.id).act(join.id, 'separate'));
                          if (done && context.mounted) Navigator.pop(context);
                        }),
            ],
          ];
        },
      );
}
