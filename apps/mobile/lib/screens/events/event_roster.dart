import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/event_party_size.dart';
import '../../widgets/look/app_icon.dart';

/// The server's groups, in the order a host cares about them.
enum RosterGroup {
  going('GOING'),
  maybe('MAYBE'),
  awaiting('INVITED'),
  declined('DECLINED');

  const RosterGroup(this.code);
  final String code;

  /// [over]: the event's day has passed or it was cancelled, so the words say
  /// what people had answered and ask for nothing.
  String label(BuildContext context, {required bool over}) {
    final copy = context.launchText;
    return switch (this) {
      going => over
          ? copy(ne: 'आउने भन्नुभएको', en: 'Said going')
          : copy(ne: 'आउने', en: 'Going'),
      maybe => over
          ? copy(ne: 'सम्भवतः भन्नुभएको', en: 'Said maybe')
          : copy(ne: 'सम्भवतः', en: 'Maybe'),
      awaiting => over
          ? copy(ne: 'जवाफ आएन', en: 'Did not reply')
          : copy(ne: 'जवाफ बाँकी', en: 'Not replied'),
      declined => over
          ? copy(ne: 'आउन नसक्ने भन्नुभएको', en: 'Said can’t come')
          : copy(ne: 'आउन नसक्ने', en: 'Can’t come'),
    };
  }
}

/// The server writes this word when it may not show a person's name.
const _hiddenName = 'Member';

class RosterPerson {
  const RosterPerson({
    this.personId,
    required this.name,
    this.nameNepali,
    this.nameEnglish,
    this.photoVersion,
    required this.group,
    required this.hasApp,
    this.answeredBy,
    this.answeredByNepali,
    this.answeredByEnglish,
    this.answeredByMe = false,
    this.canAnswerFor = false,
    this.partySize,
    this.answeredForOldTime = false,
  });

  /// Answered before the time was changed.
  final bool answeredForOldTime;

  final String? personId;

  /// Null when the name is not shown to this account.
  final String? name;
  final String? nameNepali;
  final String? nameEnglish;
  final String? photoVersion;
  final RosterGroup group;
  final bool hasApp;

  /// Set when someone else answered; empty when that name is not shown.
  final String? answeredBy;
  final String? answeredByNepali;
  final String? answeredByEnglish;
  final bool answeredByMe;
  final bool canAnswerFor;
  final int? partySize;

  String? displayNameFor(BuildContext context) {
    final preferred = context.usesNepali ? nameNepali : nameEnglish;
    final fallback = context.usesNepali ? nameEnglish : nameNepali;
    final chosen = (preferred ?? fallback ?? name)?.trim();
    if (chosen == null || chosen.isEmpty || chosen == _hiddenName) return null;
    return chosen;
  }

  String? answeredByFor(BuildContext context) {
    if (answeredBy == null) return null;
    final preferred = context.usesNepali ? answeredByNepali : answeredByEnglish;
    final fallback = context.usesNepali ? answeredByEnglish : answeredByNepali;
    final chosen = (preferred ?? fallback ?? answeredBy)?.trim();
    if (chosen == null || chosen.isEmpty || chosen == _hiddenName) return '';
    return chosen;
  }
}

class EventRoster {
  EventRoster._(
    this.people, {
    this.askPartySize = false,
    this.peopleComing = 0,
    this.partyReplies = 0,
    this.possibleDoubleCount = false,
  });

  factory EventRoster.fromJson(Map<String, dynamic> json) {
    String? shown(Object? value) =>
        value is String && value.trim().isNotEmpty && value != _hiddenName
            ? value.trim()
            : null;
    int? validCount(Object? value) =>
        value is num && value.toInt() >= 1 && value.toInt() <= 20
            ? value.toInt()
            : null;
    final people = [
      for (final row in (json['people'] as List).cast<Map>())
        RosterPerson(
          personId: shown(row['personId']),
          name: shown(row['displayName']),
          nameNepali: shown(row['displayNameNepali']),
          nameEnglish: shown(row['displayNameEnglish']),
          photoVersion: shown(row['photoVersion']),
          group: RosterGroup.values.firstWhere(
              (group) => group.code == row['response'],
              orElse: () => RosterGroup.awaiting),
          hasApp: row['hasApp'] == true,
          answeredBy: row['proxyByName'] is String
              ? shown(row['proxyByName']) ?? ''
              : null,
          answeredByNepali: shown(row['proxyByNameNepali']),
          answeredByEnglish: shown(row['proxyByNameEnglish']),
          answeredByMe: row['answeredByMe'] == true,
          canAnswerFor: row['canAnswerFor'] == true,
          partySize: validCount(row['partySize']),
          answeredForOldTime: row['answeredForOldTime'] == true,
        ),
    ];
    final counts = json['counts'] is Map ? json['counts'] as Map : const {};
    final partyReplies =
        counts['partyReplies'] is num ? (counts['partyReplies'] as num).toInt() : 0;
    final peopleComing =
        counts['peopleComing'] is num ? (counts['peopleComing'] as num).toInt() : 0;
    final possibleDoubleCount = counts['possibleDoubleCount'] == true;
    final askPartySize = json['askPartySize'] == true;
    // The server's order (by name) is kept; unnamed people go last.
    return EventRoster._(
      [
        ...people.where((person) => person.name != null),
        ...people.where((person) => person.name == null),
      ],
      askPartySize: askPartySize,
      peopleComing: peopleComing,
      partyReplies: partyReplies,
      possibleDoubleCount: possibleDoubleCount,
    );
  }

  final List<RosterPerson> people;
  final bool askPartySize;
  final int peopleComing;
  final int partyReplies;
  final bool possibleDoubleCount;

  bool get showsPartyCounts => askPartySize || partyReplies > 0;

  int get total => people.length;

  List<RosterPerson> of(RosterGroup group) =>
      [for (final person in people) if (person.group == group) person];
}

String rosterTitle(BuildContext context, {required bool over}) => over
    ? context.launchText(
        ne: 'को-को आउने भन्नुभएको थियो', en: 'Who said they would come')
    : context.launchText(ne: 'को-को आउँदै हुनुहुन्छ', en: 'Who’s coming');

/// The words beside the large number of people who answered "going".
String rosterGoingWords(BuildContext context, int going, {required bool over}) {
  final copy = context.launchText;
  if (over) {
    return copy(ne: 'जनाले आउने भन्नुभएको थियो', en: 'said they would come');
  }
  return copy(
      ne: 'जना आउँदै हुनुहुन्छ',
      en: going == 1 ? 'person is coming' : 'people are coming');
}

String rosterNumber(BuildContext context, int value) =>
    localDigits('$value', nepali: context.usesNepali);

/// Plain text for WhatsApp or any chat: the names under each group.
String rosterShareText(
  BuildContext context,
  EventRoster roster, {
  required String title,
  required String dateLine,
  required bool over,
}) {
  final copy = context.launchText;
  final out = StringBuffer('*$title*\n$dateLine\n');
  if (roster.showsPartyCounts && roster.partyReplies > 0) {
    out.write(
        '${EventPartyTotalBanner.formatTotalLine(context, peopleComing: roster.peopleComing, partyReplies: roster.partyReplies)}\n');
  }
  for (final group in RosterGroup.values) {
    final people = roster.of(group);
    if (people.isEmpty) continue;
    out.write(
        '\n*${group.label(context, over: over)} (${rosterNumber(context, people.length)})*\n');
    var unnamed = 0, line = 0;
    for (final person in people) {
      if (person.name == null) {
        unnamed++;
      } else {
        final count = group == RosterGroup.going && person.partySize != null
            ? ' (${rosterNumber(context, person.partySize!)})'
            : '';
        out.write(
            '${rosterNumber(context, ++line)}. ${person.displayNameFor(context)}$count\n');
      }
    }
    if (unnamed > 0) {
      final count = rosterNumber(context, unnamed);
      out.write(copy(
          ne: '+ $count जना (नाम देखाइएको छैन)\n',
          en: '+ $count more (name not shown)\n'));
    }
  }
  return out.toString().trimRight();
}

/// The host's summary on the event page; the whole card opens the full list.
/// With no [roster] it shows loading, or the failure with a way to retry.
class EventRosterCard extends StatelessWidget {
  const EventRosterCard(
      {super.key,
      required this.roster,
      required this.failed,
      required this.over,
      required this.onOpen,
      required this.onRetry});

  final EventRoster? roster;
  final bool failed, over;
  final VoidCallback? onOpen, onRetry;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final data = roster;
    final going = data?.of(RosterGroup.going).length ?? 0;
    String small(int count, {required String ne, required String en}) =>
        '${rosterNumber(context, count)} ${copy(ne: ne, en: en)}';
    return Card(
      key: const ValueKey('detail-roster'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: MergeSemantics(
        child: Semantics(
          button: data != null || failed,
          child: InkWell(
            onTap: data != null
                ? onOpen
                : failed
                    ? onRetry
                    : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      AppIcon(AppGlyph.people,
                          size: 24, color: context.colors.accent),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(rosterTitle(context, over: over),
                              style: theme.textTheme.titleMedium)),
                      if (data != null)
                        Icon(Icons.chevron_right,
                            color: context.colors.muted),
                    ]),
                    const SizedBox(height: 8),
                    if (data != null) ...[
                      RosterHeadCount(going: going, over: over),
                      if (data.showsPartyCounts) ...[
                        const SizedBox(height: 6),
                        EventPartyTotalBanner(
                          peopleComing: data.peopleComing,
                          partyReplies: data.partyReplies,
                          possibleDoubleCount: data.possibleDoubleCount,
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                          [
                            small(data.of(RosterGroup.maybe).length,
                                ne: 'सम्भवतः', en: 'maybe'),
                            small(data.of(RosterGroup.declined).length,
                                ne: 'आउन नसक्ने', en: 'can’t come'),
                            small(data.of(RosterGroup.awaiting).length,
                                ne: over ? 'जवाफ आएन' : 'जवाफ बाँकी',
                                en: over ? 'did not reply' : 'not replied'),
                          ].join(' · '),
                          style: theme.textTheme.bodyMedium),
                    ] else if (failed)
                      Text(
                          copy(
                              ne: 'सूची लोड हुन सकेन। फेरि प्रयास गर्न थिच्नुहोस्।',
                              en: 'Could not load the list. Tap to try again.'),
                          style: theme.textTheme.bodyMedium)
                    else
                      const LinearProgressIndicator(),
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The number going, large, with its words.
class RosterHeadCount extends StatelessWidget {
  const RosterHeadCount({super.key, required this.going, required this.over});

  final int going;
  final bool over;

  @override
  Widget build(BuildContext context) => Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(rosterNumber(context, going),
                style: TextStyle(
                    fontSize: 44,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    color: context.colors.accent)),
            Text(rosterGoingWords(context, going, over: over),
                style: Theme.of(context).textTheme.titleMedium),
          ]);
}
