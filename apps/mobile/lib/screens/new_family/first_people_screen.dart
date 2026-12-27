import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import 'new_family_draft.dart';

/// Screen 4 of the new-family flow: start from the founder in the centre and
/// optionally add Father, Mother, Spouse, and Child.
class FirstPeopleScreen extends StatefulWidget {
  const FirstPeopleScreen({
    super.key,
    this.familyName,
    this.selfName,
    this.initialPeople = const [],
    required this.onFinish,
    this.onSkip,
    required this.onBack,
    this.onChanged,
    this.onSlot,
    this.countsAtOnce = true,
    this.problem,
  });

  /// Given by the real app: a place opens the family form there, and the names
  /// shown are the ones in [initialPeople].
  final ValueChanged<DraftRelation>? onSlot;

  /// Nobody else is in the family yet, so what is added needs no yes.
  final bool countsAtOnce;

  /// Said above the button, such as when the family could not be read again.
  final Widget? problem;

  final String? familyName;

  /// Existing name of the person starting the tree, if already known.
  /// Never invented when null or blank.
  final String? selfName;

  final List<DraftPerson> initialPeople;
  final ValueChanged<List<DraftPerson>> onFinish;
  final VoidCallback? onSkip;
  final VoidCallback onBack;
  final ValueChanged<List<DraftPerson>>? onChanged;

  @override
  State<FirstPeopleScreen> createState() => _FirstPeopleScreenState();
}

const _removeSentinel = '__remove__';

class _FirstPeopleScreenState extends State<FirstPeopleScreen> {
  late List<DraftPerson> _people;

  @override
  void initState() {
    super.initState();
    _people = List<DraftPerson>.from(widget.initialPeople);
  }

  DraftPerson? _personFor(DraftRelation relation) {
    for (final person in widget.onSlot != null ? widget.initialPeople : _people) {
      if (person.relation == relation) return person;
    }
    return null;
  }

  void _setPerson(DraftRelation relation, String? name) {
    final trimmed = name?.trim() ?? '';
    setState(() {
      _people = _people.where((p) => p.relation != relation).toList();
      if (trimmed.isNotEmpty) {
        _people.add(DraftPerson(relation: relation, name: trimmed));
      }
    });
    widget.onChanged?.call(List.unmodifiable(_people));
  }

  String _relationLabel(BuildContext context, DraftRelation relation) {
    final copy = context.launchText;
    return switch (relation) {
      DraftRelation.father => copy(ne: 'बुबा', en: 'Father'),
      DraftRelation.mother => copy(ne: 'आमा', en: 'Mother'),
      DraftRelation.spouse => copy(ne: 'जीवनसाथी', en: 'Spouse'),
      DraftRelation.child => copy(ne: 'सन्तान', en: 'Child'),
    };
  }

  Future<void> _editSlot(DraftRelation relation) async {
    if (widget.onSlot != null) return widget.onSlot!(relation);
    final existing = _personFor(relation);
    final label = _relationLabel(context, relation);
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PersonNameSheet(
        relationLabel: label,
        initialName: existing?.name ?? '',
        hasExisting: existing != null,
      ),
    );
    if (!mounted || result == null) return;
    if (result == _removeSentinel) {
      _setPerson(relation, null);
    } else {
      _setPerson(relation, result);
    }
  }

  void _showHelp() {
    final copy = context.launchText;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          copy(
            ne: 'तपाईंबाट सुरु गर्नुहोस्',
            en: 'Start with yourself',
          ),
        ),
        content: Text(
          copy(
            ne: 'यी सबै ठाउँ ऐच्छिक हुन्। नजिकका व्यक्तिहरूको नाम अहिले वा पछि थप्न सक्नुहुन्छ। थपेको नाम जस्तो लेख्नुहुन्छ, त्यस्तै रहन्छ।',
            en: 'Every place here is optional. You can add close family now or later. Each name stays exactly as typed.',
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.pop(dialog),
            child: Text(copy(ne: 'ठीक छ', en: 'OK')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final trimmedFamily = widget.familyName?.trim() ?? '';
    final headerTitle = trimmedFamily.isEmpty
        ? copy(ne: 'मेरो परिवार', en: 'My Family')
        : trimmedFamily;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
    final largeHeader = MediaQuery.textScalerOf(context).scale(10) > 12;
    final stepText = copy(
      ne: 'चरण ${localDigits('3', nepali: true)} / ${localDigits('3', nepali: true)}',
      en: 'Step 3 of 3',
    );

    return Scaffold(
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: pageInsets(context, const EdgeInsets.only(bottom: 24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              leading: IconButton(
                key: const Key('first-people-back'),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: widget.onBack,
                icon: AppIcon(AppGlyph.back, size: 22, color: colors.text),
              ),
              actions: [
                IconButton(
                  key: const Key('first-people-help'),
                  tooltip: copy(ne: 'सहयोग', en: 'Help'),
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _showHelp,
                  icon: Icon(
                    Icons.help_outline_rounded,
                    size: 24,
                    color: colors.text,
                  ),
                ),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (largeHeader) const SizedBox(height: 8),
                  Text(
                    stepText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  PageTitle(
                    headerTitle,
                    subtitle: widget.onSlot != null
                        ? copy(
                            ne: 'तपाईंको परिवार बनिसकेको छ। नजिकका व्यक्ति थप्नुहोस्।',
                            en: 'Your family is already created. Add the people closest to you.',
                          )
                        : copy(
                            ne: 'तपाईंबाट सुरु — नजिकका व्यक्ति थप्नुहोस्',
                            en: 'Start with you — add the people closest to you',
                          ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 8),
                  largeText
                      ? _buildStackedTree(context)
                      : _buildGridTree(context),
                  const SizedBox(height: 16),
                  if (widget.countsAtOnce)
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: _CheckRing(color: colors.accent),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              copy(
                                ne: 'तपाईंले थपेका व्यक्ति तुरुन्तै जोडिनेछन्। पछि अरू थप्न सकिन्छ।',
                                en: 'People you add appear right away. You can add more anytime.',
                              ),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.problem != null) widget.problem!,
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('first-people-finish'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                    ),
                    onPressed: () =>
                        widget.onFinish(List.unmodifiable(_people)),
                    child: Text(
                      copy(
                        ne: 'मेरो परिवारको वृक्ष हेर्नुहोस्',
                        en: 'See my family tree',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (widget.onSkip != null) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    key: const Key('first-people-skip'),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.muted,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: widget.onSkip,
                    child: Text(
                      copy(ne: 'अहिले छोड्नुहोस्', en: 'Skip for now'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGridTree(BuildContext context) {
    final colors = context.colors;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 280) {
          return _buildStackedTree(context);
        }
        const gap = 16.0;
        final cardWidth = (constraints.maxWidth - gap) / 2;
        return Column(
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _RelationSlotCard(
                      key: const Key('first-people-slot-father'),
                      relationLabel: _relationLabel(context, DraftRelation.father),
                      personName: _personFor(DraftRelation.father)?.name,
                      onTap: () => _editSlot(DraftRelation.father),
                    ),
                  ),
                  const SizedBox(width: gap),
                  Expanded(
                    child: _RelationSlotCard(
                      key: const Key('first-people-slot-mother'),
                      relationLabel: _relationLabel(context, DraftRelation.mother),
                      personName: _personFor(DraftRelation.mother)?.name,
                      onTap: () => _editSlot(DraftRelation.mother),
                    ),
                  ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: SizedBox(
                height: 24,
                width: double.infinity,
                child: CustomPaint(
                  painter: _ParentsConnectorPainter(color: colors.branch),
                ),
              ),
            ),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _SelfCard(
                      key: const Key('first-people-slot-self'),
                      selfName: widget.selfName,
                    ),
                  ),
                  SizedBox(
                    width: gap,
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _SpouseDotPainter(
                          lineColor: colors.branch,
                          dotColor: colors.accent,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _RelationSlotCard(
                      key: const Key('first-people-slot-spouse'),
                      relationLabel:
                          _relationLabel(context, DraftRelation.spouse),
                      personName: _personFor(DraftRelation.spouse)?.name,
                      onTap: () => _editSlot(DraftRelation.spouse),
                    ),
                  ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: SizedBox(
                height: 24,
                width: double.infinity,
                child: CustomPaint(
                  painter: _ChildConnectorPainter(color: colors.branch),
                ),
              ),
            ),
            Center(
              child: SizedBox(
                width: math.max(cardWidth, 140),
                child: _RelationSlotCard(
                  key: const Key('first-people-slot-child'),
                  relationLabel: _relationLabel(context, DraftRelation.child),
                  personName: _personFor(DraftRelation.child)?.name,
                  onTap: () => _editSlot(DraftRelation.child),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Vertical layout used at very large text sizes so labels never wrap into
  /// cramped half-width columns or overflow their cards.
  Widget _buildStackedTree(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RelationSlotCard(
          key: const Key('first-people-slot-father'),
          relationLabel: _relationLabel(context, DraftRelation.father),
          personName: _personFor(DraftRelation.father)?.name,
          onTap: () => _editSlot(DraftRelation.father),
        ),
        const SizedBox(height: 12),
        _RelationSlotCard(
          key: const Key('first-people-slot-mother'),
          relationLabel: _relationLabel(context, DraftRelation.mother),
          personName: _personFor(DraftRelation.mother)?.name,
          onTap: () => _editSlot(DraftRelation.mother),
        ),
        const SizedBox(height: 12),
        _SelfCard(
          key: const Key('first-people-slot-self'),
          selfName: widget.selfName,
        ),
        const SizedBox(height: 12),
        _RelationSlotCard(
          key: const Key('first-people-slot-spouse'),
          relationLabel: _relationLabel(context, DraftRelation.spouse),
          personName: _personFor(DraftRelation.spouse)?.name,
          onTap: () => _editSlot(DraftRelation.spouse),
        ),
        const SizedBox(height: 12),
        _RelationSlotCard(
          key: const Key('first-people-slot-child'),
          relationLabel: _relationLabel(context, DraftRelation.child),
          personName: _personFor(DraftRelation.child)?.name,
          onTap: () => _editSlot(DraftRelation.child),
        ),
      ],
    );
  }
}

class _SelfCard extends StatelessWidget {
  const _SelfCard({super.key, this.selfName});

  final String? selfName;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final trimmed = selfName?.trim() ?? '';
    final youLabel = copy(ne: 'तपाईं', en: 'You');
    final displayName = trimmed.isEmpty ? youLabel : trimmed;

    return Semantics(
      label: trimmed.isEmpty ? youLabel : '$trimmed, $youLabel',
      excludeSemantics: true,
      child: SoftCard(
        margin: EdgeInsets.zero,
        color: colors.softPeach,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomPaint(
                painter: _RingPainter(color: colors.accent, strokeWidth: 2),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: trimmed.isEmpty
                      ? Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: colors.raised,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: AppIcon(
                            AppGlyph.user,
                            size: 26,
                            color: colors.accent,
                          ),
                        )
                      : HeritageAvatar(name: trimmed, size: 52),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                displayName,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (trimmed.isNotEmpty) ...[
                const SizedBox(height: 8),
                SoftPill(
                  youLabel,
                  background: colors.raised,
                  foreground: colors.accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RelationSlotCard extends StatelessWidget {
  const _RelationSlotCard({
    super.key,
    required this.relationLabel,
    required this.personName,
    required this.onTap,
  });

  final String relationLabel;
  final String? personName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final isFilled = personName != null && personName!.trim().isNotEmpty;
    final actionText = isFilled
        ? copy(ne: 'बदल्नुहोस्', en: 'Edit')
        : copy(ne: 'थप्नुहोस्', en: 'Add');
    final semanticLabel = isFilled
        ? '$relationLabel, $personName, $actionText'
        : '$relationLabel, $actionText';

    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 132),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isFilled)
                    HeritageAvatar(name: personName!, size: 50)
                  else
                    CustomPaint(
                      painter: _DashedCirclePainter(
                        color: colors.branch,
                        fillColor: colors.raised,
                      ),
                      child: SizedBox(
                        width: 50,
                        height: 50,
                        child: Center(
                          child: AppIcon(
                            AppGlyph.plus,
                            size: 22,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    isFilled ? personName! : relationLabel,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (isFilled) ...[
                    const SizedBox(height: 2),
                    Text(
                      relationLabel,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    actionText,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonNameSheet extends StatefulWidget {
  const _PersonNameSheet({
    required this.relationLabel,
    required this.initialName,
    required this.hasExisting,
  });

  final String relationLabel;
  final String initialName;
  final bool hasExisting;

  @override
  State<_PersonNameSheet> createState() => _PersonNameSheetState();
}

class _PersonNameSheetState extends State<_PersonNameSheet> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final trimmed = _controller.text.trim();
    Navigator.pop(context, trimmed.isEmpty ? _removeSentinel : trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                widget.hasExisting
                    ? copy(
                        ne: '${widget.relationLabel} — नाम बदल्नुहोस्',
                        en: 'Edit ${widget.relationLabel}',
                      )
                    : copy(
                        ne: '${widget.relationLabel} थप्नुहोस्',
                        en: 'Add ${widget.relationLabel}',
                      ),
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              copy(
                ne: 'नाम मात्र लेखे पुग्छ। अरू विवरण पछि थप्न सकिन्छ।',
                en: 'A name is enough for now. Other details can wait.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('first-people-person-input'),
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: copy(ne: 'नाम', en: 'Name'),
                hintText: copy(
                  ne: 'नाम लेख्नुहोस्',
                  en: 'Type the name',
                ),
                hintMaxLines: 2,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton(
              key: const Key('first-people-person-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: _save,
              child: Text(copy(ne: 'सुरक्षित गर्नुहोस्', en: 'Save')),
            ),
            const SizedBox(height: 8),
            if (widget.hasExisting)
              TextButton(
                key: const Key('first-people-person-remove'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.accent,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.pop(context, _removeSentinel),
                child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
              ),
            TextButton(
              key: const Key('first-people-person-cancel'),
              style: TextButton.styleFrom(
                foregroundColor: colors.muted,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => Navigator.pop(context),
              child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      (size.shortestSide - strokeWidth) / 2,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({
    required this.color,
    required this.fillColor,
  });

  final Color color;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1;
    canvas.drawCircle(center, radius, Paint()..color = fillColor);

    final dashPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    const dashes = 16;
    const step = (2 * math.pi) / dashes;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * step, step * 0.55, false, dashPaint);
    }
  }

  @override
  bool shouldRepaint(_DashedCirclePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.fillColor != fillColor;
}

class _CheckRing extends StatelessWidget {
  const _CheckRing({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          painter: _RingPainter(color: color, strokeWidth: 1.5),
          child: SizedBox(
            width: 22,
            height: 22,
            child: Center(
              child: AppIcon(AppGlyph.check, size: 13, color: color),
            ),
          ),
        ),
      );
}

class _ParentsConnectorPainter extends CustomPainter {
  const _ParentsConnectorPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 16.0;
    final cardWidth = (size.width - gap) / 2;
    final leftX = cardWidth / 2;
    final rightX = cardWidth + gap + cardWidth / 2;
    final midX = size.width / 2;
    final midY = size.height / 2;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(leftX, 0)
      ..lineTo(leftX, midY)
      ..lineTo(rightX, midY)
      ..lineTo(rightX, 0)
      ..moveTo(midX, midY)
      ..lineTo(midX, size.height * 0.72)
      ..lineTo(leftX, size.height * 0.72)
      ..lineTo(leftX, size.height);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ParentsConnectorPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SpouseDotPainter extends CustomPainter {
  const _SpouseDotPainter({
    required this.lineColor,
    required this.dotColor,
  });

  final Color lineColor;
  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final midX = size.width / 2;
    final midY = size.height / 2;
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), linePaint);
    canvas.drawLine(Offset(midX, midY), Offset(midX, size.height), linePaint);
    canvas.drawCircle(Offset(midX, midY), 4, Paint()..color = dotColor);
  }

  @override
  bool shouldRepaint(_SpouseDotPainter oldDelegate) =>
      oldDelegate.lineColor != lineColor || oldDelegate.dotColor != dotColor;
}

class _ChildConnectorPainter extends CustomPainter {
  const _ChildConnectorPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final midX = size.width / 2;
    canvas.drawLine(
      Offset(midX, 0),
      Offset(midX, size.height),
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_ChildConnectorPainter oldDelegate) =>
      oldDelegate.color != color;
}
