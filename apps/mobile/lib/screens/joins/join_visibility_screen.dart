import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'join_parts.dart';

/// Own, close and far: what each part of a big family sees (decisions 27, 32).
class JoinVisibilityScreen extends StatelessWidget {
  const JoinVisibilityScreen({super.key, required this.api, this.familyId});

  final GenealogyApiService api;
  final String? familyId;

  Future<(Family, FamilyGroup?)> _load() async {
    final family = await joinFamily(api, familyId);
    return (family, await JoinApi(api, family.id).group());
  }

  @override
  Widget build(BuildContext context) => JoinPage<(Family, FamilyGroup?)>(
        api: api,
        title: context.launchText(ne: 'कसले के देख्छ', en: 'Who can see what'),
        load: _load,
        builder: (context, data, page) {
          final copy = context.launchText;
          final nepali = context.usesNepali;
          final families = data.$2?.families ?? const <JoinFamilyName>[];
          String? of(String closeness) {
            final found = families.where((f) => f.closeness == closeness).toList();
            return found.isEmpty ? null : joinFamilies(found, nepali);
          }

          Widget part(String key, String title, String? who, List<(AppGlyph, String)> lines) =>
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SoftCard(
                  key: Key('join-sees-$key'),
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      JoinHeading(title),
                      if (who != null) JoinText(who, muted: true),
                      const SizedBox(height: 8),
                      for (final (glyph, words) in lines)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: AppIcon(glyph, size: 20)),
                            const SizedBox(width: 12),
                            Expanded(child: JoinText(words)),
                          ]),
                        ),
                    ]),
                  ),
                ),
              );

          return [
            part('own', copy(ne: 'आफ्नै परिवार', en: 'Your own family'), of('OWN'), [
              (AppGlyph.eye, copy(ne: 'सबै कुरा आजको जस्तै', en: 'Everything as it is today')),
            ]),
            part('close', copy(ne: 'नजिकका शाखा', en: 'Close branches'), of('CLOSE'), [
              (AppGlyph.eye, copy(ne: 'नाम, फोटो र पारिवारिक कार्यक्रम', en: 'Names, photos and family events')),
              (AppGlyph.eyeOff, copy(ne: 'पोस्ट र कुराकानी देखिँदैन', en: 'Posts and chats are not shown')),
            ]),
            part('far', copy(ne: 'टाढाका शाखा', en: 'Far branches'), of('FAR'), [
              (AppGlyph.eye, copy(ne: 'नाम र वंशवृक्षमा ठाउँ मात्र', en: 'Only names and the place in the tree')),
              (AppGlyph.eyeOff, copy(ne: 'फोटो र कार्यक्रम देखिँदैन', en: 'Photos and events are not shown')),
            ]),
            JoinNote(
                copy(
                    ne: 'नजिक भन्नाले एउटै साझा पुर्खा, आमा वा बुबाबाट जोडिएका परिवार। निजी शाखा निजी नै रहन्छन्। फोन नम्बर हरेकले आफ्नै लागि आफैँ तय गर्नुहुन्छ।',
                    en: 'Close means families joined through the same ancestor, mother or father. Private branches stay private. Each person decides about their own phone number.'),
                glyph: AppGlyph.lock),
            const SizedBox(height: 12),
            JoinText(
                copy(
                    ne: 'सबै शाखाको एउटै वंशवृक्ष र शाखाबीचका कार्यक्रम पछि आउनेछन्।',
                    en: 'One tree of all branches, and events between branches, will come later.'),
                muted: true),
          ];
        },
      );
}
