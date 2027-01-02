import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import 'big_family_screen.dart';
import 'join_compare_screen.dart';
import 'join_parts.dart';
import 'join_preview_screen.dart';
import 'join_separate_screen.dart';
import 'joins_screen.dart';

/// One join: where it stands, whose yes it waits for, and what can be done.
class JoinDetailScreen extends StatelessWidget {
  const JoinDetailScreen(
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
        title: context.launchText(ne: 'परिवार जोड्ने अनुरोध', en: 'Joining request'),
        load: _load,
        builder: (context, data, page) => _page(context, data.$1, data.$2, page),
      );

  List<Widget> _page(BuildContext context, Family family, FamilyJoin join,
      JoinPageState<(Family, FamilyJoin)> page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final server = JoinApi(api, family.id);
    final other = joinOtherName(context, join);

    Future<void> act(String what,
        {required String title, required String body, required String yes}) async {
      if (!await askJoin(context, title: title, body: body, yes: yes)) return;
      await page.run(() => server.act(join.id, what));
    }

    Widget button(String key, String label, VoidCallback onPressed,
            {bool primary = false, bool quiet = false}) =>
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: primary
              ? FamilyPrimaryButton(
                  buttonKey: Key(key), label: label, onPressed: page.busy ? null : onPressed)
              : quiet
                  ? FamilyTertiaryButton(
                      buttonKey: Key(key), label: label, onPressed: page.busy ? null : onPressed)
                  : FamilySecondaryButton(
                      buttonKey: Key(key), label: label, onPressed: page.busy ? null : onPressed),
        );

    final (words, glyph) = _words(context, join);
    return [
      JoinFace(other,
          line: joinStatusLine(context, join),
          photo: join.otherFamilies.isEmpty ? const UnnamedFamily() : null),
      const GoldLine(),
      JoinNote(words, glyph: glyph, warm: join.needsMe),
      if (join.hasWarnings && join.comparable) ...[
        const SizedBox(height: 10),
        JoinNote(
            copy(
                ne: 'दुई विवरणमा केही कुरा फरक छन्। अलग-अलग नै राखिन्छन्।',
                en: 'Some things differ between the two records. Each stays as it is.'),
            glyph: AppGlyph.warning),
      ],
      if (join.missingGenerations > 0) ...[
        const SizedBox(height: 10),
        JoinText(
            copy(
                ne: 'बीचका ${context.bsNumber(join.missingGenerations)} पुस्ता थाहा छैन।',
                en: '${join.missingGenerations} generations in between are not known.'),
            muted: true),
      ],
      // Both sides' yes, once the two records may be looked at.
      if (const {JoinStatus.compared, JoinStatus.waitingB}.contains(join.status) &&
          join.side != null) ...[
        const SizedBox(height: 16),
        SoftCard(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _yes(context, family.name(nepali), join.approvedByMySide),
              const SizedBox(height: 12),
              _yes(context, other, join.approvedByOtherSide),
            ]),
          ),
        ),
      ],
      const SizedBox(height: 10),
      if (join.canConsentToCompare) ...[
        button('join-consent-yes',
            copy(ne: 'हुन्छ, मिलाएर हेरौँ', en: 'Yes, compare them'),
            () => page.run(() => server.consent(join.id, true)),
            primary: true),
        button('join-consent-no',
            copy(ne: 'होइन, निम्तो फिर्ता लिनुहोस्', en: 'No, take the invitation back'),
            () async {
          if (await askJoin(context,
              title: copy(ne: 'निम्तो फिर्ता लिने?', en: 'Take the invitation back?'),
              body: copy(
                  ne: 'अर्को परिवारले केही देख्ने छैन।',
                  en: 'The other family will see nothing.'),
              yes: copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))) {
            await page.run(() => server.consent(join.id, false));
          }
        }, quiet: true),
      ],
      if (join.canApprove)
        button('join-see-preview',
            copy(ne: 'के जोडिन्छ, हेरेर जवाफ दिनुहोस्', en: 'See what joins, then answer'),
            () => page.open(JoinPreviewScreen(api: api, joinId: join.id, familyId: family.id)),
            primary: true),
      if (join.comparable && join.status != JoinStatus.active && join.status != JoinStatus.separating) ...[
        button('join-see-compare',
            copy(ne: 'दुई विवरण हेर्नुहोस्', en: 'See the two records'),
            () => page.open(JoinCompareScreen(api: api, joinId: join.id, familyId: family.id))),
        if (!join.canApprove)
          button('join-see-preview',
              copy(ne: 'के जोडिन्छ, हेर्नुहोस्', en: 'See what will join'),
              () => page.open(JoinPreviewScreen(api: api, joinId: join.id, familyId: family.id))),
      ],
      if (join.canObject)
        button('join-object', copy(ne: 'आपत्ति जनाउनुहोस्', en: 'Object'),
            () => act('object',
                title: copy(ne: 'यो जोड रोक्ने?', en: 'Stop this joining?'),
                body: copy(
                    ne: 'तपाईंको आपत्तिले यी परिवार जोडिने छैनन्।',
                    en: 'With your objection these families will not be joined.'),
                yes: copy(ne: 'आपत्ति जनाउनुहोस्', en: 'Object')),
            primary: true),
      if (join.status == JoinStatus.active || join.status == JoinStatus.separating)
        button('join-open-big', copy(ne: 'ठूलो परिवार हेर्नुहोस्', en: 'See the big family'),
            () => page.open(BigFamilyScreen(api: api, familyId: family.id))),
      if (join.canSeparate)
        button('join-separate', copy(ne: 'छुट्टिने', en: 'Separate'),
            () => page.open(JoinSeparateScreen(api: api, joinId: join.id, familyId: family.id)),
            quiet: true),
      if (join.canCancelSeparation)
        button('join-cancel-separation',
            copy(ne: 'परिवार सँगै राख्नुहोस्', en: 'Keep the families together'),
            () => page.run(() => server.act(join.id, 'cancel-separation')),
            primary: true),
      if (join.canCancel)
        button('join-cancel',
            join.canApprove
                ? copy(ne: 'हुँदैन', en: 'No')
                : join.side == 'A'
                    ? copy(ne: 'अनुरोध फिर्ता लिनुहोस्', en: 'Take the request back')
                    : copy(ne: 'अनुरोध रोक्नुहोस्', en: 'Stop this request'),
            () => act('cancel',
                title: copy(ne: 'यो अनुरोध बन्द गर्ने?', en: 'End this request?'),
                body: copy(
                    ne: 'कुनै परिवार जोडिने छैन। पछि नयाँ निम्तो पठाउन सकिन्छ।',
                    en: 'No family is joined. A new invitation can be sent later.'),
                yes: copy(ne: 'बन्द गर्नुहोस्', en: 'End it')),
            quiet: true),
    ];
  }

  Widget _yes(BuildContext context, String name, bool said) {
    final words = said
        ? context.launchText(ne: 'हुन्छ भन्नुभयो', en: 'Said yes')
        : context.launchText(ne: 'जवाफ आउन बाँकी', en: 'Not answered yet');
    return MergeSemantics(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
            padding: const EdgeInsets.only(top: 3),
            child: AppIcon(said ? AppGlyph.done : AppGlyph.waiting, size: 20)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: Theme.of(context).textTheme.titleMedium),
            Text(words, style: Theme.of(context).textTheme.bodyMedium),
          ]),
        ),
      ]),
    );
  }

  (String, AppGlyph) _words(BuildContext context, FamilyJoin join) {
    final copy = context.launchText;
    return switch (join.status) {
      JoinStatus.asked => join.canConsentToCompare
          ? (
              copy(
                  ne: 'अर्को परिवारले आफ्नो वंशवृक्षबाट पुर्खा छान्यो। दुई विवरण मिलाएर हेर्न तपाईं पनि हुन्छ भन्नुहोस्।',
                  en: 'The other family picked the ancestor in their tree. Say yes too, and the two records can be compared.'),
              AppGlyph.bell
            )
          : (
              copy(
                  ne: '${joinDate(context, join.expiresAt)} सम्म जवाफ पर्खिन्छ। अहिलेसम्म कुनै परिवारले अर्काको केही देख्दैन।',
                  en: 'Waiting for an answer until ${joinDate(context, join.expiresAt)}. Neither family sees anything of the other yet.'),
              AppGlyph.waiting
            ),
      JoinStatus.compared || JoinStatus.waitingB => (
          join.canApprove
              ? copy(
                  ne: 'के जोडिन्छ र के निजी रहन्छ हेरेर हुन्छ वा हुँदैन भन्नुहोस्।',
                  en: 'Look at what joins and what stays private, then answer yes or no.')
              : copy(
                  ne: 'दुवै परिवारले हुन्छ नभनेसम्म केही जोडिँदैन।',
                  en: 'Nothing joins until both families say yes.'),
          join.canApprove ? AppGlyph.bell : AppGlyph.waiting
        ),
      JoinStatus.objecting when join.canObject => (
          copy(
              ne: 'तपाईंको शाखाले ${joinDate(context, join.objectionDeadline)} सम्म आपत्ति जनाउन सक्छ। आपत्ति नआए परिवार जोडिन्छन्।',
              en: 'Your branch can object until ${joinDate(context, join.objectionDeadline)}. If nobody does, the families are joined.'),
          AppGlyph.clock
        ),
      JoinStatus.objecting => (
          copy(
              ne: 'अर्का शाखाले ${joinDate(context, join.objectionDeadline)} सम्म आपत्ति जनाउन सक्छन्। आपत्ति नआए परिवार जोडिन्छन्।',
              en: 'Other branches can object until ${joinDate(context, join.objectionDeadline)}. If none does, the families are joined.'),
          AppGlyph.clock
        ),
      JoinStatus.active => (
          copy(
              ne: 'यी परिवार एउटै ठूलो परिवारका शाखा हुन्।',
              en: 'These families are branches of one big family.'),
          AppGlyph.done
        ),
      JoinStatus.separating => (
          copy(
              ne: '${joinDate(context, join.separatesAt)} मा छुट्टिन्छन्। त्यसअघि यो रद्द गर्न सकिन्छ। केही मेटिँदैन।',
              en: 'The families separate on ${joinDate(context, join.separatesAt)}. Until then this can be cancelled. Nothing is deleted.'),
          AppGlyph.clock
        ),
      JoinStatus.separated => (
          copy(
              ne: 'परिवार छुट्टिएका छन्। दुवैको विवरण जस्ताको तस्तै छ।',
              en: 'The families are apart. Both keep their records as they were.'),
          AppGlyph.info
        ),
      JoinStatus.declined => (
          copy(ne: 'एक पक्षले हुँदैन भन्यो। केही जोडिएन।', en: 'One side said no. Nothing was joined.'),
          AppGlyph.info
        ),
      JoinStatus.objected => (
          copy(
              ne: 'अर्को शाखाले आपत्ति जनायो। केही जोडिएन।',
              en: 'Another branch objected. Nothing was joined.'),
          AppGlyph.info
        ),
      JoinStatus.withdrawn => (
          copy(ne: 'यो अनुरोध फिर्ता लिइयो।', en: 'This request was taken back.'),
          AppGlyph.info
        ),
      JoinStatus.expired => (
          copy(
              ne: 'निम्तोको म्याद सकियो। नयाँ निम्तो पठाउनुहोस्।',
              en: 'The invitation ran out. Send a new one.'),
          AppGlyph.info
        ),
      JoinStatus.unknown => (
          copy(
              ne: 'यसको अवस्था यो एपले चिन्दैन। एप नयाँ बनाउनुहोस्।',
              en: 'This app does not know this state. Please update the app.'),
          AppGlyph.info
        ),
    };
  }
}
