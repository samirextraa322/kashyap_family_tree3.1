import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';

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

/// Neutral relation step label only. Never returns a kinship term.
String kinshipStepLabel(String step, {required bool nepali}) => switch (step) {
      'parent' => nepali ? 'अभिभावक' : 'parent',
      'child' => nepali ? 'सन्तान' : 'child',
      'spouse' => nepali ? 'दम्पती' : 'spouse',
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
    });
    try {
      final raw = await widget.api.requestJson(
        '/genealogy/people/${Uri.encodeComponent(widget.targetPersonId)}/path',
      );
      if (!_current) return;
      final parsed = KinshipPathModel.parse(raw);
      final names = <String, String>{};
      final idsToFetch = <String>{};
      for (var i = 0; i < parsed.nodes.length; i++) {
        final node = parsed.nodes[i];
        if (i == 0 || node.hidden || node.personId == null) continue;
        if (node.personId == widget.targetPersonId) continue;
        idsToFetch.add(node.personId!);
      }
      if (!mounted || !_current) return;
      final usesNepali = context.usesNepali;
      await Future.wait(
        idsToFetch.map((id) async {
          try {
            final person = await widget.api.getPerson(id);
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
      return copy(ne: 'गोप्य परिवारका सदस्य', en: 'Private family member');
    }
    if (node.personId == widget.targetPersonId) {
      return widget.targetDisplayName;
    }
    final resolved = _resolvedNames[node.personId!];
    if (resolved != null && resolved.trim().isNotEmpty) return resolved;
    return copy(ne: 'गोप्य परिवारका सदस्य', en: 'Private family member');
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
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
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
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
              Text(
                copy(
                  ne: 'प्रमाणित अभिभावक, सन्तान वा दम्पती सम्बन्धको क्रम:',
                  en: 'Confirmed steps between you using parent, child, or spouse links:',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _path!.nodes.length; i++) ...[
                _ChainNodeCard(
                  label: _nodeLabel(context, _path!.nodes[i], i),
                  hidden: i != 0 && _path!.nodes[i].hidden,
                  isEndpoint: i == 0 || i == _path!.nodes.length - 1,
                ),
                if (i < _path!.steps.length)
                  _StepConnector(
                    label: kinshipStepLabel(
                      _path!.steps[i],
                      nepali: usesNepali,
                    ),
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
    required this.label,
    required this.hidden,
    required this.isEndpoint,
  });

  final String label;
  final bool hidden;
  final bool isEndpoint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isEndpoint ? AppTheme.softPeach.withValues(alpha: 0.45) : AppTheme.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isEndpoint ? AppTheme.saffron : AppTheme.outline,
        ),
      ),
      child: Row(
        children: [
          Icon(
            hidden ? Icons.lock_outline : Icons.person_outline,
            color: hidden ? AppTheme.textMuted : AppTheme.heritageBrown,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontWeight: isEndpoint ? FontWeight.w600 : FontWeight.w500,
                    color: hidden ? AppTheme.textMuted : AppTheme.textDark,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepConnector extends StatelessWidget {
  const _StepConnector({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          const SizedBox(width: 18),
          Container(
            width: 2,
            height: 28,
            color: AppTheme.heritageBrown.withValues(alpha: 0.4),
          ),
          const SizedBox(width: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.warmCream,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.outline),
            ),
            child: Text(
              '↓ $label',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.heritageBrown,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
