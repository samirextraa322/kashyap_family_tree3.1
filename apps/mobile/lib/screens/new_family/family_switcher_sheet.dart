import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Opens [FamilySwitcherSheet] as a bottom sheet.
Future<FamilySwitcherSelection?> showFamilySwitcherSheet(
  BuildContext context, {
  required List<FamilyChoice> families,
  String? selectedFamilyId,
  bool isLoading = false,
  String? errorMessage,
  Future<void> Function(FamilySwitcherSelection selection)? onConfirm,
  Future<void> Function()? onRetry,
}) =>
    showModalBottomSheet<FamilySwitcherSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      builder: (_) => FamilySwitcherSheet(
        families: families,
        initialSelectedFamilyId: selectedFamilyId,
        isLoading: isLoading,
        errorMessage: errorMessage,
        onConfirm: onConfirm,
        onRetry: onRetry,
      ),
    );

/// Screen 9: lets someone who belongs to more than one family pick which
/// family a post is for before sharing. Never pre-selects "all families".
class FamilySwitcherSheet extends StatefulWidget {
  const FamilySwitcherSheet({
    super.key,
    this.families = const [],
    this.initialSelectedFamilyId,
    this.isLoading = false,
    this.errorMessage,
    this.onConfirm,
    this.onRetry,
    this.onClose,
  });

  final List<FamilyChoice> families;
  final String? initialSelectedFamilyId;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function(FamilySwitcherSelection selection)? onConfirm;
  final Future<void> Function()? onRetry;
  final VoidCallback? onClose;

  @override
  State<FamilySwitcherSheet> createState() => _FamilySwitcherSheetState();
}

class _FamilySwitcherSheetState extends State<FamilySwitcherSheet> {
  String? _selectedId;
  bool _shareWithAll = false;
  bool _busy = false;
  bool _actionFailed = false;

  @override
  void initState() {
    super.initState();
    _syncSelection();
  }

  @override
  void didUpdateWidget(FamilySwitcherSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSelection();
  }

  void _syncSelection() {
    final ids = widget.families.map((f) => f.id).toSet();
    if (_selectedId != null && ids.contains(_selectedId)) return;
    if (widget.initialSelectedFamilyId != null &&
        ids.contains(widget.initialSelectedFamilyId)) {
      _selectedId = widget.initialSelectedFamilyId;
    } else if (widget.families.isNotEmpty) {
      _selectedId = widget.families.first.id;
    } else {
      _selectedId = null;
    }
  }

  FamilyChoice? get _selectedFamily {
    for (final family in widget.families) {
      if (family.id == _selectedId) return family;
    }
    return widget.families.isEmpty ? null : widget.families.first;
  }

  Future<void> _confirm() async {
    if (_busy || widget.families.isEmpty) return;
    final selection = _shareWithAll
        ? FamilySwitcherSelection(
            familyIds: widget.families.map((f) => f.id).toList(),
            shareWithAll: true,
          )
        : FamilySwitcherSelection(
            familyIds: [if (_selectedFamily != null) _selectedFamily!.id],
            shareWithAll: false,
          );
    if (selection.familyIds.isEmpty) return;

    final callback = widget.onConfirm;
    if (callback == null) {
      Navigator.maybeOf(context)?.pop(selection);
      return;
    }
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await callback(selection);
    } catch (_) {
      if (!mounted) return;
      setState(() => _actionFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retry() async {
    if (_busy || widget.onRetry == null) return;
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await widget.onRetry!();
    } catch (_) {
      if (!mounted) return;
      setState(() => _actionFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final families = widget.families;
    final count = localDigits('${families.length}', nepali: nepali);
    final selected = _selectedFamily;

    final isTwo = families.length == 2;
    final shareAllLabel = isTwo
        ? copy(
            ne: 'दुवै परिवारमा साझा गर्नुहोस्',
            en: 'Share with both families',
          )
        : copy(
            ne: 'सबै परिवारमा साझा गर्नुहोस्',
            en: 'Share with all families',
          );

    final primaryLabel = _shareWithAll
        ? shareAllLabel
        : selected == null
            ? copy(ne: 'छान्नुहोस्', en: 'Use family')
            : copy(
                ne: '${selected.name} छान्नुहोस्',
                en: 'Use ${selected.name}',
              );

    return Material(
      color: colors.sheet,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 14, 20, 24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ExcludeSemantics(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.fieldOutline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        copy(
                          ne: 'यो पोस्ट कुन परिवारको लागि हो?',
                          en: 'Who is this post for?',
                        ),
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      key: const Key('family-switcher-close'),
                      tooltip: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'),
                      constraints:
                          const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: widget.onClose,
                      icon: AppIcon(
                        AppGlyph.close,
                        size: 20,
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
              if (widget.isLoading) ...[
                const SizedBox(height: 18),
                const FamilyLoadingBody(cardCount: 2),
              ] else if (widget.errorMessage != null && families.isEmpty) ...[
                const SizedBox(height: 18),
                FamilyErrorCard(
                  key: const Key('family-switcher-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('family-switcher-retry'),
                  onRetry: widget.onRetry == null ? null : _retry,
                ),
              ] else if (families.isEmpty) ...[
                const SizedBox(height: 12),
                HeritageEmpty(
                  key: const Key('family-switcher-empty'),
                  icon: Icons.groups_outlined,
                  message: copy(
                    ne: 'अहिले कुनै परिवार भेटिएन।',
                    en: 'No families are available right now.',
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  families.length == 1
                      ? copy(
                          ne: 'तपाईं अहिले ${families.first.name}मा हुनुहुन्छ।',
                          en: 'You are part of ${families.first.name}.',
                        )
                      : copy(
                          ne: 'तपाईं $count परिवारमा हुनुहुन्छ। यो पोस्ट कहाँ राख्ने छान्नुहोस्।',
                          en: 'You are part of $count families. Choose where to share this post.',
                        ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                if (widget.errorMessage != null) ...[
                  const SizedBox(height: 14),
                  FamilyErrorCard(
                    key: const Key('family-switcher-error'),
                    message: widget.errorMessage!,
                    busy: _busy,
                    retryKey: const Key('family-switcher-retry'),
                    onRetry: widget.onRetry == null ? null : _retry,
                  ),
                ],
                const SizedBox(height: 18),
                for (var i = 0; i < families.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _FamilyOptionCard(
                    key: Key('family-switcher-option-${families[i].id}'),
                    family: families[i],
                    selected: _shareWithAll || families[i].id == _selectedId,
                    interactive: families.length > 1 && !_busy,
                    onTap: () {
                      setState(() {
                        _shareWithAll = false;
                        _selectedId = families[i].id;
                      });
                    },
                  ),
                ],
                if (families.length > 1) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    checked: _shareWithAll,
                    button: true,
                    child: SoftCard(
                      key: const Key('family-switcher-share-all'),
                      margin: EdgeInsets.zero,
                      color: _shareWithAll ? colors.softPeach : colors.stone,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _busy
                            ? null
                            : () => setState(
                                () => _shareWithAll = !_shareWithAll),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                _CheckSquare(checked: _shareWithAll),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    shareAllLabel,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FamilyInfoNote(
                  icon: Icons.info_outline,
                  text: copy(
                    ne: 'पोस्ट तपाईंले छान्नुभएको परिवारमा मात्र जान्छ। झुक्किएर अर्कोतिर जाँदैन।',
                    en: 'Posts only go to the family you pick here. Nothing is shared across sides by accident.',
                  ),
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 14),
                  FamilyErrorCard(
                    key: const Key('family-switcher-action-error'),
                    message: copy(
                      ne: 'छानिएको परिवार राख्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not switch family right now. Please try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('family-switcher-action-retry'),
                    onRetry: _confirm,
                  ),
                ],
                const SizedBox(height: 22),
                FamilyPrimaryButton(
                  buttonKey: const Key('family-switcher-confirm'),
                  label: primaryLabel,
                  onPressed: _busy ? null : _confirm,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FamilyOptionCard extends StatelessWidget {
  const _FamilyOptionCard({
    super.key,
    required this.family,
    required this.selected,
    required this.interactive,
    required this.onTap,
  });

  final FamilyChoice family;
  final bool selected;
  final bool interactive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final count = localDigits('${family.memberCount}', nepali: nepali);
    final large = usesLargeFamilyText(context);
    final meta = copy(
      ne: '$count सदस्य · यही परिवारमा मात्र',
      en: 'Everyone in this family · $count members',
    );

    return Semantics(
      selected: selected,
      button: interactive,
      child: SoftCard(
        margin: EdgeInsets.zero,
        color: selected ? colors.softPeach : colors.stone,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: interactive ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!large) ...[
                    HeritageAvatar(name: family.name, size: 46),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          family.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meta,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  _RadioMark(selected: selected),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadioMark extends StatelessWidget {
  const _RadioMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: selected
          ? Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: colors.accent,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: AppIcon(
                AppGlyph.check,
                size: 16,
                color: colors.background,
              ),
            )
          : CustomPaint(
              painter: FamilyRingPainter(
                color: colors.fieldOutline,
                strokeWidth: 2,
              ),
              child: const SizedBox(width: 28, height: 28),
            ),
    );
  }
}

class _CheckSquare extends StatelessWidget {
  const _CheckSquare({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: checked ? colors.accent : colors.raised,
          borderRadius: BorderRadius.circular(7),
        ),
        alignment: Alignment.center,
        child: checked
            ? AppIcon(AppGlyph.check, size: 15, color: colors.background)
            : const SizedBox.shrink(),
      ),
    );
  }
}
