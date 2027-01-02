import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../../widgets/no_family_yet.dart' show recordedName;
import '../new_family/family_page_parts.dart';
import 'family_code_tree_view.dart';
import '../../widgets/look/app_icon.dart';

/// Page 4 (`code-4-add.png`): Add yourself beside a relative in the tree.
/// Note: "Another relation, step by step" is intentionally omitted because the
/// Stage 0/1 server allow-list does not expose distant-join routes yet.
class AddYourselfScreen extends StatefulWidget {
  const AddYourselfScreen({
    super.key,
    required this.api,
    required this.relatives,
    this.initialRelativeId,
    this.initialName,
  });

  final GenealogyApiService api;
  final List<FamilyCodeTreeNode> relatives;
  final String? initialRelativeId;
  final String? initialName;

  @override
  State<AddYourselfScreen> createState() => _AddYourselfScreenState();
}

class _AddYourselfScreenState extends State<AddYourselfScreen> {
  late final int _session;
  late FamilyCodeTreeNode _relative;
  FamilyCodeJoinRelation? _relation;
  late final TextEditingController _name;
  bool _busy = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _relative = widget.relatives.firstWhere(
      (n) => n.id == widget.initialRelativeId,
      orElse: () => widget.relatives.first,
    );
    _name = TextEditingController(text: widget.initialName?.trim() ?? '');
    if (_name.text.isEmpty) {
      _loadOwnName();
    }
  }

  Future<void> _loadOwnName() async {
    try {
      final profile = await widget.api.getMyProfile();
      if (!_current || !mounted || _name.text.trim().isNotEmpty) return;
      final detected = recordedName(profile, nepali: context.usesNepali);
      if (detected.isNotEmpty) {
        setState(() => _name.text = detected);
      }
    } catch (_) {
      // The person can type their name.
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickRelative() async {
    final chosen = await showModalBottomSheet<FamilyCodeTreeNode>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => _RelativePickerSheet(
        relatives: widget.relatives,
        selectedId: _relative.id,
      ),
    );
    if (chosen != null && _current) {
      setState(() {
        if (chosen.id != _relative.id) _relation = null;
        _relative = chosen;
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || !_current) return;
    final relation = _relation;
    if (relation == null) return;
    final cleanName = _name.text.trim();
    if (cleanName.isEmpty) {
      setState(() {
        _error = context.launchText(
          ne: 'कृपया आफ्नो नाम लेख्नुहोस्।',
          en: 'Please type your name.',
        );
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final isDevanagari = RegExp(r'[\u0900-\u097F]').hasMatch(cleanName);
    try {
      final created = await submitFamilyCodeAddSelf(
        widget.api,
        relativePersonId: _relative.id,
        relationToRelative: relation,
        proposedName: cleanName,
        proposedNameLanguage: isDevanagari ? 'ne' : 'en',
      );
      if (!_current || !mounted) return;
      familyCodeJoinStatusPulse.value++;
      Navigator.pop(context, created);
    } catch (error) {
      if (!_current) return;
      setState(() {
        _busy = false;
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final relFirst = _relative.firstName().isNotEmpty
        ? _relative.firstName()
        : _relative.name;

    return Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: context.colors.background,
          body: Column(
            children: [
              PageHeader(
                compact: true,
                leading: const HeaderBack(),
                child: PageTitle(
                  copy(ne: 'आफूलाई थप्नुहोस्', en: 'Add yourself'),
                  subtitle: copy(
                    ne: 'तपाईं कोसँग नजिक हुनुहुन्छ?',
                    en: 'Who are you closest to?',
                  ),
                  compact: true,
                ),
              ),
          Expanded(
            child: SingleChildScrollView(
              padding: pageInsets(
                context,
                const EdgeInsets.fromLTRB(18, 14, 18, 24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            copy(
                              ne: 'वृक्षमा तपाईंका आफन्त',
                              en: 'Your relative in the tree',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 10),
                          if (MediaQuery.textScalerOf(context).scale(16) > 22) ...[
                            Row(
                              children: [
                                FamilyCodeFaceCircle(
                                  name: _relative.name,
                                  toneKey: _relative.id,
                                  size: 48,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _relative.name,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                ),
                              ],
                            ),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                key: const Key('fcjoin-change-relative'),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.accent,
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _busy ? null : _pickRelative,
                                child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change')),
                              ),
                            ),
                          ] else
                            Row(
                              children: [
                                FamilyCodeFaceCircle(
                                  name: _relative.name,
                                  toneKey: _relative.id,
                                  size: 50,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _relative.name,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                ),
                                TextButton(
                                  key: const Key('fcjoin-change-relative'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: colors.accent,
                                    minimumSize: const Size(48, 48),
                                  ),
                                  onPressed: _busy ? null : _pickRelative,
                                  child:
                                      Text(copy(ne: 'बदल्नुहोस्', en: 'Change')),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            copy(
                              ne: 'म $relFirstको',
                              en: "I am $relFirst’s",
                            ),
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          for (final rel in FamilyCodeJoinRelation.values)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Semantics(
                                button: true,
                                selected: _relation == rel,
                                child: Material(
                                  color: _relation == rel
                                      ? colors.softPeach
                                      : colors.field,
                                  borderRadius: BorderRadius.circular(18),
                                  child: InkWell(
                                    key: Key('fcjoin-relation-${rel.wire}'),
                                    borderRadius: BorderRadius.circular(18),
                                    onTap: _busy
                                        ? null
                                        : () => setState(() => _relation = rel),
                                    child: ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(minHeight: 54),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                        child: Align(
                                          alignment:
                                              AlignmentDirectional.centerStart,
                                          child: Row(
                                            children: [
                                              if (_relation == rel) ...[
                                                AppIcon(AppGlyph.check, color: colors.accent),
                                                const SizedBox(width: 8),
                                              ],
                                              Expanded(child: Text(
                                            rel.optionLabel(nepali: nepali),
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                              color: _relation == rel
                                                  ? colors.accent
                                                  : colors.text,
                                            ),
                                          )),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            copy(ne: 'तपाईंको नाम', en: 'Your name'),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: const Key('fcjoin-own-name'),
                            controller: _name,
                            enabled: !_busy,
                            textCapitalization: TextCapitalization.words,
                            style: theme.textTheme.titleLarge,
                            decoration: InputDecoration(
                              filled: false,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 0,
                                vertical: 8,
                              ),
                              hintText: copy(
                                ne: 'आफ्नो पूरा नाम',
                                en: 'Your full name',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FamilyPrimaryButton(
                    buttonKey: const Key('fcjoin-submit-add'),
                    label: _busy
                        ? copy(ne: 'पठाउँदै…', en: 'Sending…')
                        : copy(
                            ne: 'अनुरोध पठाउनुहोस्',
                            en: 'Send request to an admin',
                          ),
                    onPressed: _busy || _relation == null ? null : _submit,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    )));
  }
}

class _RelativePickerSheet extends StatefulWidget {
  const _RelativePickerSheet({
    required this.relatives,
    required this.selectedId,
  });

  final List<FamilyCodeTreeNode> relatives;
  final String selectedId;

  @override
  State<_RelativePickerSheet> createState() => _RelativePickerSheetState();
}

class _RelativePickerSheetState extends State<_RelativePickerSheet> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.relatives
        : [
            for (final n in widget.relatives)
              if (n.name.toLowerCase().contains(q)) n,
          ];

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  copy(ne: 'आफन्त छान्नुहोस्', en: 'Choose a relative'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('fcjoin-relative-search'),
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    // Large letters: the whole hint, and no room kept once typing.
                    hintMaxLines: 3,
                    maintainHintSize: false,
                    hintText: copy(ne: 'नाम खोज्नुहोस्', en: 'Search by name'),
                    prefixIcon: const AppIcon(AppGlyph.search),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final node = filtered[index];
                final chosen = node.id == widget.selectedId;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: chosen ? colors.softPeach : colors.stone,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(context, node),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            FamilyCodeFaceCircle(
                              name: node.name,
                              toneKey: node.id,
                              size: 44,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                node.name,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (chosen)
                              AppIcon(AppGlyph.check, color: colors.accent),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
