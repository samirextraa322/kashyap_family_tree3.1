import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/post_audience.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';

/// The small mark on a person's own post.
String audienceMark(PostAudience audience, {required bool nepali}) =>
    switch (audience) {
      PostAudience.relatives => nepali ? 'आफन्त' : 'Relatives',
      PostAudience.everyone => nepali ? 'परिवारका सबै' : 'Whole family',
    };

/// Why this person cannot choose "My relatives", in one sentence.
String? audienceRefusal(String? code, {required bool nepali}) => switch (code) {
      'NOT_IN_TREE' => nepali
          ? 'तपाईं अझै वंशावलीमा जोडिनुभएको छैन, त्यसैले एपलाई तपाईंका आफन्त को हुन् थाहा छैन।'
          : 'You are not in the family tree yet, so the app does not know who your relatives are.',
      'PAGE_HIDDEN' => nepali
          ? 'तपाईंको पृष्ठ "म मात्र" मा राखिएको छ, त्यसैले आफन्तले यो पोस्ट देख्न सक्दैनन्।'
          : 'Your page is set to "Only me", so your relatives could not see this post.',
      _ => null,
    };

/// Who will see the new post; a tap opens the choice.
class NewPostAudienceLine extends StatelessWidget {
  const NewPostAudienceLine({super.key, required this.api});

  final GenealogyApiService api;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final choice = PostAudienceChoice.of(api);
    return ListenableBuilder(
      listenable: choice,
      builder: (context, _) {
        final words = switch (choice.selected) {
          PostAudience.relatives => copy(
              // Without "only": an admin may check a post.
              ne: 'तपाईंका आफन्तले यो देख्नेछन्।',
              en: 'Your relatives will see this.',
            ),
          PostAudience.everyone => copy(
              ne: 'तपाईंको परिवारले यो देख्नेछ।',
              en: 'Your family will see this.',
            ),
        };
        final text = Text(
          words,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: context.colors.muted),
        );
        if (!choice.supported) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: text,
          );
        }
        return Semantics(
          button: true,
          hint: copy(ne: 'कसले देख्ने छान्नुहोस्', en: 'Choose who sees it'),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final picked = await chooseAudience(
                context,
                api: api,
                current: choice.selected,
              );
              if (picked != null) choice.pick(picked);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: text),
                  const SizedBox(width: 4),
                  AppIcon(AppGlyph.expand,
                      size: 20, color: context.colors.muted),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Asks who may see a post. Null when closed without choosing.
Future<PostAudience?> chooseAudience(
  BuildContext context, {
  required GenealogyApiService api,
  required PostAudience current,
}) {
  final choice = PostAudienceChoice.of(api)..load().ignore();
  return showModalBottomSheet<PostAudience>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => ListenableBuilder(
      listenable: choice,
      builder: (sheet, _) {
        final copy = sheet.launchText;
        final refusal =
            audienceRefusal(choice.reason, nepali: sheet.usesNepali);
        Widget row(PostAudience audience, String title, String words,
            {bool enabled = true}) {
          final chosen = audience == current && enabled;
          return Semantics(
            selected: chosen,
            child: ListTile(
              key: ValueKey('audience-${audience.code}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              minTileHeight: 64,
              enabled: enabled,
              title: Text(title),
              // The reason stays readable when the choice itself is off.
              subtitle: Text(words,
                  style: TextStyle(color: sheet.colors.muted)),
              trailing: chosen
                  ? AppIcon(AppGlyph.check,
                      size: 24, color: sheet.colors.accent)
                  : null,
              onTap: () => Navigator.pop(sheet, audience),
            ),
          );
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    copy(ne: 'यो कसले देख्ने?', en: 'Who can see this?'),
                    style: Theme.of(sheet).textTheme.titleLarge,
                  ),
                ),
                row(
                  PostAudience.relatives,
                  copy(ne: 'मेरा आफन्त', en: 'My relatives'),
                  refusal ??
                      copy(
                        ne: 'नजिकको परिवार र आफन्त',
                        en: 'Close family and relatives',
                      ),
                  enabled: choice.canChooseRelatives,
                ),
                row(
                  PostAudience.everyone,
                  copy(ne: 'मेरो परिवारका सबै जना', en: 'Everyone in my family'),
                  copy(
                    ne: 'तपाईंको परिवारका सबै सदस्य',
                    en: 'All members of your family',
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
