import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import 'join_parts.dart';

/// The two records of the shared ancestor beside each other. A difference is
/// said quietly; both records stay as they are.
class JoinCompareScreen extends StatelessWidget {
  const JoinCompareScreen(
      {super.key, required this.api, required this.joinId, this.familyId});

  final GenealogyApiService api;
  final String joinId;
  final String? familyId;

  Future<(Family, JoinCompare)> _load() async {
    final family = await joinFamily(api, familyId);
    return (family, await JoinApi(api, family.id).compare(joinId));
  }

  @override
  Widget build(BuildContext context) => JoinPage<(Family, JoinCompare)>(
        api: api,
        title: context.launchText(ne: 'दुई विवरण', en: 'The two records'),
        load: _load,
        builder: (context, data, page) {
          final found = data.$2;
          final copy = context.launchText;
          final nepali = context.usesNepali;
          final mine = found.mine, theirs = found.theirs;
          String notWritten() => copy(ne: 'लेखिएको छैन', en: 'Not written');
          String name(AncestorRecord r) =>
              r.name(nepali).isEmpty ? notWritten() : r.name(nepali);
          String gender(AncestorRecord r) => switch (r.gender) {
                'MALE' => copy(ne: 'पुरुष', en: 'Man'),
                'FEMALE' => copy(ne: 'महिला', en: 'Woman'),
                'OTHER' => copy(ne: 'अन्य', en: 'Other'),
                _ => notWritten(),
              };
          // The year as recorded; never worked out from the other calendar.
          String year(int? bs, int? ad, AncestorRecord r) {
            if (!r.deceased) return copy(ne: 'देखाइँदैन', en: 'Not shown');
            if (bs != null && (nepali || ad == null)) {
              return '${context.bsNumber(bs)} ${copy(ne: 'वि.सं.', en: 'BS')}';
            }
            if (ad != null) {
              return '${context.bsNumber(ad)} ${copy(ne: 'ई.सं.', en: 'AD')}';
            }
            return notWritten();
          }

          String living(AncestorRecord r) => r.deceased
              ? copy(ne: 'स्वर्गीय', en: 'Has passed away')
              : copy(ne: 'जीवित', en: 'Living');

          final rows = <(String, String, String, String)>[
            ('name', copy(ne: 'नाम', en: 'Name'), name(mine), name(theirs)),
            ('gender', copy(ne: 'महिला वा पुरुष', en: 'Woman or man'), gender(mine), gender(theirs)),
            ('deceased', copy(ne: 'जीवित', en: 'Living'), living(mine), living(theirs)),
            if (mine.deceased || theirs.deceased) ...[
              ('birthYear', copy(ne: 'जन्म साल', en: 'Birth year'),
                  year(mine.birthYearBs, mine.birthYearAd, mine),
                  year(theirs.birthYearBs, theirs.birthYearAd, theirs)),
              ('deathYear', copy(ne: 'स्वर्गारोहण साल', en: 'Year passed away'),
                  year(mine.deathYearBs, mine.deathYearAd, mine),
                  year(theirs.deathYearBs, theirs.deathYearAd, theirs)),
            ],
          ];
          return [
            JoinHeading(
                found.differs.isEmpty
                    ? copy(ne: 'फरक देखिएन', en: 'No differences')
                    : copy(ne: 'फेरि एक पटक हेर्नुहोस्', en: 'Please look once more'),
                center: true),
            const SizedBox(height: 4),
            JoinText(
                found.differs.isEmpty
                    ? copy(ne: 'के यी उही व्यक्ति हुनुहुन्छ?', en: 'Is this the same person?')
                    : copy(
                        ne: 'केही कुरा फरक छन्। केही पनि मेटिँदैन; दुवै विवरण अलग-अलग राखिन्छन्।',
                        en: 'Some things differ. Nothing is overwritten; each record is kept separate.'),
                center: true,
                muted: true),
            const SizedBox(height: 16),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                  child: _side(context, name(mine), copy(ne: 'तपाईंको', en: 'Yours'))),
              const SizedBox(width: 12),
              Expanded(
                  child: _side(context, name(theirs), copy(ne: 'उहाँहरूको', en: 'Theirs'))),
            ]),
            const GoldLine(),
            for (final (field, label, a, b) in rows)
              _Row(field: field, label: label, mine: a, theirs: b, differs: found.differs.contains(field)),
            _Row(
                field: 'spouses',
                label: copy(ne: 'श्रीमान् वा श्रीमती', en: 'Husbands or wives'),
                differs: found.differs.contains('spouses')),
            const SizedBox(height: 8),
            FamilyPrimaryButton(
                buttonKey: const Key('join-compare-done'),
                label: copy(ne: 'ठीक छ', en: 'Done'),
                onPressed: () => Navigator.pop(context)),
          ];
        },
      );

  Widget _side(BuildContext context, String name, String whose) => Column(children: [
        HeritageAvatar(name: name, size: 64, decorative: true),
        const SizedBox(height: 6),
        Text(whose, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
      ]);
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.field,
      required this.label,
      required this.differs,
      this.mine,
      this.theirs});
  final String field, label;
  final String? mine, theirs;
  final bool differs;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final large = usesLargeFamilyText(context);
    final verdict = differs
        ? copy(ne: 'अलग राखिन्छ', en: 'Kept separate')
        : copy(ne: 'उस्तै', en: 'Same');
    Widget value(String whose, String text) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(whose,
                  style: theme.bodySmall?.copyWith(color: context.colors.muted)),
              Text(text, style: theme.bodyLarge),
            ]);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SoftCard(
          key: Key('join-row-$field'),
          margin: EdgeInsets.zero,
          color: differs ? context.colors.softPeach : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(label, style: theme.titleMedium),
                    Text(verdict,
                        style: theme.bodyMedium?.copyWith(
                            color: differs ? context.colors.text : context.colors.green,
                            fontWeight: FontWeight.w600)),
                  ]),
              if (mine != null) ...[
                const SizedBox(height: 6),
                if (large) ...[
                  value(copy(ne: 'तपाईंको', en: 'Yours'), mine!),
                  const SizedBox(height: 6),
                  value(copy(ne: 'उहाँहरूको', en: 'Theirs'), theirs!),
                ] else
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: value(copy(ne: 'तपाईंको', en: 'Yours'), mine!)),
                    const SizedBox(width: 12),
                    Expanded(child: value(copy(ne: 'उहाँहरूको', en: 'Theirs'), theirs!)),
                  ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
