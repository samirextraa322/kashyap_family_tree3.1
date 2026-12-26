import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../services/relation_to_me.dart' show parentWord;
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/person_avatar.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

const _allowedKinshipSteps = {'parent', 'child', 'spouse'};

class KinshipPathNode {
  const KinshipPathNode.person(this.personId) : hidden = false;
  const KinshipPathNode.hidden()
      : personId = null,
        hidden = true;

  final String? personId;
  final bool hidden;
}

class KinshipPathModel {
  const KinshipPathModel({
    required this.nodes,
    required this.steps,
    required this.hops,
  });

  final List<KinshipPathNode> nodes;
  final List<String> steps;
  final int hops;

  static KinshipPathModel parse(Object? raw) {
    if (raw is! Map || raw['path'] is! Map) {
      throw const FormatException('Malformed kinship path response');
    }
    final path = raw['path'] as Map;
    final rawNodes = path['nodes'];
    final rawSteps = path['steps'];
    if (rawNodes is! List || rawSteps is! List || rawNodes.isEmpty) {
      throw const FormatException('Malformed kinship path');
    }
    if (rawSteps.length != rawNodes.length - 1) {
      throw const FormatException('Kinship path step count mismatch');
    }

    final nodes = <KinshipPathNode>[];
    for (final entry in rawNodes) {
      if (entry is! Map) {
        throw const FormatException('Malformed kinship path node');
      }
      if (entry['hidden'] == true) {
        nodes.add(const KinshipPathNode.hidden());
      } else if (entry['personId'] is String &&
          (entry['personId'] as String).trim().isNotEmpty) {
        nodes.add(KinshipPathNode.person(entry['personId'] as String));
      } else {
        throw const FormatException('Malformed kinship path node');
      }
    }

    final steps = <String>[];
    for (final step in rawSteps) {
      if (step is! String || !_allowedKinshipSteps.contains(step)) {
        throw const FormatException('Invalid kinship step kind');
      }
      steps.add(step);
    }

    final hops = path['hops'] is num ? (path['hops'] as num).toInt() : steps.length;
    return KinshipPathModel(nodes: nodes, steps: steps, hops: hops);
  }
}

/// One step. Father or mother only when that person's gender is recorded;
/// otherwise a neutral word, never another kinship term.
String kinshipStepLabel(String step, {required bool nepali, Gender? gender}) =>
    switch (step) {
      'parent' => parentWord(gender, nepali: nepali)?.toLowerCase() ??
          (nepali ? 'आमाबुबा' : 'parent'),
      'child' => nepali ? 'सन्तान' : 'child',
      'spouse' => nepali ? 'जीवनसाथी' : 'spouse',
      _ => nepali ? 'सम्बन्ध उपलब्ध छैन' : 'connection unavailable',
    };

class KinshipPathSheet extends StatefulWidget {
  const KinshipPathSheet({
    super.key,
    required this.api,
    required this.targetPersonId,
    required this.targetDisplayName,
    required this.onOpenFamilyConnections,
  });

  final GenealogyApiService api;
  final String targetPersonId;
  final String targetDisplayName;
  final VoidCallback onOpenFamilyConnections;

  @override
  State<KinshipPathSheet> createState() => _KinshipPathSheetState();
}

class _KinshipPathSheetState extends State<KinshipPathSheet> {
  late final int _session;
  bool _loading = true;
  bool _notFound = false;
  bool _failed = false;
  KinshipPathModel? _path;
  Map<String, String> _resolvedNames = {};
  Map<String, PersonDetail> _people = {};

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _load();
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _path = null;
        _resolvedNames = {};
        _people = {};
        _loading = false;
        _failed = true;
        _notFound = false;
      });
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _notFound = false;
      _failed = false;
      _path = null;
      _resolvedNames = {};
      _people = {};
    });
    try {
      final raw = await widget.api.requestJson(
        '/genealogy/people/${Uri.encodeComponent(widget.targetPersonId)}/path',
      );
      if (!_current) return;
      final parsed = KinshipPathModel.parse(raw);
      final names = <String, String>{};
      final people = <String, PersonDetail>{};
      final idsToFetch = <String>{};
      for (var i = 0; i < parsed.nodes.length; i++) {
        final node = parsed.nodes[i];
        // The reader's own record too: their photo stands beside "You".
        if (node.hidden || node.personId == null) continue;
        idsToFetch.add(node.personId!);
      }
      if (!mounted || !_current) return;
      final usesNepali = context.usesNepali;
      await Future.wait(
        idsToFetch.map((id) async {
          try {
            final person = await widget.api.getPerson(id);
            people[id] = person;
            final name = person.displayName(usesNepali).trim();
            if (name.isNotEmpty) {
              names[id] = name;
            }
          } catch (_) {
            // Leave unresolved; render as neutral hidden placeholder without exposing IDs.
          }
        }),
      );
      if (!_current) return;
      setState(() {
        _path = parsed;
        _resolvedNames = names;
        _people = people;
        _loading = false;
      });
    } catch (error) {
      if (!_current) return;
      final is404 = error is ApiRequestException && error.statusCode == 404;
      setState(() {
        _loading = false;
        _notFound = is404;
        _failed = !is404;
      });
    }
  }

  String _nodeLabel(BuildContext context, KinshipPathNode node, int index) {
    final copy = context.launchText;
    if (index == 0) return copy(ne: 'तपाईं', en: 'You');
    if (node.hidden || node.personId == null) {
      return copy(ne: 'एक नातेदार', en: 'A relative');
    }
    if (node.personId == widget.targetPersonId) {
      return widget.targetDisplayName;
    }
    final resolved = _resolvedNames[node.personId!];
    if (resolved != null && resolved.trim().isNotEmpty) return resolved;
    return copy(ne: 'एक नातेदार', en: 'A relative');
  }

  /// The answer in one line, only where one recorded word says it: a parent or
  /// grandparent whose gender is recorded, a spouse or a child. No other kin
  /// word is made up.
  String? _answer(BuildContext context) {
    final path = _path!;
    final last = path.nodes.last;
    if (last.hidden || last.personId != widget.targetPersonId) return null;
    final nepali = context.usesNepali;
    final gender = _people[last.personId]?.gender;
    final word = switch (path.steps.join(' ')) {
      'parent' => parentWord(gender, nepali: nepali),
      'parent parent' => parentWord(gender, nepali: nepali, grand: true),
      'spouse' => nepali ? 'जीवनसाथी' : 'spouse',
      'child' => nepali ? 'सन्तान' : 'child',
      _ => null,
    };
    if (word == null) return null;
    final name = widget.targetDisplayName;
    return nepali
        ? '$name तपाईंको $word'
        : '$name is your ${word.toLowerCase()}';
  }

  /// "Hari's parent": who this person is to the one just above. Father or
  /// mother as recorded, otherwise neutral.
  String _link(BuildContext context, int index) {
    final step =
        kinshipStepLabel(_path!.steps[index - 1],
            nepali: context.usesNepali,
            gender: _people[_path!.nodes[index].personId]?.gender);
    if (index == 1) {
      return context.launchText(ne: 'तपाईंको $step', en: 'Your $step');
    }
    final above = _path!.nodes[index - 1];
    if (above.hidden || !_resolvedNames.containsKey(above.personId)) {
      return context.launchText(ne: 'उहाँको $step', en: 'Their $step');
    }
    final name = _nodeLabel(context, above, index - 1);
    return context.launchText(ne: '$nameको $step', en: '$name’s $step');
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    copy(ne: 'हाम्रो नाता के हो?', en: 'How are we related?'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.pop(context),
                  icon: const AppIcon(AppGlyph.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: LoadingRows(count: 2),
              )
            else if (_notFound) ...[
              HeritageEmpty(
                icon: Icons.link_off_outlined,
                message: copy(
                  ne: 'अहिलेसम्म पुष्टि भएको सम्बन्ध भेटिएन।',
                  en: 'No confirmed connection found yet',
                ),
                action: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FilledButton(
                    key: const Key('kinship-open-family-connections'),
                    onPressed: widget.onOpenFamilyConnections,
                    child: Text(
                      copy(ne: 'पारिवारिक सम्बन्ध', en: 'Family connections'),
                    ),
                  ),
                ),
              ),
            ] else if (_failed || _path == null) ...[
              HeritageEmpty(
                icon: Icons.info_outline,
                message: copy(
                  ne: 'अहिले सम्बन्ध हेर्न सकिएन। पछि फेरि प्रयास गर्नुहोस्।',
                  en: 'Could not check the connection right now. Try again later.',
                ),
                action: TextButton(
                  onPressed: _load,
                  child: Text(copy(ne: 'फेरि प्रयास', en: 'Retry')),
                ),
              ),
            ] else ...[
              if (_answer(context) case final answer?) ...[
                Semantics(
                    header: true,
                    child: Text(answer,
                        key: const Key('kinship-answer'),
                        style: Theme.of(context).textTheme.headlineSmall)),
                const SizedBox(height: 8),
              ],
              Text(
                copy(
                  ne: 'परिवारले पुष्टि गरेका सम्बन्धहरू।',
                  en: 'Through links your family has confirmed.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _path!.nodes.length; i++) ...[
                if (i > 0) const _Line(),
                _ChainNodeCard(
                  api: widget.api,
                  person: _people[_path!.nodes[i].personId],
                  personId: _path!.nodes[i].personId,
                  label: _nodeLabel(context, _path!.nodes[i], i),
                  // Letters and colour come from the name, also for "You".
                  name: _people[_path!.nodes[i].personId]
                      ?.displayName(context.usesNepali),
                  link: i == 0 ? null : _link(context, i),
                  hidden: i != 0 && _path!.nodes[i].hidden,
                  isEndpoint: i == 0 || i == _path!.nodes.length - 1,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ChainNodeCard extends StatelessWidget {
  const _ChainNodeCard({
    required this.api,
    required this.label,
    required this.hidden,
    required this.isEndpoint,
    this.person,
    this.personId,
    this.name,
    this.link,
  });

  final String? personId;

  final GenealogyApiService api;
  final PersonDetail? person;
  final String label;
  final String? name;
  final String? link;
  final bool hidden;
  final bool isEndpoint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final shown = person;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: context.colors.stone,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            if (hidden)
              SizedBox.square(
                dimension: 44,
                child: AppIcon(AppGlyph.lock,
                    color: context.colors.muted, size: 20),
              )
            else if (shown != null)
              PersonAvatar(
                api: api,
                personId: shown.id,
                photoVersion: shown.photoVersion,
                name: name ?? label,
                size: 44,
                deceased: shown.livingStatus == LivingStatus.deceased,
              )
            else
              HeritageAvatar(name: label, personId: personId, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.bodyLarge?.copyWith(
                      fontWeight:
                          isEndpoint ? FontWeight.w600 : FontWeight.w500,
                      color: hidden ? context.colors.muted : context.colors.text,
                    ),
                  ),
                  if (link != null) Text(link!, style: theme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The gold family line between two people, as in the tree.
class _Line extends StatelessWidget {
  const _Line();

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(left: 35),
          width: 2,
          height: 18,
          color: context.colors.branch,
        ),
      );
}
