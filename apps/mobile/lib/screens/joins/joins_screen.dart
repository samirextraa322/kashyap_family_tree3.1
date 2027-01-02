import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import 'big_family_screen.dart';
import 'join_answer_screen.dart';
import 'join_detail_screen.dart';
import 'join_parts.dart';
import 'join_start_screen.dart';

const joinTitleNe = 'साझा पुर्खाबाट जोड्नुहोस्';
const joinTitleEn = 'Join through a shared ancestor';

/// Where a family stands, in a few words.
String joinStatusLine(BuildContext context, FamilyJoin join) {
  final copy = context.launchText;
  return switch (join.status) {
    JoinStatus.asked => join.canConsentToCompare
        ? copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your answer')
        : copy(ne: 'अर्को परिवारको जवाफ पर्खँदै', en: 'Waiting for the other family'),
    JoinStatus.compared || JoinStatus.waitingB => join.canApprove
        ? copy(ne: 'तपाईंको जवाफ चाहिएको', en: 'Needs your answer')
        : copy(ne: 'अर्को परिवारको हुन्छ पर्खँदै', en: 'Waiting for their yes'),
    JoinStatus.objecting => join.canObject
        ? copy(ne: 'आपत्ति भए भन्न सक्नुहुन्छ', en: 'You may object')
        : copy(ne: '७ दिन पर्खँदै', en: 'Waiting seven days'),
    JoinStatus.active => copy(ne: 'जोडिएको', en: 'Joined'),
    JoinStatus.separating => copy(ne: 'छुट्टिने क्रममा', en: 'Separating'),
    JoinStatus.separated => copy(ne: 'छुट्टिएको', en: 'Separated'),
    JoinStatus.declined => copy(ne: 'हुँदैन भनिएको', en: 'Answered no'),
    JoinStatus.objected => copy(ne: 'आपत्तिले रोकिएको', en: 'Stopped by an objection'),
    JoinStatus.withdrawn => copy(ne: 'फिर्ता लिइएको', en: 'Taken back'),
    JoinStatus.expired => copy(ne: 'म्याद सकिएको', en: 'Time ran out'),
    JoinStatus.unknown => copy(ne: 'अवस्था थाहा भएन', en: 'Not known'),
  };
}

/// Who is on the other side; the server names nobody until both agreed.
String joinOtherName(BuildContext context, FamilyJoin join) =>
    join.otherFamilies.isEmpty
        ? context.launchText(ne: 'अर्को परिवार', en: 'The other family')
        : joinFamilies(join.otherFamilies, context.usesNepali);

/// Start, answer and follow the joins of one family.
class JoinsScreen extends StatelessWidget {
  const JoinsScreen({super.key, required this.api, this.familyId});

  final GenealogyApiService api;
  final String? familyId;

  Future<(Family, List<FamilyJoin>)> _load() async {
    final family = await joinFamily(api, familyId);
    final joins = mayJoinFamilies(family)
        ? await JoinApi(api, family.id).joins()
        : <FamilyJoin>[];
    return (family, joins);
  }

  @override
  Widget build(BuildContext context) => JoinPage<(Family, List<FamilyJoin>)>(
        api: api,
        title: context.launchText(ne: joinTitleNe, en: joinTitleEn),
        load: _load,
        builder: (context, data, page) {
          final (family, joins) = data;
          final copy = context.launchText;
          final admin = mayJoinFamilies(family);
          final live = joins.where((j) => !j.status.over).toList()
            ..sort((a, b) => (b.needsMe ? 1 : 0) - (a.needsMe ? 1 : 0));
          final over = joins.where((j) => j.status.over).toList();
          Widget row(FamilyJoin join) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SoftCard(
                  margin: EdgeInsets.zero,
                  color: join.needsMe ? context.colors.softPeach : null,
                  clipBehavior: Clip.antiAlias,
                  child: LinkRow(
                    key: Key('join-row-${join.id}'),
                    glyph: join.needsMe ? AppGlyph.bell : AppGlyph.people,
                    title: joinOtherName(context, join),
                    subtitle: joinStatusLine(context, join),
                    onTap: () => page.open(JoinDetailScreen(
                        api: api, joinId: join.id, familyId: family.id)),
                  ),
                ),
              );
          return [
            JoinText(copy(
                ne: 'दुई परिवारको कुनै एउटै पुर्खा भए, महिला वा पुरुष, दुवै परिवार एउटा ठूलो परिवारका शाखा बन्न सक्छन्। कसैको विवरण मिसिँदैन।',
                en: 'When two families have the same ancestor, a woman or a man, both can become branches of one big family. Nobody’s records are mixed together.')),
            const SizedBox(height: 16),
            if (admin) ...[
              FamilyPrimaryButton(
                buttonKey: const Key('join-start'),
                label: copy(ne: 'निम्तो बनाउनुहोस्', en: 'Make an invitation'),
                onPressed: () => page.open(
                    JoinStartScreen(api: api, familyId: family.id)),
              ),
              const SizedBox(height: 10),
              FamilySecondaryButton(
                buttonKey: const Key('join-have'),
                label: copy(ne: 'मसँग निम्तो छ', en: 'I have an invitation'),
                onPressed: () => page.open(
                    JoinAnswerScreen(api: api, familyId: family.id)),
              ),
            ] else
              JoinNote(copy(
                  ne: 'परिवार जोड्ने काम परिवार प्रमुख वा व्यवस्थापकले गर्नुहुन्छ।',
                  en: 'The owner or an admin of the family does the joining.')),
            const GoldLine(),
            SoftCard(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: LinkRow(
                key: const Key('join-big-family'),
                glyph: AppGlyph.family,
                title: copy(ne: 'ठूलो परिवार', en: 'Big family'),
                subtitle: copy(
                    ne: 'शाखा, नाम र फोटो', en: 'Branches, name and picture'),
                onTap: () =>
                    page.open(BigFamilyScreen(api: api, familyId: family.id)),
              ),
            ),
            if (live.isNotEmpty) ...[
              const SizedBox(height: 24),
              JoinHeading(copy(ne: 'चलिरहेका', en: 'Going on')),
              const SizedBox(height: 8),
              ...live.map(row),
            ],
            if (over.isNotEmpty) ...[
              const SizedBox(height: 24),
              JoinHeading(copy(ne: 'पुराना', en: 'Earlier')),
              const SizedBox(height: 8),
              ...over.map(row),
            ],
          ];
        },
      );
}
