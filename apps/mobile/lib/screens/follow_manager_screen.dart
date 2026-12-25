import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/heritage.dart';
import '../widgets/person_avatar.dart';
import '../widgets/person_finder.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';

/// Whose news the member wants to hear about.
class FollowManagerScreen extends StatefulWidget {
  const FollowManagerScreen({super.key, required this.apiService});

  final GenealogyApiService apiService;

  @override
  State<FollowManagerScreen> createState() => _FollowManagerScreenState();
}

class _FollowManagerScreenState extends State<FollowManagerScreen> {
  static const _groups = ['PARENTS', 'CHILDREN', 'SPOUSES', 'SIBLINGS'];

  List<Map<String, dynamic>> _follows = [];
  List<Map<String, dynamic>> _branches = [];
  final Map<String, PersonSummary> _people = {};
  bool _loaded = false;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static List<Map<String, dynamic>> _maps(Object? raw) => [
        for (final item in raw as List) Map<String, dynamic>.from(item as Map),
      ];

  Future<void> _load() async {
    try {
      final followed = widget.apiService.requestJson('/notifications/follows');
      final listed = widget.apiService.requestJson('/genealogy/branches')..ignore();
      final follows = _maps(await followed);
      final branches = _maps(await listed);
      if (!mounted) return;
      setState(() {
        _follows = follows;
        _branches = branches;
        _loaded = true;
        _failed = false;
      });
      await _loadPeople();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _failed = true;
        });
      }
    }
  }

  /// Best effort: a followed person the member can no longer see stays unnamed.
  Future<void> _loadPeople() async {
    for (final follow in _follows) {
      final id = follow['personId'];
      if (follow['targetType'] != 'PERSON' ||
          id is! String ||
          _people.containsKey(id)) {
        continue;
      }
      try {
        final person = await widget.apiService.getPerson(id);
        if (!mounted) return;
        setState(() => _people[id] = person);
      } catch (_) {
        // Stays unnamed.
      }
    }
  }

  Map<String, dynamic>? _existing(Map<String, dynamic> target) {
    for (final follow in _follows) {
      if (target.entries.every((entry) => follow[entry.key] == entry.value)) {
        return follow;
      }
    }
    return null;
  }

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
      await _load();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(Map<String, dynamic> follow) => _change(() => widget
      .apiService
      .requestJson('/notifications/follows/${follow['id']}', method: 'DELETE'));

  Future<void> _toggle(Map<String, dynamic> target) {
    final follow = _existing(target);
    if (follow != null) return _remove(follow);
    return _change(() => widget.apiService
        .requestJson('/notifications/follows', method: 'POST', data: target));
  }

  String _groupText(Object? group) {
    final copy = context.launchText;
    return switch (group) {
      'PARENTS' => copy(ne: 'आमाबुबा', en: 'Parents'),
      'CHILDREN' => copy(ne: 'सन्तान', en: 'Children'),
      'SPOUSES' => copy(ne: 'जीवनसाथी', en: 'Spouses'),
      'SIBLINGS' =>
        copy(ne: 'दाजुभाइ-दिदीबहिनी', en: 'Brothers and sisters'),
      _ => copy(ne: 'परिवार', en: 'Family'),
    };
  }

  String _branchName(Map<String, dynamic> branch) {
    final name = branch[context.usesNepali ? 'nameNepali' : 'nameEnglish'] ??
        branch['nameNepali'] ??
        branch['nameEnglish'];
    return name?.toString() ?? '';
  }

  String _followText(Map<String, dynamic> follow) {
    final copy = context.launchText;
    switch (follow['targetType']) {
      case 'PERSON':
        return _people[follow['personId']]?.displayName(context.usesNepali) ??
            copy(ne: 'नाम उपलब्ध छैन', en: 'Name unavailable');
      case 'IMMEDIATE_FAMILY':
        return copy(ne: 'नजिकको परिवार', en: 'Immediate family');
      case 'RELATIONSHIP_GROUP':
        return _groupText(follow['relationshipGroup']);
      case 'BRANCH':
      case 'GENERATION':
        final branch =
            _branches.where((item) => item['id'] == follow['branchId']);
        final name = branch.isEmpty ? '' : _branchName(branch.first);
        return name.isEmpty ? copy(ne: 'शाखा', en: 'Branch') : name;
      default:
        return copy(ne: 'अनुसरण', en: 'Following');
    }
  }

  Widget _followTile(Map<String, dynamic> follow) {
    final copy = context.launchText;
    final person = _people[follow['personId']];
    final generation = follow['generation'];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: person == null
          ? const CircleAvatar(radius: 22, child: AppIcon(AppGlyph.people))
          : PersonAvatar(
              api: widget.apiService,
              personId: person.id,
              name: person.displayName(context.usesNepali),
              photoVersion: person.photoVersion,
              size: 44,
              deceased: person.livingStatus == LivingStatus.deceased,
            ),
      title: Text(_followText(follow)),
      subtitle: generation == null
          ? null
          : Text(copy(
              ne: 'पुस्ता ${localDigits('$generation', nepali: true)}',
              en: 'Generation $generation')),
      trailing: TextButton(
        key: ValueKey('unfollow-${follow['id']}'),
        onPressed: _busy ? null : () => _remove(follow),
        child: Text(copy(ne: 'हटाउनुहोस्', en: 'Unfollow')),
      ),
    );
  }

  Widget _chip(String label, Map<String, dynamic> target) => FilterChip(
        label: Text(label),
        selected: _existing(target) != null,
        onSelected: _busy ? null : (_) => _toggle(target),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'अनुसरण', en: 'Following'))),
      body: !_loaded
          ? const LoadingRows.page()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
                children: [
                  Text(copy(
                      ne: 'जसलाई अनुसरण गर्नुहुन्छ, उहाँको विवरण बदलिँदा तपाईंलाई सूचना आउँछ।',
                      en: 'Get a notification when something changes for the people you follow.')),
                  // Always one child, so the search below keeps its results.
                  if (!_failed)
                    const SizedBox.shrink()
                  else
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          copy(
                              ne: 'अनुसरण अद्यावधिक हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                              en: 'Following could not be updated. Please try again.'),
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  PersonFinder(
                    api: widget.apiService,
                    enabled: !_busy,
                    label: copy(
                        ne: 'नामबाट आफन्त खोज्नुहोस्',
                        en: 'Find a relative by name'),
                    onTap: (person) => _toggle(
                        {'targetType': 'PERSON', 'personId': person.id}),
                    trailing: (person) => _existing({
                      'targetType': 'PERSON',
                      'personId': person.id
                    }) !=
                            null
                        ? const Icon(Icons.check_circle_outline)
                        : const Icon(Icons.add_circle_outline),
                  ),
                  const SizedBox(height: 24),
                  Text(copy(ne: 'मेरो परिवार', en: 'My family'),
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    _chip(copy(ne: 'नजिकको परिवार', en: 'Immediate family'),
                        {'targetType': 'IMMEDIATE_FAMILY'}),
                    for (final group in _groups)
                      _chip(_groupText(group), {
                        'targetType': 'RELATIONSHIP_GROUP',
                        'relationshipGroup': group,
                      }),
                  ]),
                  if (_branches.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(copy(ne: 'पूरै शाखा', en: 'A whole branch'),
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      for (final branch in _branches)
                        _chip(_branchName(branch),
                            {'targetType': 'BRANCH', 'branchId': branch['id']}),
                    ]),
                  ],
                  const SizedBox(height: 24),
                  Text(copy(ne: 'अनुसरण गरिएका', en: 'You follow'),
                      style: theme.textTheme.titleMedium),
                  if (_follows.isEmpty && !_failed)
                    HeritageEmpty(
                      icon: Icons.notifications_none,
                      message: copy(
                          ne: 'तपाईंले अहिलेसम्म कसैलाई अनुसरण गर्नुभएको छैन। माथिबाट व्यक्ति, परिवार वा शाखा छान्नुहोस्।',
                          en: 'You are not following anyone yet. Choose a person, family or branch above.'),
                    ),
                  for (final follow in _follows) _followTile(follow),
                ],
              ),
            ),
    );
  }
}
