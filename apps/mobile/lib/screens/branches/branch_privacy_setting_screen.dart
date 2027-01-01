import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../new_family/family_page_parts.dart';
import 'branches_shared.dart';

/// Screen 14: private switch for an admin of a branch. Explains in simple words
/// what others will and will not see, that connected relatives still see each
/// other, that everyone is told, and that it can be changed once every 24 hours.
class BranchPrivacySettingScreen extends StatefulWidget {
  const BranchPrivacySettingScreen({
    super.key,
    required this.api,
    required this.branch,
  });

  final GenealogyApiService api;
  final FamilyBranchDetail branch;

  @override
  State<BranchPrivacySettingScreen> createState() =>
      _BranchPrivacySettingScreenState();
}

class _BranchPrivacySettingScreenState
    extends State<BranchPrivacySettingScreen> {
  late final int _session;
  late FamilyBranchDetail _branch;
  late bool _wantedPrivate;
  bool _busy = false;
  bool _saved = false;
  bool _tooSoon = false;
  bool _needsCheck = false;
  String? _problem;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _branch = widget.branch;
    _wantedPrivate = widget.branch.isPrivate;
    widget.api.sessionChanges.addListener(_changed);
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _busy = false;
        _problem = null;
      });
    }
  }

  Future<void> _save() async {
    if (!_current ||
        _busy ||
        _needsCheck ||
        !_branch.isAdmin ||
        _wantedPrivate == _branch.isPrivate) {
      return;
    }
    final copy = context.launchText;
    final name = _branch.name(context.usesNepali);
    final sure = await showBranchConfirmDialog(
      context,
      title: _wantedPrivate
          ? copy(ne: '$name निजी बनाउने?', en: 'Make $name private?')
          : copy(ne: '$name खुला गर्ने?', en: 'Open $name again?'),
      body: _wantedPrivate
          ? copy(
              ne: 'अरू शाखाले नाम, पहिलो पुर्खा र जोडिएका नातेदार मात्र देख्नुहुन्छ। सदस्य र परिवार प्रमुखलाई खबर जान्छ। २४ घण्टाभित्र फेरि बदल्न मिल्दैन।',
              en: 'Other branches will see only the name, first ancestor, and connected relatives. Members and the family owner are told. You cannot change it back for 24 hours.',
            )
          : copy(
              ne: 'अब परिवारका अरू सदस्यले पनि $nameका विवरण देख्न सक्नुहुन्छ। सदस्य र परिवार प्रमुखलाई खबर जान्छ। २४ घण्टाभित्र फेरि बदल्न मिल्दैन।',
              en: 'Other members of the family will be able to see $name again. Members and the family owner are told. You cannot change it back for 24 hours.',
            ),
      yesLabel: _wantedPrivate
          ? copy(ne: 'निजी बनाउनुहोस्', en: 'Make private')
          : copy(ne: 'खुला गर्नुहोस्', en: 'Make open'),
      yesKey: const Key('branch-privacy-confirm-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _saved = false;
      _tooSoon = false;
      _problem = null;
    });
    try {
      final updated = await setFamilyBranchPrivacy(
        widget.api,
        _branch.branchId,
        isPrivate: _wantedPrivate,
      );
      if (!_current) return;
      setState(() {
        _branch = updated;
        _wantedPrivate = updated.isPrivate;
        _saved = true;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      final code = error is ApiRequestException ? error.errorCode : null;
      setState(() {
        _tooSoon = code == 'BRANCH_PRIVACY_TOO_SOON';
        _needsCheck = isConnectionProblem(error);
        _problem = _needsCheck
            ? copy(
                ne: 'जवाफ आएन। सुरक्षित भयो कि भएन फेरि जाँच गर्नुहोस्।',
                en: 'No reply. Check whether the setting was saved.',
              )
            : familyBranchError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _checkSaved() async {
    if (!_current || _busy) return;
    setState(() => _busy = true);
    try {
      final after = await loadFamilyBranch(widget.api, _branch.branchId);
      if (!_current) return;
      setState(() {
        _branch = after;
        _saved = after.isPrivate == _wantedPrivate;
        _needsCheck = false;
        _problem = null;
      });
    } catch (_) {
      // Keep the unknown state and the choice; the same read can be retried.
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final branchName = _branch.name(nepali);
    final ancestorName = _branch.firstAncestor?.name(nepali);
    final canSave = !_busy &&
        _branch.isAdmin &&
        !_tooSoon &&
        !_needsCheck &&
        _wantedPrivate != _branch.isPrivate;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _branch);
      },
      child: Scaffold(
        body: !_current
            ? const SafeArea(child: BranchSessionChangedView())
            : SafeArea(
                child: SingleChildScrollView(
                  padding: pageInsets(
                    context,
                    const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FamilyPageTopBar(
                        title: copy(
                          ne: 'शाखाको गोपनीयता',
                          en: 'Branch privacy',
                        ),
                        badge: _branch.isAdmin
                            ? copy(ne: 'व्यवस्थापक', en: 'Admin')
                            : null,
                        onBack: () => Navigator.pop(context, _branch),
                        backKey: const Key('branch-privacy-back'),
                      ),
                      const SizedBox(height: 18),
                      if (_busy) ...[
                        const BusyLine(),
                        const SizedBox(height: 12),
                      ],
                      if (!_branch.isAdmin)
                        SoftCard(
                          key: const Key('branch-privacy-non-admin'),
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                FamilyIconCircle(
                                  size: 56,
                                  background: colors.softPeach,
                                  child: AppIcon(
                                    AppGlyph.lock,
                                    size: 24,
                                    color: colors.accent,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  branchName,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  copy(
                                    ne: '$branchNameका व्यवस्थापकले मात्र यो सेटिङ बदल्न सक्नुहुन्छ।',
                                    en: 'Only a $branchName admin can change this setting.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        )
                      else ...[
                        SoftCard(
                          margin: EdgeInsets.zero,
                          color: colors.softPeach,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: _buildToggleRow(
                              context,
                              branchName: branchName,
                              large: large,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (_wantedPrivate) ...[
                        SoftCard(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    FamilyIconCircle(
                                      size: 40,
                                      background: colors.raised,
                                      child: Icon(
                                        Icons.visibility_outlined,
                                        size: 20,
                                        color: colors.text,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        copy(
                                          ne: 'अरू शाखाले के देख्नेछन्',
                                          en: 'What other branches will see',
                                        ),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                _PrivacyLine(
                                  glyph: AppGlyph.check,
                                  color: colors.accent,
                                  text: copy(
                                    ne: 'शाखाको नाम ($branchName)',
                                    en: 'The branch name ($branchName)',
                                  ),
                                ),
                                if (ancestorName != null) ...[
                                  const SizedBox(height: 8),
                                  _PrivacyLine(
                                    glyph: AppGlyph.check,
                                    color: colors.accent,
                                    text: copy(
                                      ne: 'पहिलो पुर्खा ($ancestorName)',
                                      en: 'The first ancestor ($ancestorName)',
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  _PrivacyLine(
                                    glyph: AppGlyph.check,
                                    color: colors.accent,
                                    text: copy(
                                      ne: '$ancestorNameभन्दा माथिका साझा पुर्खा',
                                      en: 'Shared ancestors above $ancestorName',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        SoftCard(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    FamilyIconCircle(
                                      size: 40,
                                      background: colors.raised,
                                      child: Icon(
                                        Icons.visibility_off_outlined,
                                        size: 20,
                                        color: colors.muted,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        copy(
                                          ne: 'अरू शाखाले के देख्नेछैनन्',
                                          en: 'What other branches will not see',
                                        ),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                _PrivacyLine(
                                  icon: Icons.visibility_off_outlined,
                                  color: colors.muted,
                                  text: copy(
                                    ne: '$branchNameका अरू जीवित सदस्य',
                                    en: 'Other living people in $branchName',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                _PrivacyLine(
                                  icon: Icons.visibility_off_outlined,
                                  color: colors.muted,
                                  text: copy(
                                    ne: '$branchNameलाई पठाइएका पोस्ट र कार्यक्रम',
                                    en: 'Posts and events sent to $branchName',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  copy(
                                    ne: 'यो नियम दुवैतिर बराबर लागू हुन्छ।',
                                    en: 'This works both ways for other branches too.',
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        SoftCard(
                          margin: EdgeInsets.zero,
                          color: colors.green.withValues(alpha: 0.12),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    FamilyIconCircle(
                                      size: 40,
                                      background: colors.raised,
                                      child: FamilyLinkGlyph(
                                        color: colors.green,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        copy(
                                          ne: 'जोडिएका नातेदारहरू एकअर्कालाई देखिरहन्छन्',
                                          en: 'Connected relatives still see each other',
                                        ),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  copy(
                                    ne: 'नजिकका नातेदार र विवाहबाट जोडिएका घरपरिवार एकअर्कालाई देख्न, कुरा गर्न र कार्यक्रममा निम्ता पठाउन सक्छन्।',
                                    en: 'Close relatives and married-in households keep seeing each other, chatting, and inviting each other to events.',
                                  ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ] else
                          FamilyInfoNote(
                            icon: Icons.visibility_outlined,
                            text: copy(ne: 'परिवारका अरू शाखाले यस शाखाका मानिस हेर्न सक्नुहुन्छ।', en: 'Other branches of the family can see the people of this branch.'),
                          ),
                        const SizedBox(height: 14),
                        FamilyInfoNote(
                          glyph: AppGlyph.clock,
                          text: copy(
                            ne: 'शाखाका सबै सदस्य र परिवार प्रमुखलाई खबर जान्छ। २४ घण्टामा एक पटक मात्र बदल्न सकिन्छ।',
                            en: 'Everyone in the branch and the family owner are told. This can be changed once every 24 hours.',
                          ),
                        ),
                        if (_saved) ...[
                          const SizedBox(height: 14),
                          Semantics(
                            liveRegion: true,
                            child: SoftCard(
                              key: const Key('branch-privacy-saved'),
                              margin: EdgeInsets.zero,
                              color: colors.green.withValues(alpha: 0.12),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    AppIcon(
                                      AppGlyph.check,
                                      size: 18,
                                      color: colors.green,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        copy(
                                          ne: 'गोपनीयता सेटिङ सुरक्षित भयो।',
                                          en: 'Privacy setting saved.',
                                        ),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                          color: colors.text,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (_problem != null) ...[
                          const SizedBox(height: 14),
                          if (_needsCheck)
                            SoftCard(
                              key: const Key('branch-privacy-error'),
                              margin: EdgeInsets.zero,
                              color: colors.softPeach,
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(_problem!),
                                    const SizedBox(height: 14),
                                    FamilySecondaryButton(
                                      buttonKey: const Key('branch-privacy-retry'),
                                      label: copy(ne: 'फेरि जाँच गर्नुहोस्', en: 'Check again'),
                                      onPressed: _busy ? null : _checkSaved,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            FamilyErrorCard(
                              key: const Key('branch-privacy-error'),
                              message: _problem!,
                              busy: _busy,
                              retryKey: _tooSoon ? null : const Key('branch-privacy-retry'),
                              onRetry: _tooSoon || !canSave ? null : _save,
                            ),
                        ],
                        const SizedBox(height: 24),
                        FamilyPrimaryButton(
                          buttonKey: const Key('branch-privacy-save'),
                          label: _wantedPrivate
                              ? copy(ne: 'निजी बनाउनुहोस्', en: 'Make private')
                              : copy(ne: 'खुला गर्नुहोस्', en: 'Make open'),
                          onPressed: canSave ? _save : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildToggleRow(
    BuildContext context, {
    required String branchName,
    required bool large,
  }) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final subtitle = _wantedPrivate == _branch.isPrivate
        ? (_branch.isPrivate
            ? copy(ne: '$branchName अहिले निजी छ।', en: '$branchName is private now.')
            : copy(ne: '$branchName अहिले खुला छ।', en: '$branchName is open now.'))
        : _wantedPrivate
        ? copy(
            ne: 'सुरक्षित गरेपछि $branchName निजी हुन्छ।',
            en: '$branchName will be private after saving.',
          )
        : copy(
            ne: 'सुरक्षित गरेपछि $branchName खुला हुन्छ।',
            en: '$branchName will be open after saving.',
          );
    final icon = FamilyIconCircle(
      background: colors.raised,
      child: AppIcon(AppGlyph.lock, size: 20, color: colors.accent),
    );
    final sw = Switch(
      key: const Key('branch-privacy-switch'),
      value: _wantedPrivate,
      onChanged: _busy || _needsCheck
          ? null
          : (value) => setState(() {
                _wantedPrivate = value;
                _saved = false;
                _problem = null;
                _tooSoon = false;
              }),
    );

    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              icon,
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  copy(ne: 'निजी शाखा', en: 'Private branch'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
          ),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerStart, child: sw),
        ],
      );
    }

    return Row(
      children: [
        icon,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy(ne: 'निजी शाखा', en: 'Private branch'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        sw,
      ],
    );
  }
}

class _PrivacyLine extends StatelessWidget {
  const _PrivacyLine({
    this.glyph,
    this.icon,
    required this.color,
    required this.text,
  });

  final AppGlyph? glyph;
  final IconData? icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: glyph != null
              ? AppIcon(glyph!, size: 17, color: color)
              : Icon(icon ?? Icons.info_outline, size: 17, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.text,
                ),
          ),
        ),
      ],
    );
  }
}
