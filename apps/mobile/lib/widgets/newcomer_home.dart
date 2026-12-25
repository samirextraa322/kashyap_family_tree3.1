import 'package:flutter/material.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../screens/start/ask_to_be_added_screen.dart';
import '../screens/start/waiting_screen.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/newcomer.dart';
import '../theme/app_theme.dart';
import 'look/look_parts.dart';

/// Home for somebody not yet in the tree: what they asked for, and what the app
/// already offers while they wait. No relatives and no names are shown here.
class NewcomerHome extends StatefulWidget {
  const NewcomerHome(
      {super.key,
      required this.api,
      required this.onCalendar,
      required this.onProfile,
      this.stamp,
      this.now});

  final GenealogyApiService api;
  final VoidCallback onCalendar, onProfile;

  /// Changes when Home was refreshed, so this asks again too.
  final Object? stamp;
  final DateTime Function()? now;

  @override
  State<NewcomerHome> createState() => _NewcomerHomeState();
}

class _NewcomerHomeState extends State<NewcomerHome> {
  List<WaitingItem>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant NewcomerHome old) {
    super.didUpdateWidget(old);
    if (old.stamp != widget.stamp) _load();
  }

  Future<void> _load() async {
    final session = widget.api.pushSessionGeneration;
    try {
      final items = await widget.api.waitingToJoin();
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _items = items);
      }
    } catch (_) {
      // The rest of the page does not depend on it.
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute<Object?>(builder: (_) => page));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final now = widget.now?.call();
    final bs = BsDay.today(now);
    final items = _items;
    final first = items?.firstOrNull;
    return Column(
        key: const Key('newcomer-home'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          if (first != null)
            RowsCard(children: [
              LinkRow(
                  key: const Key('newcomer-asked'),
                  icon: Icons.hourglass_empty_rounded,
                  title: copy(ne: 'मेरो अनुरोध', en: 'What I asked'),
                  subtitle: switch (first.state) {
                    'REFUSED' => copy(
                        ne: 'स्वीकार भएन। अब के गर्ने, हेर्नुहोस्।',
                        en: 'Not accepted. See what to do next.'),
                    'EXPIRED' => copy(
                        ne: 'जवाफ आएन। अब के गर्ने, हेर्नुहोस्।',
                        en: 'No answer came. See what to do next.'),
                    'MORE_NEEDED' => copy(
                        ne: 'थप जानकारी मागिएको छ।',
                        en: 'More information was asked for.'),
                    _ => copy(
                        ne: 'जवाफ पर्खिँदै। बदल्न वा फिर्ता लिन सकिन्छ।',
                        en: 'Waiting for an answer. You can change it or take it back.'),
                  },
                  onTap: () => _open(WaitingScreen(api: widget.api))),
            ])
          else if (items != null)
            RowsCard(children: [
              LinkRow(
                  key: const Key('newcomer-ask'),
                  icon: Icons.person_add_alt,
                  title: copy(ne: 'थपिदिन अनुरोध', en: 'Ask to be added'),
                  subtitle: copy(
                      ne: 'वंशावलीमा आफू नभेटिए',
                      en: 'If you cannot find yourself in the tree'),
                  onTap: () => _open(AskToBeAddedScreen(api: widget.api))),
            ]),
          Text(
              [
                if (bs != null) context.bsDayMonth(bs),
                friendlyWeekdayDate(nepalTodayDate(now),
                    nepali: context.usesNepali),
              ].join(' · '),
              key: const Key('newcomer-today'),
              style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          RowsCard(children: [
            LinkRow(
                key: const Key('newcomer-calendar'),
                icon: Icons.calendar_month_outlined,
                title: copy(ne: 'पात्रो', en: 'Calendar'),
                subtitle: copy(
                    ne: 'नेपाली मिति र चाडपर्व',
                    en: 'Nepali dates and festivals'),
                onTap: widget.onCalendar),
            LinkRow(
                key: const Key('newcomer-profile'),
                icon: Icons.account_circle_outlined,
                title: copy(ne: 'मेरो प्रोफाइल र फोटो', en: 'My profile and photo'),
                onTap: widget.onProfile),
          ]),
          Text(
              copy(
                  ne: 'यो एपमा परिवारको वंशावली, जन्मदिन र कार्यक्रम एकै ठाउँमा हुन्छ। परिवारले पक्का गरेपछि तपाईंका लागि खुल्छ।',
                  en: 'This app keeps the family tree, birthdays and gatherings in one place. They open for you once your family confirms you.'),
              key: const Key('newcomer-what'),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: context.colors.muted)),
        ]);
  }
}
