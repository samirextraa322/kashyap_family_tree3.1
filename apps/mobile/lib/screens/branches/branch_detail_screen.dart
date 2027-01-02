import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/heritage.dart';
import '../../widgets/label_above.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/person_finder.dart';
import '../new_family/family_page_parts.dart';
import '../person_detail_screen.dart';
import 'branch_outside_screen.dart';
import 'branch_privacy_setting_screen.dart';
import 'branches_shared.dart';

/// Screen 3: branch page showing people, admins (add/remove/step down),
/// rename (owner), privacy settings entry (branch admin), and history with
/// 7-day undo (owner).
class BranchDetailScreen extends StatefulWidget {
  const BranchDetailScreen({
    super.key,
    required this.api,
    required this.branchId,
    this.initial,
    this.onOpenPrivacy,
    this.onBecameOutsideView,
  });

  final GenealogyApiService api;
  final String branchId;
  final FamilyBranch? initial;
  final Future<FamilyBranchDetail?> Function(FamilyBranchDetail branch)?
      onOpenPrivacy;
  final VoidCallback? onBecameOutsideView;

  @override
  State<BranchDetailScreen> createState() => _BranchDetailScreenState();
}

class _BranchDetailScreenState extends State<BranchDetailScreen> {
  late final int _session;
  FamilyBranchDetail? _detail;
  List<FamilyBranchChange>? _changes;
  String? _changesError;
  bool _loading = true;
  bool _busy = false;
  bool _pickingAdmin = false;
  bool _offered = false;
  String? _problem;
  PersonSummary? _retryAdmin;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _retryAdmin = null;
        _detail = null;
        _changes = null;
        _changesError = null;
        _problem = null;
        _pickingAdmin = false;
        _busy = false;
        _loading = false;
      });
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _problem = null;
      _retryAdmin = null;
    });
    try {
      final detail = await loadFamilyBranch(widget.api, widget.branchId);
      if (!_current) return;
      if (detail.isOutsideView) {
        if (widget.onBecameOutsideView != null) {
          widget.onBecameOutsideView!();
        } else if (mounted) {
          await Navigator.pushReplacement<void, void>(
            context,
            MaterialPageRoute<void>(
              builder: (_) => BranchOutsideScreen(
                api: widget.api,
                branchId: detail.branchId,
                initial: detail,
              ),
            ),
          );
        }
        return;
      }
      setState(() {
        _detail = detail;
        _loading = false;
      });
      if (detail.canManage || detail.isAdmin) {
        await _loadChanges(detail.familyId);
      }
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _loadChanges(String familyId) async {
    if (!_current) return;
    try {
      final changes = await loadFamilyBranchChanges(widget.api, familyId);
      if (!_current) return;
      setState(() {
        _changes = changes;
        _changesError = null;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _changesError = familyBranchError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _rename() async {
    final detail = _detail;
    if (!_current || _busy || detail == null || !detail.canManage) return;
    final edited = await showDialog<({String ne, String en})>(
      context: context,
      builder: (_) => _RenameDialog(detail: detail),
    );
    if (edited == null || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
      _retryAdmin = null;
    });
    try {
      final after = await renameFamilyBranch(
        widget.api,
        detail.branchId,
        nameNepali: edited.ne,
        nameEnglish: edited.en,
        version: detail.version,
      );
      if (!_current) return;
      setState(() => _detail = after);
    } catch (error) {
      if (!mounted || !_current) return;
      final said = familyBranchError(error, nepali: context.usesNepali);
      await _load();
      if (mounted && _current) setState(() => _problem = said);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _addAdmin(PersonSummary person) async {
    final detail = _detail;
    if (!_current || _busy || detail == null) return;
    final copy = context.launchText;
    final name = person.displayName(context.usesNepali);
    final sure = await showBranchConfirmDialog(
      context,
      title: copy(ne: 'व्यवस्थापक बनाउने?', en: 'Make branch admin?'),
      body: copy(
        ne: '$name तुरुन्तै व्यवस्थापक बन्नुहुन्छ र शाखाको गोपनीयता बदल्न सक्नुहुन्छ। उहाँको स्वीकृति पर्खिँदैन। परिवार प्रमुख बदलिँदैन।',
        en: '$name becomes an admin now and can change branch privacy. No acceptance is asked. The family owner stays the same.',
      ),
      yesLabel: copy(ne: 'बनाउनुहोस्', en: 'Make admin'),
      yesKey: const Key('branch-add-admin-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
      _pickingAdmin = false;
      _retryAdmin = person;
    });
    try {
      final after = await addFamilyBranchAdmin(
        widget.api,
        detail.branchId,
        personId: person.id,
      );
      if (!_current) return;
      setState(() {
        _detail = after;
        _retryAdmin = null;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _removeAdmin(FamilyBranchAdmin admin) async {
    final detail = _detail;
    final personId = admin.personId;
    if (!_current || _busy || detail == null || personId == null) return;
    final copy = context.launchText;
    final name = admin.name(context.usesNepali);
    final sure = await showBranchConfirmDialog(
      context,
      title: admin.me
          ? copy(ne: 'व्यवस्थापक पद छोड्ने?', en: 'Stop being an admin?')
          : copy(ne: 'व्यवस्थापकबाट हटाउने?', en: 'Remove as admin?'),
      body: admin.me
          ? copy(
              ne: 'तपाईं यही शाखामा रहनुहुन्छ, तर व्यवस्थापक रहनुहुने छैन।',
              en: 'You stay in this branch, but will no longer be an admin.',
            )
          : copy(
              ne: '$name यही शाखामा रहनुहुन्छ, तर व्यवस्थापक रहनुहुने छैन।',
              en: '$name stays in this branch, but will no longer be an admin.',
            ),
      yesLabel: admin.me
          ? copy(ne: 'छोड्नुहोस्', en: 'Step down')
          : copy(ne: 'हटाउनुहोस्', en: 'Remove'),
      yesKey: const Key('branch-remove-admin-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
      _retryAdmin = null;
    });
    try {
      final after = await removeFamilyBranchAdmin(
        widget.api,
        detail.branchId,
        personId: personId,
      );
      if (!_current) return;
      setState(() => _detail = after);
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _undoChange(FamilyBranchChange change) async {
    final detail = _detail;
    if (!_current || _busy || detail == null || !change.canUndo) return;
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final sure = await showBranchConfirmDialog(
      context,
      title: copy(ne: 'परिवर्तन फिर्ता लिने?', en: 'Undo this change?'),
      body: copy(
        ne: '${branchChangeHeadline(context, change)} फिर्ता गरिनेछ। पछि केही फेरिएको भए सर्भरले रोक्नेछ।',
        en: '${branchChangeHeadline(context, change)} will be undone. If something changed since, the server will stop it.',
      ),
      yesLabel: copy(ne: 'फिर्ता लिनुहोस्', en: 'Undo'),
      yesKey: const Key('branch-history-undo-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
      _retryAdmin = null;
    });
    try {
      await undoFamilyBranchChange(widget.api, change.changeId);
      if (!_current) return;
      await _load();
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = isConnectionProblem(error)
            ? copy(
                ne: 'जवाफ आएन। फेरि जाँच गरेर प्रयास गर्नुहोस्।',
                en: 'No answer came. Refresh and check before trying again.',
              )
            : familyBranchError(error, nepali: nepali);
      });
      await _loadChanges(detail.familyId);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _openPrivacy() async {
    final detail = _detail;
    if (!_current || _busy || detail == null || !detail.isAdmin) return;
    final updated = widget.onOpenPrivacy != null
        ? await widget.onOpenPrivacy!(detail)
        : await Navigator.push<FamilyBranchDetail>(
            context,
            MaterialPageRoute<FamilyBranchDetail>(
              builder: (_) => BranchPrivacySettingScreen(
                api: widget.api,
                branch: detail,
              ),
            ),
          );
    if (updated != null && _current) {
      setState(() => _detail = updated);
    } else if (_current) {
      await _load();
    }
  }

  Future<void> _offerToLookAfter() async {
    final detail = _detail;
    if (!_current || _busy || detail == null || !detail.canOfferToLookAfter) {
      return;
    }
    final copy = context.launchText;
    final sure = await showBranchConfirmDialog(
      context,
      title: copy(
        ne: 'हेरचाह गर्ने प्रस्ताव राख्ने?',
        en: 'Offer to look after this branch?',
      ),
      body: copy(
        ne: 'तपाईंको नाम मात्र परिवार प्रमुखलाई पठाइनेछ। उहाँले व्यवस्थापक छान्नुभएपछि खबर आउनेछ।',
        en: 'Only your name will be sent to the family owner. You will be told once an admin is chosen.',
      ),
      yesLabel: copy(ne: 'प्रस्ताव राख्नुहोस्', en: 'Send offer'),
      yesKey: const Key('branch-detail-offer-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final after = await offerToLookAfterBranch(widget.api, detail.branchId);
      if (!_current) return;
      setState(() {
        _detail = after;
        _offered = true;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  String? _adminPickNote(PersonSummary p) {
    final copy = context.launchText;
    final detail = _detail;
    if (detail != null &&
        detail.admins.any((a) => a.personId != null && a.personId == p.id)) {
      return copy(ne: 'पहिले नै व्यवस्थापक', en: 'Already an admin');
    }
    if (detail != null && !detail.members.any((m) => m.personId == p.id)) {
      return copy(
        ne: 'यस शाखाका सदस्य हुनुहुन्न',
        en: 'Not a member of this branch',
      );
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
    final detail = _detail;
    final retryAdmin = _retryAdmin;
    final title = detail?.name(nepali) ??
        widget.initial?.name(nepali) ??
        copy(ne: 'शाखा', en: 'Branch');

    return Scaffold(
      body: !_current
          ? const SafeArea(child: BranchSessionChangedView())
          : SafeArea(
              child: RefreshIndicator(
                onRefresh: _load,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: pageInsets(
                    context,
                    const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FamilyPageTopBar(
                        title: title,
                        onBack: () => Navigator.maybePop(context),
                        backKey: const Key('branch-detail-back'),
                      ),
                      const SizedBox(height: 16),
                      if (_busy) ...[
                        const BusyLine(),
                        const SizedBox(height: 12),
                      ],
                      if (_problem != null) ...[
                        FamilyErrorCard(
                          key: const Key('branch-detail-problem'),
                          message: _problem!,
                          busy: _loading || _busy,
                          retryKey: detail == null
                              ? const Key('branch-detail-retry')
                              : retryAdmin != null ? const Key('branch-admin-retry') : null,
                          onRetry: detail == null ? _load
                              : retryAdmin != null ? () => _addAdmin(retryAdmin) : null,
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (_loading && detail == null)
                        const FamilyLoadingBody(cardCount: 3, showRows: true)
                      else if (detail != null)
                        ..._buildContent(context, detail),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  List<Widget> _buildContent(BuildContext context, FamilyBranchDetail detail) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final name = detail.name(nepali);
    final ancestorName = detail.firstAncestor?.name(nepali);
    final canAddAdmin = detail.admins.length < familyBranchMaxAdmins &&
        (detail.isPrivate ? detail.isAdmin : detail.canManage);
    final canRemoveOtherAdmin = detail.canManage && !detail.isPrivate;

    return [
      SoftCard(
        margin: EdgeInsets.zero,
        color: detail.isPrivate ? colors.softPeach : colors.stone,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              HeritageAvatar(name: name, size: 64),
              const SizedBox(height: 12),
              Semantics(
                header: true,
                child: Text(
                  name,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  if (detail.isPrivate)
                    const BranchPrivatePill(onWhite: true)
                  else
                    SoftPill(
                      copy(ne: 'खुला शाखा', en: 'Open branch'),
                      background: colors.raised,
                      foreground: colors.text,
                    ),
                  SoftPill(
                    branchPeopleLabel(context, detail.peopleCount),
                    background: colors.raised,
                    foreground: colors.text,
                  ),
                  if (detail.isMember)
                    SoftPill(
                      copy(ne: 'तपाईं यहाँ हुनुहुन्छ', en: 'You belong here'),
                      background: colors.green.withValues(alpha: 0.14),
                      foreground: colors.green,
                    ),
                ],
              ),
              if (ancestorName != null) ...[
                const SizedBox(height: 10),
                Text(
                  copy(
                    ne: 'पहिलो पुर्खा: $ancestorName',
                    en: 'First ancestor: $ancestorName',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      if (detail.canManage || detail.isAdmin) ...[
        const SizedBox(height: 12),
        if (detail.canManage)
          SoftCard(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: LinkRow(
              key: const Key('branch-rename-row'),
              glyph: AppGlyph.edit,
              title: copy(ne: 'शाखाको नाम बदल्नुहोस्', en: 'Rename branch'),
              onTap: _busy ? null : _rename,
            ),
          ),
        if (detail.isAdmin) ...[
          if (detail.canManage) const SizedBox(height: 8),
          SoftCard(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: LinkRow(
              key: const Key('branch-privacy-row'),
              glyph: AppGlyph.lock,
              title: copy(ne: 'शाखाको गोपनीयता', en: 'Branch privacy'),
              subtitle: detail.isPrivate
                  ? copy(
                      ne: 'यो शाखा अहिले निजी छ',
                      en: 'This branch is private right now',
                    )
                  : copy(
                      ne: 'यो शाखा अहिले खुला छ',
                      en: 'This branch is open right now',
                    ),
              onTap: _busy ? null : _openPrivacy,
            ),
          ),
        ],
      ],
      const SizedBox(height: 24),
      Semantics(
        header: true,
        child: Text(
          copy(ne: 'व्यवस्थापक', en: 'Admins'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (detail.needsSecondAdmin) ...[
        const SizedBox(height: 8),
        BranchNeedsSecondAdminCard(count: detail.admins.length),
      ],
      if (detail.canOfferToLookAfter) ...[
        const SizedBox(height: 10),
        SoftCard(
          key: const Key('branch-detail-offer-card'),
          margin: EdgeInsets.zero,
          color: colors.marigoldSoft,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _offered
                      ? copy(
                          ne: 'तपाईंको प्रस्ताव परिवार प्रमुखलाई पठाइसकिएको छ।',
                          en: 'Your offer has been sent to the family owner.',
                        )
                      : copy(
                          ne: 'यो निजी शाखामा अहिले व्यवस्थापक हुनुहुन्न। तपाईंले हेरचाह गर्ने प्रस्ताव राख्न सक्नुहुन्छ।',
                          en: 'This private branch has no admin left. You can offer to look after it.',
                        ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.marigoldInk,
                  ),
                ),
                if (!_offered) ...[
                  const SizedBox(height: 12),
                  FamilyPrimaryButton(
                    buttonKey: const Key('branch-detail-offer-button'),
                    label: copy(
                      ne: 'हेरचाह गर्ने प्रस्ताव राख्नुहोस्',
                      en: 'Offer to look after it',
                    ),
                    onPressed: _busy ? null : _offerToLookAfter,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
      if (detail.isPrivate && detail.canManage && !detail.isAdmin) ...[
        const SizedBox(height: 8),
        FamilyInfoNote(
          key: const Key('branch-private-admins-decide'),
          glyph: AppGlyph.lock,
          text: copy(
            ne: 'यो निजी शाखा हो। यसका व्यवस्थापक यसकै व्यवस्थापकले मात्र छान्नुहुन्छ।',
            en: 'This branch is private. Only its own admins choose its admins.',
          ),
        ),
      ],
      const SizedBox(height: 8),
      if (detail.admins.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            copy(
              ne: 'अहिले कुनै व्यवस्थापक हुनुहुन्न।',
              en: 'No admins yet.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
          ),
        )
      else
        for (final admin in detail.admins)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SoftCard(
              key: Key('branch-admin-${admin.personId ?? admin.nameEnglish}'),
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        HeritageAvatar(name: admin.name(nepali), size: 42),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                admin.name(nepali),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (admin.me)
                                Text(
                                  copy(ne: 'तपाईं', en: 'You'),
                                  style: theme.textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (admin.personId != null &&
                        (admin.me || canRemoveOtherAdmin))
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          key: Key('branch-remove-admin-${admin.personId}'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _busy ? null : () => _removeAdmin(admin),
                          child: Text(
                            admin.me
                                ? copy(
                                    ne: 'व्यवस्थापक पद छोड्नुहोस्',
                                    en: 'Step down',
                                  )
                                : copy(
                                    ne: 'व्यवस्थापकबाट हटाउनुहोस्',
                                    en: 'Remove as admin',
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      if (canAddAdmin) ...[
        const SizedBox(height: 6),
        if (_pickingAdmin)
          SoftCard(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PersonFinder(
                    key: const Key('branch-admin-finder'),
                    api: widget.api,
                    labelAbove: true,
                    hint: copy(ne: 'नाम लेख्नुहोस्', en: 'Type a name'),
                    label: copy(
                      ne: 'नयाँ व्यवस्थापक खोज्नुहोस्',
                      en: 'Search for an admin',
                    ),
                    note: _adminPickNote,
                    enabled: !_busy,
                    onTap: _addAdmin,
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
          FamilyPrimaryButton(
            buttonKey: const Key('branch-add-admin'),
            icon: const AppIcon(
              AppGlyph.addPerson,
              size: 18,
              color: AppTheme.onSindoor,
            ),
            label: copy(ne: 'व्यवस्थापक थप्नुहोस्', en: 'Add an admin'),
            onPressed:
                _busy ? null : () => setState(() => _pickingAdmin = true),
          ),
      ],
      const SizedBox(height: 24),
      Semantics(
        header: true,
        child: Text(
          copy(
            ne: 'यस शाखाका सदस्यहरू',
            en: 'People in this branch',
          ),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (detail.members.isEmpty)
        Text(
          copy(
            ne: 'अहिले देखाउन सदस्यहरू छैनन्।',
            en: 'No people to show right now.',
          ),
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
        )
      else
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final person in detail.members)
                LinkRow(
                  key: Key('branch-person-${person.personId}'),
                  leading: HeritageAvatar(
                    name: person.name(nepali),
                    size: 40,
                  ),
                  title: person.name(nepali),
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => PersonDetailScreen(
                        personId: person.personId,
                        apiService: widget.api,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      if (detail.canManage || detail.isAdmin) ...[
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: Text(
            copy(ne: 'इतिहास', en: 'History'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _buildHistory(context, detail),
      ],
      const SizedBox(height: 20),
      const BranchAdminWebsiteNote(),
    ];
  }

  Widget _buildHistory(BuildContext context, FamilyBranchDetail detail) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final changes = _changes;
    if (_changesError != null && changes == null) {
      return FamilyErrorCard(
        key: const Key('branch-history-error'),
        message: _changesError!,
        retryKey: const Key('branch-history-retry'),
        onRetry: () => _loadChanges(detail.familyId),
      );
    }
    if (changes == null) {
      return const LoadingRows(count: 2);
    }
    if (changes.isEmpty) {
      return Text(
        copy(
          ne: 'अहिलेसम्म कुनै परिवर्तन भएको छैन।',
          en: 'No changes recorded yet.',
        ),
        key: const Key('branch-history-empty'),
        style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final change in changes)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SoftCard(
              key: Key('branch-change-${change.changeId}'),
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          branchChangeHeadline(context, change),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (change.undoneAt != null)
                          SoftPill(
                            copy(ne: 'फिर्ता लिइयो', en: 'Undone'),
                            background: colors.raised,
                            foreground: colors.muted,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (change.kind != FamilyBranchChangeKind.madePrivate &&
                            change.kind != FamilyBranchChangeKind.madeOpen)
                          branchPeopleLabel(context, change.peopleCount),
                        if (branchDateText(context, change.madeAt, withTime: true)
                            case final made?)
                          made,
                        change.byName(nepali) ??
                            copy(ne: 'नाम उपलब्ध छैन', en: 'Name unavailable'),
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (change.canUndo && detail.canManage) ...[
                      const SizedBox(height: 8),
                      if (branchDateText(context, change.undoUntil)
                          case final until?)
                        Text(
                          copy(
                            ne: '७ दिनभित्र फिर्ता लिन सकिन्छ · अन्तिम दिन: $until',
                            en: 'Undo within 7 days · Last day: $until',
                          ),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.accent,
                          ),
                        ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          key: Key('branch-change-undo-${change.changeId}'),
                          style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _busy ? null : () => _undoChange(change),
                          child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Undo')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.detail});

  final FamilyBranchDetail detail;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _ne;
  late final TextEditingController _en;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ne = TextEditingController(text: widget.detail.nameNepali ?? '');
    _en = TextEditingController(text: widget.detail.nameEnglish ?? '');
  }

  @override
  void dispose() {
    _ne.dispose();
    _en.dispose();
    super.dispose();
  }

  void _save() {
    final copy = context.launchText;
    final ne = _ne.text.trim();
    final en = _en.text.trim();
    if (ne.isEmpty && en.isEmpty) {
      setState(() {
        _error = copy(
          ne: 'कम्तीमा एउटा भाषामा नाम लेख्नुहोस्।',
          en: 'Write a name in at least one language.',
        );
      });
      return;
    }
    if (ne.runes.length > familyBranchNameLimit ||
        en.runes.length > familyBranchNameLimit) {
      setState(() {
        _error = copy(
          ne: 'नाम धेरै लामो भयो। ६० अक्षरभित्र लेख्नुहोस्।',
          en: 'That name is too long. Keep it within 60 characters.',
        );
      });
      return;
    }
    Navigator.pop(context, (ne: ne, en: en));
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return AppDialog(
      scrollable: true,
      title: Text(copy(ne: 'शाखाको नाम बदल्नुहोस्', en: 'Rename branch')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabelAbove(
            label: copy(ne: 'नाम (नेपालीमा)', en: 'Name in Nepali'),
            field: TextField(
              key: const Key('branch-rename-ne'),
              controller: _ne,
              maxLength: familyBranchNameLimit,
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
              key: const Key('branch-rename-en'),
              controller: _en,
              maxLength: familyBranchNameLimit,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                hintText: copy(ne: 'नाम लेख्नुहोस्', en: 'Type the name'),
                hintMaxLines: 3,
                counterText: '',
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const Key('branch-rename-error'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.colors.accent,
                  ),
            ),
          ],
          const SizedBox(height: 20),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.pop(context),
                child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
              ),
              FilledButton(
                key: const Key('branch-rename-save'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _save,
                child: Text(copy(ne: 'राख्नुहोस्', en: 'Save')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
