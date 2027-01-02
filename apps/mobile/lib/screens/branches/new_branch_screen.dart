import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/families.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/label_above.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/person_finder.dart';
import '../new_family/family_page_parts.dart';
import 'branches_shared.dart';

/// Result returned when a branch is created.
class NewBranchResult {
  const NewBranchResult({
    required this.branch,
    this.createChange,
  });

  final FamilyBranchDetail branch;
  final FamilyBranchChange? createChange;
}

/// Screen 12: create a new branch from an ancestor. Reuses [PersonFinder],
/// previews who comes along, takes a name in one language or both, encourages
/// two admins (warns, never refuses), and confirms.
class NewBranchScreen extends StatefulWidget {
  const NewBranchScreen({
    super.key,
    required this.api,
    required this.family,
    this.initialAncestor,
    this.onCreated,
  });

  final GenealogyApiService api;
  final Family family;
  final PersonSummary? initialAncestor;
  final Future<void> Function(NewBranchResult result)? onCreated;

  @override
  State<NewBranchScreen> createState() => _NewBranchScreenState();
}

class _NewBranchScreenState extends State<NewBranchScreen> {
  late final int _session;
  final _nameNe = TextEditingController();
  final _nameEn = TextEditingController();

  FamilyBranchPerson? _ancestor;
  List<FamilyBranchPerson> _suggestions = [];
  bool _suggestionsFailed = false;
  bool _pickingAncestor = true;
  bool _previewLoading = false;
  FamilyBranchPreview? _preview;
  String? _previewError;
  int _previewSerial = 0;

  final List<PersonSummary> _admins = [];
  bool _pickingAdmin = false;

  bool _busy = false;
  bool _lostAnswer = false;
  String? _nameError;
  String? _submitError;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _nameNe.addListener(_onNameChanged);
    _nameEn.addListener(_onNameChanged);
    _loadSuggestions();
    if (widget.initialAncestor != null) {
      _selectAncestor(_branchPerson(widget.initialAncestor!));
    }
  }

  Future<void> _loadSuggestions() async {
    try {
      final suggestions = await familyBranchAncestors(widget.api, widget.family.id);
      if (!_current) return;
      setState(() {
        _suggestions = suggestions;
        _suggestionsFailed = false;
      });
    } catch (_) {
      if (!_current) return;
      setState(() => _suggestionsFailed = true);
    }
  }

  FamilyBranchPerson _branchPerson(PersonSummary person) => FamilyBranchPerson(
        personId: person.id,
        nameNepali: person.primaryNameNepali,
        nameEnglish: person.primaryNameEnglish ?? '',
      );

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _nameNe.removeListener(_onNameChanged);
    _nameEn.removeListener(_onNameChanged);
    _nameNe.dispose();
    _nameEn.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _ancestor = null;
        _suggestions = [];
        _suggestionsFailed = false;
        _preview = null;
        _previewError = null;
        _admins.clear();
        _pickingAdmin = false;
        _submitError = null;
        _busy = false;
      });
    }
  }

  void _onNameChanged() {
    if (_nameError != null && (_nameNe.text.trim().isNotEmpty || _nameEn.text.trim().isNotEmpty)) {
      setState(() => _nameError = null);
    } else {
      setState(() {});
    }
  }

  Future<void> _selectAncestor(FamilyBranchPerson person) async {
    if (!_current || _busy) return;
    final serial = ++_previewSerial;
    setState(() {
      _ancestor = person;
      _pickingAncestor = false;
      _preview = null;
      _previewError = null;
      _previewLoading = true;
      _submitError = null;
      _lostAnswer = false;
    });
    try {
      final preview = await previewFamilyBranch(
        widget.api,
        widget.family.id,
        personId: person.personId,
      );
      if (!_current || serial != _previewSerial) return;
      setState(() {
        _preview = preview;
        _previewLoading = false;
      });
    } catch (error) {
      if (!mounted || !_current || serial != _previewSerial) return;
      setState(() {
        _previewError = familyBranchError(error, nepali: context.usesNepali);
        _previewLoading = false;
      });
    }
  }

  String _typedDisplayName(bool nepali) {
    final ne = _nameNe.text.trim();
    final en = _nameEn.text.trim();
    final picked = nepali ? (ne.isNotEmpty ? ne : en) : (en.isNotEmpty ? en : ne);
    return picked.isNotEmpty ? picked : (nepali ? 'यो शाखा' : 'this branch');
  }

  String? _validateNames() {
    final copy = context.launchText;
    final ne = _nameNe.text.trim();
    final en = _nameEn.text.trim();
    if (ne.isEmpty && en.isEmpty) {
      return copy(
        ne: 'कम्तीमा एउटा भाषामा शाखाको नाम लेख्नुहोस्।',
        en: 'Enter a branch name in at least one language.',
      );
    }
    if (ne.runes.length > familyBranchNameLimit ||
        en.runes.length > familyBranchNameLimit) {
      return copy(
        ne: 'नाम धेरै लामो भयो। ६० अक्षरभित्र लेख्नुहोस्।',
        en: 'That name is too long. Keep it within 60 characters.',
      );
    }
    return null;
  }

  Future<void> _submit() async {
    final ancestor = _ancestor;
    final preview = _preview;
    if (!_current || _busy || ancestor == null || preview == null || preview.peopleCount <= 0) {
      return;
    }
    final nameErr = _validateNames();
    if (nameErr != null) {
      setState(() => _nameError = nameErr);
      return;
    }
    setState(() {
      _busy = true;
      _nameError = null;
      _submitError = null;
      _lostAnswer = false;
    });
    try {
      final created = await createFamilyBranch(
        widget.api,
        widget.family.id,
        personId: ancestor.personId,
        nameNepali: _nameNe.text.trim(),
        nameEnglish: _nameEn.text.trim(),
        adminPersonIds: _admins.map((p) => p.id).toList(),
      );
      if (!_current) return;
      if (!mounted || !_current) return;
      FamilyBranchChange? createChange;
      if (created.changeId != null && created.canManage) {
        try {
          final changes = await loadFamilyBranchChanges(widget.api, created.familyId);
          if (!_current) return;
          for (final change in changes) {
            if (change.changeId == created.changeId &&
                change.branchId == created.branchId &&
                change.kind == FamilyBranchChangeKind.create && change.canUndo) {
              createChange = change;
              break;
            }
          }
        } catch (_) {
          // Creation succeeded; History can be checked later.
        }
      }
      if (!mounted || !_current) return;
      final result = NewBranchResult(branch: created, createChange: createChange);
      if (widget.onCreated != null) {
        await widget.onCreated!(result);
      } else {
        Navigator.pop(context, result);
      }
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _lostAnswer = isConnectionProblem(error);
        _submitError = isConnectionProblem(error)
            ? context.launchText(
                ne: 'जवाफ आएन। पहिले शाखाको सूचीमा बनिसकेको छ कि छैन जाँच गर्नुहोस्।',
                en: 'No answer came. Check the branches list before trying again.',
              )
            : familyBranchError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  String? _adminPickNote(PersonSummary p) {
    final copy = context.launchText;
    if (_admins.any((a) => a.id == p.id)) {
      return copy(ne: 'पहिले नै छानिएको', en: 'Already chosen');
    }
    if (p.livingStatus == LivingStatus.deceased) {
      return copy(ne: 'दिवंगत सदस्य', en: 'Deceased');
    }
    if (!p.isClaimed) {
      return copy(
        ne: 'अझै आफ्नै खाताबाट जोडिनुभएको छैन',
        en: 'Has not joined with an own account yet',
      );
    }
    if (p.isMinorProtected) {
      return copy(ne: '१८ वर्ष पुगेपछि मात्र', en: 'Available from age 18');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final ancestor = _ancestor;
    final preview = _preview;
    final canConfirm = !_busy &&
        !_lostAnswer &&
        ancestor != null &&
        preview != null &&
        preview.peopleCount > 0 &&
        !_previewLoading;

    return Scaffold(
      body: !_current
          ? const SafeArea(child: BranchSessionChangedView())
          : SafeArea(
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: pageInsets(
                  context,
                  const EdgeInsets.fromLTRB(20, 8, 20, 24),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FamilyPageTopBar(
                      title: copy(
                        ne: 'पुर्खाबाट नयाँ शाखा',
                        en: 'New branch from ancestor',
                      ),
                      onBack: _busy ? null : () => Navigator.maybePop(context),
                      backKey: const Key('new-branch-back'),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      copy(
                        ne: 'शाखा यही परिवारभित्रको समूह हो। सुरुमा परिवारका अरू सदस्यले पनि हेर्न सक्नुहुन्छ।',
                        en: 'A branch is a group within this family. It starts open to other family members.',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (_busy) ...[
                      const BusyLine(),
                      const SizedBox(height: 12),
                    ],
                    if (_pickingAncestor || ancestor == null) ...[
                      SoftCard(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                copy(
                                  ne: 'पहिलो पुर्खा खोज्नुहोस्',
                                  en: 'Find the first ancestor',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                copy(
                                  ne: 'कति जना सरिन्छन् हेर्न वृक्षबाट पुर्खा छान्नुहोस्।',
                                  en: 'Choose an ancestor from the tree to see how many people will move.',
                                ),
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              if (_suggestions.isNotEmpty) ...[
                                Text(copy(
                                  ne: 'पहिलेका पुस्ताका पुर्खाहरू पहिले। अरू कसैलाई पनि खोजेर छान्न सक्नुहुन्छ।',
                                  en: 'Earlier generations first. You can also search for anyone else.',
                                )),
                                for (final person in _suggestions)
                                  ListTile(
                                    key: Key('ancestor-suggestion-${person.personId}'),
                                    title: Text(person.name(nepali)),
                                    onTap: _busy ? null : () => _selectAncestor(person),
                                  ),
                              ],
                              if (_suggestionsFailed)
                                TextButton(style: context.redWords, 
                                  onPressed: _busy ? null : _loadSuggestions,
                                  child: Text(copy(
                                    ne: 'सुझावहरू उपलब्ध छैनन्। फेरि प्रयास गर्नुहोस्।',
                                    en: 'Suggestions unavailable. Try again.',
                                  )),
                                ),
                              PersonFinder(
                                api: widget.api,
                                labelAbove: true,
                                hint: copy(ne: 'नाम लेख्नुहोस्', en: 'Type a name'),
                                label: copy(
                                  ne: 'पुर्खाको नाम लेख्नुहोस्',
                                  en: 'Type ancestor name',
                                ),
                                enabled: !_busy,
                                onTap: (person) => _selectAncestor(_branchPerson(person)),
                                trailing: (_) => AppIcon(
                                  AppGlyph.next,
                                  size: 18,
                                  color: colors.muted,
                                ),
                              ),
                              if (ancestor != null) ...[
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _pickingAncestor = false),
                                  child: Text(
                                    copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ] else ...[
                      _AncestorPreviewCard(
                        ancestor: ancestor,
                        familyName: widget.family.name(nepali),
                        preview: preview,
                        loading: _previewLoading,
                        busy: _busy,
                        onChange: () => setState(() => _pickingAncestor = true),
                      ),
                      if (_previewError != null) ...[
                        const SizedBox(height: 14),
                        FamilyErrorCard(
                          key: const Key('new-branch-preview-error'),
                          message: _previewError!,
                          busy: _previewLoading,
                          retryKey: const Key('new-branch-preview-retry'),
                          onRetry: () => _selectAncestor(ancestor),
                        ),
                      ] else if (!_previewLoading &&
                          preview != null &&
                          preview.peopleCount <= 0) ...[
                        const SizedBox(height: 14),
                        FamilyErrorCard(
                          key: const Key('new-branch-no-descendants'),
                          message: copy(
                            ne: '${ancestor.name(nepali)}भन्दा तल कोही पनि हुनुहुन्न। अर्को पुर्खा छान्नुहोस् वा पहिले सदस्य थप्नुहोस्।',
                            en: 'No one is below ${ancestor.name(nepali)} yet. Choose another ancestor or add people first.',
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Text(
                        copy(
                          ne: 'शाखाको नाम (कम्तीमा एउटा भाषा)',
                          en: 'Branch name (one language or both)',
                        ),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      LabelAbove(
                        label: copy(ne: 'नाम (नेपालीमा)', en: 'Name in Nepali'),
                        field: TextField(
                          key: const Key('new-branch-name-ne'),
                          controller: _nameNe,
                          enabled: !_busy,
                          maxLength: familyBranchNameLimit,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            hintText: copy(ne: 'नाम लेख्नुहोस्', en: 'Type the name'),
                            hintMaxLines: 3,
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      LabelAbove(
                        label: copy(ne: 'नाम (अंग्रेजीमा)', en: 'Name in English'),
                        field: TextField(
                          key: const Key('new-branch-name-en'),
                          controller: _nameEn,
                          enabled: !_busy,
                          maxLength: familyBranchNameLimit,
                          textInputAction: TextInputAction.done,
                          textCapitalization: TextCapitalization.words,
                          decoration: InputDecoration(
                            hintText: copy(ne: 'नाम लेख्नुहोस्', en: 'Type the name'),
                            hintMaxLines: 3,
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      _buildAdminsSection(context),
                      if (preview != null && preview.peopleCount > 0) ...[
                        const SizedBox(height: 20),
                        _MoveSummaryCard(
                          ancestorName: ancestor.name(nepali),
                          branchName: _typedDisplayName(nepali),
                          peopleCount: preview.peopleCount,
                        ),
                        const SizedBox(height: 12),
                        FamilyInfoNote(
                          icon: AppGlyph.undo,
                          text: copy(
                            ne: 'त्यसपछि केही नफेरिए परिवार प्रमुखले इतिहासबाट ७ दिनभित्र फिर्ता लिन सक्नुहुन्छ।',
                            en: 'The family owner can undo in History within 7 days if nothing changes afterwards.',
                          ),
                        ),
                      ],
                      if (_submitError != null) ...[
                        const SizedBox(height: 16),
                        FamilyErrorCard(
                          key: const Key('new-branch-submit-error'),
                          message: _submitError!,
                          busy: _busy,
                          retryKey: _lostAnswer
                              ? null
                              : const Key('new-branch-submit-retry'),
                          onRetry: _lostAnswer || !canConfirm ? null : _submit,
                        ),
                      ],
                      if (_nameError != null) ...[
                        const SizedBox(height: 16),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _nameError!,
                            key: const Key('new-branch-name-error'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      FamilyPrimaryButton(
                        buttonKey: const Key('new-branch-confirm'),
                        label: preview != null && preview.peopleCount > 0
                            ? copy(
                                ne: '${branchCountText(context, preview.peopleCount)} जनालाई ${_typedDisplayName(nepali)}मा सार्नुहोस्',
                                en: preview.peopleCount == 1
                                    ? 'Move 1 person to ${_typedDisplayName(nepali)}'
                                    : 'Move ${preview.peopleCount} people to ${_typedDisplayName(nepali)}',
                              )
                            : copy(
                                ne: 'शाखा बनाउनुहोस्',
                                en: 'Make branch',
                              ),
                        onPressed: canConfirm ? _submit : null,
                      ),
                      const SizedBox(height: 6),
                      FamilyTertiaryButton(
                        buttonKey: const Key('new-branch-cancel'),
                        label: copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                        onPressed:
                            _busy ? null : () => Navigator.maybePop(context),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildAdminsSection(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          copy(
            ne: 'शाखाका व्यवस्थापक (ऐच्छिक, २ जनासम्म)',
            en: 'Branch admins (optional, up to 2)',
          ),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          copy(
            ne: 'शाखा बनाएपछि छानिएका वयस्क सदस्य व्यवस्थापक बन्नुहुन्छ। उहाँको स्वीकृति पर्खिँदैन। आफ्नै खाता चाहिन्छ।',
            en: 'Making the branch appoints the chosen adults as admins. No acceptance is asked. They need their own account.',
          ),
          style: theme.textTheme.bodySmall,
        ),
        if (_admins.length < familyBranchCreateAdminsMax) ...[
          const SizedBox(height: 10),
          BranchNeedsSecondAdminCard(count: _admins.length),
        ],
        if (_admins.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final admin in _admins)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SoftCard(
                key: Key('new-branch-admin-${admin.id}'),
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      HeritageAvatar(
                        name: admin.displayName(nepali),
                        size: 38,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          admin.displayName(nepali),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: copy(ne: 'हटाउनुहोस्', en: 'Remove'),
                        onPressed: _busy
                            ? null
                            : () => setState(() => _admins.remove(admin)),
                        icon: AppIcon(
                          AppGlyph.close,
                          size: 18,
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        if (_admins.length < familyBranchCreateAdminsMax) ...[
          const SizedBox(height: 8),
          if (_pickingAdmin)
            SoftCard(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PersonFinder(
                      key: const Key('new-branch-admin-finder'),
                      api: widget.api,
                      labelAbove: true,
                      hint: copy(ne: 'नाम लेख्नुहोस्', en: 'Type a name'),
                      label: copy(
                        ne: 'व्यवस्थापकको नाम खोज्नुहोस्',
                        en: 'Search admin name',
                      ),
                      note: _adminPickNote,
                      enabled: !_busy,
                      onTap: (person) => setState(() {
                        _admins.add(person);
                        _pickingAdmin = false;
                      }),
                      trailing: (_) => AppIcon(
                        AppGlyph.plus,
                        size: 18,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => setState(() => _pickingAdmin = false),
                      child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close')),
                    ),
                  ],
                ),
              ),
            )
          else
            FamilySecondaryButton(
              buttonKey: const Key('new-branch-add-admin'),
              icon: AppIcon(AppGlyph.addPerson, size: 18, color: colors.text),
              label: copy(
                ne: 'व्यवस्थापक छान्नुहोस्',
                en: 'Choose an admin',
              ),
              onPressed:
                  _busy ? null : () => setState(() => _pickingAdmin = true),
            ),
        ],
      ],
    );
  }
}

class _AncestorPreviewCard extends StatelessWidget {
  const _AncestorPreviewCard({
    required this.ancestor,
    required this.familyName,
    required this.preview,
    required this.loading,
    required this.busy,
    required this.onChange,
  });

  final FamilyBranchPerson ancestor;
  final String familyName;
  final FamilyBranchPreview? preview;
  final bool loading;
  final bool busy;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final name = ancestor.name(nepali);

    final avatar = CustomPaint(
      painter: FamilyRingPainter(color: colors.accent, strokeWidth: 2),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: HeritageAvatar(name: name, size: 42),
      ),
    );

    final changeButton = FilledButton(
      key: const Key('new-branch-change-ancestor'),
      style: FilledButton.styleFrom(
        backgroundColor: colors.stone,
        foregroundColor: colors.text,
        disabledBackgroundColor: colors.field,
        disabledForegroundColor: colors.muted,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
      onPressed: busy ? null : onChange,
      child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change')),
    );

    final nameBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(familyName, style: theme.textTheme.bodySmall),
      ],
    );

    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(ne: 'छानिएका पुर्खा', en: 'Chosen ancestor'),
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: BorderRadius.circular(16),
              ),
              child: large
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            avatar,
                            const SizedBox(width: 12),
                            Expanded(child: nameBlock),
                          ],
                        ),
                        const SizedBox(height: 12),
                        changeButton,
                      ],
                    )
                  : Row(
                      children: [
                        avatar,
                        const SizedBox(width: 12),
                        Expanded(child: nameBlock),
                        const SizedBox(width: 8),
                        changeButton,
                      ],
                    ),
            ),
            if (loading) ...[
              const SizedBox(height: 12),
              const LoadingCard(height: 64),
            ] else if (preview != null && preview!.byChild.isNotEmpty) ...[
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: Center(
                  child: Container(
                    width: 2,
                    height: 14,
                    color: colors.accent,
                  ),
                ),
              ),
              if (large || preview!.byChild.length > 3)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < preview!.byChild.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _ChildCountTile(
                        child: preview!.byChild[i],
                        nepali: nepali,
                      ),
                    ],
                  ],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < preview!.byChild.length; i++)
                      Expanded(
                        child: Column(
                          children: [
                            if (preview!.byChild.length > 1)
                              ExcludeSemantics(
                                child: SizedBox(
                                  height: 2,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Container(
                                          color: i == 0
                                              ? null
                                              : colors.accent,
                                        ),
                                      ),
                                      Expanded(
                                        child: Container(
                                          color: i == preview!.byChild.length - 1
                                              ? null
                                              : colors.accent,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ExcludeSemantics(
                              child: Container(
                                width: 2,
                                height: 10,
                                color: colors.accent,
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.only(
                                left: i == 0 ? 0 : 4,
                                right: i == preview!.byChild.length - 1 ? 0 : 4,
                              ),
                              child: SizedBox(
                                width: double.infinity,
                                child: _ChildCountTile(
                                  child: preview!.byChild[i],
                                  nepali: nepali,
                                  compact: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChildCountTile extends StatelessWidget {
  const _ChildCountTile({
    required this.child,
    required this.nepali,
    this.compact = false,
  });

  final FamilyBranchPreviewChild child;
  final bool nepali;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final countLabel = branchPeopleLabel(context, child.peopleCount);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 14,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(
            child.name(nepali),
            textAlign: compact ? TextAlign.center : TextAlign.start,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            countLabel,
            textAlign: compact ? TextAlign.center : TextAlign.start,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.muted,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _MoveSummaryCard extends StatelessWidget {
  const _MoveSummaryCard({
    required this.ancestorName,
    required this.branchName,
    required this.peopleCount,
  });

  final String ancestorName;
  final String branchName;
  final int peopleCount;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final countText = branchCountText(context, peopleCount);
    return SoftCard(
      key: const Key('new-branch-preview-summary'),
      margin: EdgeInsets.zero,
      color: colors.softPeach,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(
                ne: '$ancestorNameबाट $branchName सुरु हुन्छ।',
                en: '$branchName starts from $ancestorName.',
              ),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  AppIcon(AppGlyph.people, size: 22, color: colors.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      copy(
                        ne: 'यसले $countText जनालाई सार्नेछ',
                        en: peopleCount == 1
                            ? 'This moves 1 person'
                            : 'This moves $countText people',
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              copy(
                ne: 'सबै जना परिवारमै रहनुहुन्छ। पछि थपिने सन्तान आफैँ यही शाखामा जोडिन्छन्।',
                en: 'Everyone stays in the family. Children added later join this branch by themselves.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
            ),
          ],
        ),
      ),
    );
  }
}
