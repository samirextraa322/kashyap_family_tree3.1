import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../screens/kinship_path_sheet.dart' show kinshipStepLabel;
import '../services/genealogy_api_service.dart';
import '../services/relation_to_me.dart' show parentWord;
import '../theme/app_theme.dart';

/// Parsed neutral relation summary from `POST /genealogy/relations`.
/// - `self`: the viewer's own Person.
/// - `relative`: a confirmed path exists with at least one hidden Person in between.
/// - `steps`: neutral parent/child/spouse steps, all intermediate Persons visible.
class RelationSummary {
  const RelationSummary.self()
      : kind = 'self',
        steps = const [];
  const RelationSummary.relative()
      : kind = 'relative',
        steps = const [];
  const RelationSummary.steps(this.steps) : kind = 'steps';

  final String kind;
  final List<String> steps;

  static const _allowedSteps = {'parent', 'child', 'spouse'};

  static RelationSummary? parse(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    if (kind == 'self') return const RelationSummary.self();
    if (kind == 'relative') return const RelationSummary.relative();
    if (kind == 'steps') {
      final rawSteps = raw['steps'];
      if (rawSteps is! List || rawSteps.isEmpty) return null;
      final parsed = <String>[];
      for (final step in rawSteps) {
        if (step is! String || !_allowedSteps.contains(step)) return null;
        parsed.add(step);
      }
      return RelationSummary.steps(parsed);
    }
    return null;
  }
}

/// Formats a [RelationSummary] in plain neutral words already approved in the app.
/// Never invents a Nepali kinship word; hidden paths say only "A relative" / "एक नातेदार".
/// [gender] is that of the person the line ends at, as recorded.
String formatRelationLabel(RelationSummary summary,
    {required bool nepali, Gender? gender}) {
  if (summary.kind == 'self') {
    return nepali ? 'तपाईं' : 'You';
  }
  if (summary.kind == 'relative') {
    return nepali ? 'एक नातेदार' : 'A relative';
  }
  final steps = summary.steps;
  if (steps.length == 2 && steps.every((step) => step == 'parent')) {
    final grand = parentWord(gender, nepali: nepali, grand: true);
    if (grand != null) {
      return nepali ? 'तपाईंको $grand' : 'Your ${grand.toLowerCase()}';
    }
  }
  final words = [
    for (var i = 0; i < steps.length; i++)
      kinshipStepLabel(steps[i],
          nepali: nepali, gender: i == steps.length - 1 ? gender : null),
  ];
  if (words.isEmpty) {
    return nepali ? 'एक नातेदार' : 'A relative';
  }
  if (nepali) {
    return 'तपाईंको ${words.join('को ')}';
  }
  final chain = words.join('’s ');
  return 'Your $chain';
}

/// Parses a `POST /genealogy/relations` JSON payload into a map by person ID.
Map<String, RelationSummary> parseRelationSummaries(Object? raw) {
  if (raw is! Map || raw['relations'] is! Map) return const {};
  final out = <String, RelationSummary>{};
  for (final entry in (raw['relations'] as Map).entries) {
    final key = entry.key;
    if (key is! String || key.isEmpty) continue;
    final parsed = RelationSummary.parse(entry.value);
    if (parsed != null) out[key] = parsed;
  }
  return out;
}

/// Fetches neutral relation labels for up to 50 person IDs in one request.
/// Returns an empty map when signed out or if the server cannot answer.
Future<Map<String, RelationSummary>> fetchRelationSummaries(
  GenealogyApiService api,
  Iterable<String> personIds,
) async {
  if (api.authToken == null) return const {};
  final ids = <String>[];
  final seen = <String>{};
  for (final id in personIds) {
    final trimmed = id.trim();
    if (trimmed.isEmpty || !seen.add(trimmed)) continue;
    ids.add(trimmed);
    if (ids.length >= 50) break;
  }
  if (ids.isEmpty) return const {};
  try {
    final raw = await api.requestJson(
      '/genealogy/relations',
      method: 'POST',
      data: {'personIds': ids},
    );
    return parseRelationSummaries(raw);
  } catch (_) {
    return const {};
  }
}

/// One short neutral line stating how a person is related to the signed-in member.
/// Shows nothing when [summary] is null.
class RelationLine extends StatelessWidget {
  const RelationLine({
    super.key,
    required this.summary,
    this.gender,
    this.textAlign = TextAlign.start,
    this.style,
  });

  final RelationSummary? summary;
  final Gender? gender;
  final TextAlign textAlign;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final current = summary;
    if (current == null) return const SizedBox.shrink();
    final label = formatRelationLabel(current,
        nepali: context.usesNepali, gender: gender);
    final baseStyle = style ??
        Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.colors.muted,
              fontWeight: FontWeight.w500,
            );
    return Text(
      label,
      textAlign: textAlign,
      style: baseStyle,
      softWrap: true,
    );
  }
}

/// Self-loading single-person relation line for the person page and tree sheet.
/// Shows nothing while loading, when signed out, or when no path exists.
class AsyncRelationLine extends StatefulWidget {
  const AsyncRelationLine({
    super.key,
    required this.api,
    required this.personId,
    this.gender,
    this.textAlign = TextAlign.start,
    this.style,
    this.padding = EdgeInsets.zero,
  });

  final GenealogyApiService api;
  final String personId;
  final Gender? gender;
  final TextAlign textAlign;
  final TextStyle? style;
  final EdgeInsetsGeometry padding;

  @override
  State<AsyncRelationLine> createState() => _AsyncRelationLineState();
}

class _AsyncRelationLineState extends State<AsyncRelationLine> {
  RelationSummary? _summary;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AsyncRelationLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.personId != widget.personId || oldWidget.api != widget.api) {
      _load();
    }
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    final session = widget.api.pushSessionGeneration;
    if (widget.api.authToken == null) {
      if (mounted) setState(() => _summary = null);
      return;
    }
    final map = await fetchRelationSummaries(widget.api, [widget.personId]);
    if (!mounted ||
        epoch != _epoch ||
        session != widget.api.pushSessionGeneration) {
      return;
    }
    setState(() => _summary = map[widget.personId]);
  }

  @override
  Widget build(BuildContext context) {
    final current = _summary;
    if (current == null) return const SizedBox.shrink();
    return Padding(
      padding: widget.padding,
      child: RelationLine(
        key: ValueKey('relation-line-${widget.personId}'),
        summary: current,
        gender: widget.gender,
        textAlign: widget.textAlign,
        style: widget.style,
      ),
    );
  }
}
