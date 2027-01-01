import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/sideways_fade.dart';

/// The chips over the news. Each asks the server for its own categories.
enum CommunityFilter {
  all([], 'सबै पोस्ट', 'All posts'),
  announcements(['ANNOUNCEMENT'], 'सूचना', 'Announcements'),
  events(['COMMUNITY_PROGRAM'], 'कार्यक्रम', 'Events'),
  memories(['MEMORY'], 'सम्झना', 'Memories'),
  traditions(['RITUAL'], 'परम्परा', 'Traditions'),
  achievements(['ACHIEVEMENT'], 'उपलब्धि', 'Achievements'),
  help(['ASSISTANCE', 'MISSING_PERSON', 'PROPERTY_ROOM'], 'सहयोग', 'Help');

  const CommunityFilter(this.categories, this.ne, this.en);

  final List<String> categories;
  final String ne, en;

  bool takes(Object? category) => this == all || categories.contains(category);

  /// What a post written from this filter starts as; help is chosen by hand,
  /// as each of its kinds is checked before others see it.
  String? get writes => switch (this) {
        memories => 'MEMORY',
        traditions => 'RITUAL',
        achievements => 'ACHIEVEMENT',
        announcements => 'ANNOUNCEMENT',
        _ => null,
      };

  String empty(BuildContext context) => switch (this) {
        all => context.launchText(
            ne: 'अहिलेसम्म कुनै पोस्ट छैन। पारिवारिक समाचार लेखेर सुरु गर्नुहोस्।',
            en: 'No posts yet. Share a family update to get started.'),
        announcements => context.launchText(
            ne: 'अहिलेसम्म कुनै सूचना छैन', en: 'No announcements yet'),
        events => context.launchText(
            ne: 'अहिलेसम्म कार्यक्रमको कुनै पोस्ट छैन',
            en: 'No event posts yet'),
        memories => context.launchText(
            ne: 'अहिलेसम्म कुनै सम्झना छैन', en: 'No memories yet'),
        traditions => context.launchText(
            ne: 'अहिलेसम्म परम्पराको कुनै पोस्ट छैन', en: 'No traditions yet'),
        achievements => context.launchText(
            ne: 'अहिलेसम्म कुनै उपलब्धि छैन', en: 'No achievements yet'),
        help => context.launchText(
            ne: 'अहिले कसैले सहयोग मागेको छैन',
            en: 'No requests for help yet'),
      };
}

/// The type of a post in a word; null for ordinary talk and for a type this
/// app does not know.
String? communityTypeLabel(Object? category, {required bool nepali}) {
  final words = switch (category) {
    'ANNOUNCEMENT' => ('सूचना', 'Announcement'),
    'COMMUNITY_PROGRAM' => ('कार्यक्रम', 'Event'),
    'MEMORY' => ('सम्झना', 'Memory'),
    'RITUAL' => ('परम्परा', 'Tradition'),
    'ACHIEVEMENT' => ('उपलब्धि', 'Achievement'),
    'ASSISTANCE' => ('सहयोग', 'Help'),
    'MISSING_PERSON' => ('हराएको व्यक्ति', 'Missing person'),
    'PROPERTY_ROOM' => ('घर / कोठा', 'Property / room'),
    _ => null,
  };
  return words == null ? null : (nepali ? words.$1 : words.$2);
}

/// One row that scrolls sideways. The chosen chip is red; none has an outline.
/// A chosen one that is partly off the row comes fully into view.
class CommunityFilterChips extends StatefulWidget {
  const CommunityFilterChips(
      {super.key, required this.selected, required this.onSelected});

  final CommunityFilter selected;
  final ValueChanged<CommunityFilter> onSelected;

  @override
  State<CommunityFilterChips> createState() => _CommunityFilterChipsState();
}

class _CommunityFilterChipsState extends State<CommunityFilterChips> {
  final _row = ScrollController();
  final _chosen = GlobalKey();

  CommunityFilter get selected => widget.selected;
  ValueChanged<CommunityFilter> get onSelected => widget.onSelected;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(CommunityFilterChips old) {
    super.didUpdateWidget(old);
    if (old.selected != selected) _reveal();
  }

  @override
  void dispose() {
    _row.dispose();
    super.dispose();
  }

  /// Only this row moves, never the page under it.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final chip = _chosen.currentContext?.findRenderObject();
        if (!mounted || chip == null || !_row.hasClients) return;
        _row.position.ensureVisible(chip,
            alignment: .5,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200));
      });

  @override
  Widget build(BuildContext context) => SidewaysFade(
          child: SingleChildScrollView(
        controller: _row,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
        child: Row(children: [
          for (final (i, filter) in CommunityFilter.values.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            KeyedSubtree(
                key: filter == selected ? _chosen : null,
                child: _chip(context, filter)),
          ],
        ]),
      ));

  Widget _chip(BuildContext context, CommunityFilter filter) {
    final chosen = filter == selected;
    return Semantics(
      button: true,
      selected: chosen,
      inMutuallyExclusiveGroup: true,
      child: Material(
        key: ValueKey('community-filter-${filter.name}'),
        color: chosen ? context.colors.softPeach : context.colors.field,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: chosen ? null : () => onSelected(filter),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(context.launchText(ne: filter.ne, en: filter.en),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: chosen
                            ? context.colors.accent
                            : context.colors.text)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
