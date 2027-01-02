import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import 'join_parts.dart';

/// What joins and what stays private; the yes or no is given here.
class JoinPreviewScreen extends StatelessWidget {
  const JoinPreviewScreen(
      {super.key, required this.api, required this.joinId, this.familyId});

  final GenealogyApiService api;
  final String joinId;
  final String? familyId;

  Future<(Family, JoinPreview, FamilyJoin)> _load() async {
    final family = await joinFamily(api, familyId);
    final server = JoinApi(api, family.id);
    final join = await server.join(joinId);
    return (family, await server.preview(joinId), join);
  }

  @override
  Widget build(BuildContext context) =>
      JoinPage<(Family, JoinPreview, FamilyJoin)>(
        api: api,
        title: context.launchText(ne: 'के जोडिन्छ', en: 'What joins'),
        load: _load,
        builder: (context, data, page) {
          final (family, preview, join) = data;
          final copy = context.launchText;
          final nepali = context.usesNepali;
          final server = JoinApi(api, family.id);
          final mine = joinFamilies(preview.myFamilies, nepali);
          final theirs = preview.otherFamilies.isEmpty
              ? copy(ne: 'अर्को परिवार', en: 'The other family')
              : joinFamilies(preview.otherFamilies, nepali);
          final people = copy(
              ne: 'तपाईंका ${context.bsNumber(preview.myPeopleCount)} जना',
              en: '${preview.myPeopleCount} of your people');

          Future<void> answer(Future<void> Function() work) async {
            final done = await page.run(work);
            if (done && context.mounted) Navigator.pop(context);
          }

          return [
            JoinText(
                copy(
                    ne: 'दुवैले हुन्छ नभनेसम्म केही बदलिँदैन।',
                    en: 'Nothing changes until both say yes.'),
                center: true,
                muted: true),
            const SizedBox(height: 16),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: JoinFace(mine, line: people, size: 64)),
              Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: AppIcon(AppGlyph.plus, size: 24,
                      semanticLabel: copy(ne: 'र', en: 'and'))),
              Expanded(
                  child: JoinFace(theirs,
                      size: 64,
                      photo: preview.otherFamilies.isEmpty
                          ? const UnnamedFamily(size: 64)
                          : null)),
            ]),
            const GoldLine(),
            JoinNote(
                copy(
                    ne: 'एउटा ठूलो परिवार बन्छ र प्रत्येक परिवार त्यसको शाखा रहन्छ। आफ्ना विवरण, नाम, फोटो र व्यवस्थापक आफ्नै रहन्छन्।',
                    en: 'One big family is made and each family stays a branch of it. Each keeps its own records, name, picture and admins.'),
                glyph: AppGlyph.family),
            const SizedBox(height: 16),
            JoinHeading(copy(ne: 'निजी नै रहन्छ', en: 'Stays private')),
            const SizedBox(height: 8),
            SoftCard(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final kept in preview.staysPrivate)
                    if (_private(context, kept) case final words?)
                      Padding(
                        key: Key('join-private-$kept'),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: AppIcon(words.$2, size: 20)),
                          const SizedBox(width: 12),
                          Expanded(child: JoinText(words.$1)),
                        ]),
                      ),
                ]),
              ),
            ),
            if (preview.upward) ...[
              const SizedBox(height: 12),
              JoinNote(
                  copy(
                      ne: 'एउटा पक्ष पहिले नै ठूलो परिवार हो। दुवैको हुन्छ पछि अरू शाखालाई आपत्ति जनाउन ७ दिन हुन्छ।',
                      en: 'One side is already a big family. After both say yes, the other branches have 7 days to object.'),
                  glyph: AppGlyph.clock),
            ],
            if (preview.missingGenerations > 0) ...[
              const SizedBox(height: 12),
              JoinText(
                  copy(
                      ne: 'बीचका ${context.bsNumber(preview.missingGenerations)} पुस्ता थाहा छैन।',
                      en: '${preview.missingGenerations} generations in between are not known.'),
                  muted: true),
            ],
            const SizedBox(height: 20),
            if (join.canApprove)
              FamilyPrimaryButton(
                  buttonKey: const Key('join-approve'),
                  label: copy(ne: 'हुन्छ, जोडौँ', en: 'Yes, join'),
                  onPressed: page.busy
                      ? null
                      : () => answer(() => server.act(join.id, 'approve'))),
            if (join.canApprove && join.canCancel) ...[
              const SizedBox(height: 10),
              FamilySecondaryButton(
                  buttonKey: const Key('join-preview-no'),
                  refusal: true,
                  label: copy(ne: 'हुँदैन', en: 'No'),
                  onPressed: page.busy
                      ? null
                      : () => answer(() => server.act(join.id, 'cancel'))),
            ],
            if (!join.canApprove)
              FamilySecondaryButton(
                  buttonKey: const Key('join-preview-done'),
                  label: copy(ne: 'ठीक छ', en: 'Done'),
                  onPressed: () => Navigator.pop(context)),
          ];
        },
      );

  (String, AppGlyph)? _private(BuildContext context, String kept) {
    final copy = context.launchText;
    return switch (kept) {
      'POSTS' => (copy(ne: 'पोस्ट र फोटो जहाँ राखिएका थिए त्यहीँ रहन्छन्', en: 'Posts stay where they were shared'), AppGlyph.post),
      'CHATS' => (copy(ne: 'परिवारको कुराकानी', en: 'Family chats'), AppGlyph.chat),
      'PHONES' => (copy(ne: 'फोन नम्बर', en: 'Phone numbers'), AppGlyph.phone),
      'PRIVATE_BRANCHES' => (copy(ne: 'निजी राखिएका शाखा', en: 'Branches kept private'), AppGlyph.lock),
      _ => null,
    };
  }
}
