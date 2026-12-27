import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../new_family/family_page_parts.dart';
import 'branches_shared.dart';

/// Screen 15: a private branch seen from outside. Shows only that it exists,
/// its name, and its first ancestor — nothing else for outsiders. The family
/// owner additionally sees its admins' names (no ids). When no admin is left,
/// members can offer to look after it, and the owner chooses one of those who
/// offered.
class BranchOutsideScreen extends StatefulWidget {
  const BranchOutsideScreen({
    super.key,
    required this.api,
    required this.branchId,
    this.initial,
  });

  final GenealogyApiService api;
  final String branchId;
  final FamilyBranch? initial;

  @override
  State<BranchOutsideScreen> createState() => _BranchOutsideScreenState();
}

class _BranchOutsideScreenState extends State<BranchOutsideScreen> {
  late final int _session;
  FamilyBranch? _branch;
  List<FamilyBranchAdminOffer>? _offers;
  String? _offersError;
  bool _loading = true;
  bool _busy = false;
  bool _offered = false;
  String? _problem;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _branch = widget.initial;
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
        _branch = null;
        _offers = null;
        _offersError = null;
        _problem = null;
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
    });
    try {
      final branch = await loadFamilyBranch(widget.api, widget.branchId);
      if (!_current) return;
      setState(() {
        _branch = branch;
        _loading = false;
      });
      if (branch.canManage && branch.isPrivate && branch.admins.isEmpty) {
        await _loadOffers(branch.branchId);
      }
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _loadOffers(String branchId) async {
    if (!_current) return;
    try {
      final offers = await loadBranchAdminOffers(widget.api, branchId);
      if (!_current) return;
      setState(() {
        _offers = offers;
        _offersError = null;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _offersError = familyBranchError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _offer() async {
    final branch = _branch;
    if (!_current || _busy || branch == null || !branch.canOfferToLookAfter) {
      return;
    }
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final name = branch.name(nepali);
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
      yesKey: const Key('outside-offer-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final after = await offerToLookAfterBranch(widget.api, branch.branchId);
      if (!_current) return;
      setState(() {
        _branch = after;
        _offered = true;
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = isConnectionProblem(error)
            ? copy(
                ne: 'प्रस्ताव पठाउन सकिएन। $name पहिलेकै अवस्थामा छ। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'Could not send your offer. Check your internet and try again.',
              )
            : familyBranchError(error, nepali: nepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _acceptOffer(FamilyBranchAdminOffer offer) async {
    final branch = _branch;
    if (!_current || _busy || branch == null || !branch.canManage) return;
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final personName = offer.name(nepali);
    final branchName = branch.name(nepali);
    final sure = await showBranchConfirmDialog(
      context,
      title: copy(
        ne: '$personNameलाई व्यवस्थापक बनाउने?',
        en: 'Make $personName the admin?',
      ),
      body: copy(
        ne: '$personNameले $branchNameको हेरचाह गर्नुहुनेछ। शाखा निजी नै रहनेछ र सदस्यहरूलाई खबर जानेछ।',
        en: '$personName will look after $branchName. The branch stays private and members are told.',
      ),
      yesLabel: copy(ne: 'छान्नुहोस्', en: 'Choose'),
      yesKey: const Key('outside-accept-yes'),
    );
    if (!sure || !_current) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final after = await acceptBranchAdminOffer(
        widget.api,
        branch.branchId,
        offer.offerId,
      );
      if (!_current) return;
      setState(() {
        _branch = after;
        _offers = const [];
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _problem = familyBranchError(error, nepali: nepali);
      });
      await _load();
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
    final branch = _branch;
    final name = branch?.name(nepali) ?? copy(ne: 'निजी शाखा', en: 'Private branch');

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
                        title: name,
                        badge: copy(ne: 'बाहिरी दृश्य', en: 'Outside view'),
                        onBack: () => Navigator.maybePop(context),
                        backKey: const Key('outside-branch-back'),
                      ),
                      const SizedBox(height: 18),
                      if (_busy) ...[
                        const BusyLine(),
                        const SizedBox(height: 12),
                      ],
                      if (_problem != null && branch == null)
                        FamilyErrorCard(
                          key: const Key('outside-branch-error'),
                          message: _problem!,
                          busy: _loading,
                          retryKey: const Key('outside-branch-retry'),
                          onRetry: _load,
                        )
                      else if (_loading && branch == null)
                        const FamilyLoadingBody(cardCount: 3)
                      else if (branch != null) ...[
                        if (_problem != null) ...[
                          FamilyErrorCard(
                            key: const Key('outside-branch-error'),
                            message: _problem!,
                            busy: _loading,
                          ),
                          const SizedBox(height: 14),
                        ],
                        SoftCard(
                          margin: EdgeInsets.zero,
                          color: colors.softPeach,
                          child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Column(
                              children: [
                                FamilyIconCircle(
                                  size: 60,
                                  background: colors.raised,
                                  child: AppIcon(
                                    AppGlyph.lock,
                                    size: 26,
                                    color: colors.accent,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    name,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineMedium,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                const BranchPrivatePill(onWhite: true),
                                const SizedBox(height: 14),
                                Text(
                                  copy(
                                    ne: 'यो शाखा निजी राखिएको छ। अरू शाखाले $nameको नाम र पहिलो पुर्खा मात्र देख्नुहुन्छ।',
                                    en: 'This branch is kept private. Other branches see only the $name name and first ancestor.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (branch.firstAncestor case final ancestor?) ...[
                          const SizedBox(height: 20),
                          Semantics(
                            header: true,
                            child: Text(
                              copy(ne: 'पहिलो पुर्खा', en: 'First ancestor'),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SoftCard(
                            key: const Key('outside-branch-ancestor'),
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(
                                children: [
                                  HeritageAvatar(
                                    name: ancestor.name(nepali),
                                    size: 48,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          ancestor.name(nepali),
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          copy(
                                            ne: 'साझा पुर्खा सबै शाखालाई देखिन्छ',
                                            en: 'Shared ancestor visible to all branches',
                                          ),
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        SoftCard(
                          key: const Key('outside-branch-hidden'),
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FamilyIconCircle(
                                  size: 42,
                                  background: colors.raised,
                                  child: Icon(
                                    Icons.visibility_off_outlined,
                                    size: 20,
                                    color: colors.muted,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        copy(
                                          ne: 'अरू विवरण लुकाइएको छ',
                                          en: 'Other details are hidden',
                                        ),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        copy(
                                          ne: '$nameका अरू जीवित सदस्य, पोस्ट र कार्यक्रम यहाँ देखाइँदैनन्।',
                                          en: 'Other living people, posts, and events of $name are not shown here.',
                                        ),
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Owner additionally sees admins' names only (no ids).
                        if (branch.canManage && branch.admins.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          SoftCard(
                            key: const Key('outside-branch-owner-admins'),
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    copy(
                                      ne: 'शाखाका व्यवस्थापक',
                                      en: 'Branch admins',
                                    ),
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  for (final admin in branch.admins)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        children: [
                                          HeritageAvatar(
                                            name: admin.name(nepali),
                                            size: 36,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              admin.name(nepali),
                                              style: theme.textTheme.bodyLarge,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  const SizedBox(height: 4),
                                  Text(
                                    copy(
                                      ne: 'परिवार प्रमुखले निजी शाखाका व्यवस्थापकको नाम मात्र देख्नुहुन्छ।',
                                      en: 'The family owner sees only the names of this private branch’s admins.',
                                    ),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        // Rescue: member can offer to look after a branch with no admin left.
                        if (branch.canOfferToLookAfter) ...[
                          const SizedBox(height: 16),
                          SoftCard(
                            key: const Key('outside-branch-offer-card'),
                            margin: EdgeInsets.zero,
                            color: colors.marigoldSoft,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    copy(
                                      ne: 'यस शाखामा व्यवस्थापक हुनुहुन्न',
                                      en: 'This branch has no admin left',
                                    ),
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.marigoldInk,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _offered
                                        ? copy(
                                            ne: 'तपाईंको प्रस्ताव परिवार प्रमुखलाई पठाइसकिएको छ।',
                                            en: 'Your offer has been sent to the family owner.',
                                          )
                                        : copy(
                                            ne: 'तपाईंले यो शाखाको हेरचाह गर्ने प्रस्ताव राख्न सक्नुहुन्छ। परिवार प्रमुखले प्रस्ताव राख्नेमध्येबाट एक जना छान्नुहुनेछ।',
                                            en: 'You can offer to look after this branch. The family owner will choose one of the members who offered.',
                                          ),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.marigoldInk,
                                    ),
                                  ),
                                  if (!_offered) ...[
                                    const SizedBox(height: 12),
                                    FamilyPrimaryButton(
                                      buttonKey: const Key(
                                          'outside-branch-offer-button'),
                                      label: copy(
                                        ne: 'हेरचाह गर्ने प्रस्ताव राख्नुहोस्',
                                        en: 'Offer to look after it',
                                      ),
                                      onPressed: _busy ? null : _offer,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                        // Rescue: owner picks one of those who offered (names only).
                        if (branch.canManage &&
                            branch.isPrivate &&
                            branch.admins.isEmpty) ...[
                          const SizedBox(height: 16),
                          _buildOwnerOffers(context, branch),
                        ],
                        const SizedBox(height: 24),
                        FamilySecondaryButton(
                          buttonKey: const Key('outside-branch-return'),
                          label: copy(ne: 'फर्कनुहोस्', en: 'Go back'),
                          onPressed: _busy
                              ? null
                              : () => Navigator.maybePop(context),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildOwnerOffers(BuildContext context, FamilyBranch branch) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final offers = _offers;

    return SoftCard(
      key: const Key('outside-branch-offers-section'),
      margin: EdgeInsets.zero,
      color: colors.marigoldSoft,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy(
                ne: 'व्यवस्थापक बन्न प्रस्ताव राख्नुभएका सदस्य',
                en: 'Members who offered to look after it',
              ),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.marigoldInk,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              copy(
                ne: 'यहाँ प्रस्ताव राख्ने सदस्यको नाम मात्र देखिन्छ। तपाईंले एक जना छान्न सक्नुहुन्छ।',
                en: 'Only the names of members who offered appear here. You can choose one.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.marigoldInk,
              ),
            ),
            const SizedBox(height: 12),
            if (_offersError != null && offers == null)
              FamilyErrorCard(
                key: const Key('outside-offers-error'),
                message: _offersError!,
                retryKey: const Key('outside-offers-retry'),
                onRetry: () => _loadOffers(branch.branchId),
              )
            else if (offers == null)
              const LoadingRows(count: 2)
            else if (offers.isEmpty)
              Text(
                copy(
                  ne: 'अहिले कसैले प्रस्ताव राख्नुभएको छैन। यस शाखाका सदस्यले प्रस्ताव राखेपछि यहाँ देखिनेछ।',
                  en: 'No member has offered yet. Offers from members of this branch will appear here.',
                ),
                key: const Key('outside-offers-empty'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.marigoldInk,
                ),
              )
            else
              for (final offer in offers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    key: Key('outside-offer-${offer.offerId}'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.raised,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            HeritageAvatar(name: offer.name(nepali), size: 38),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    offer.name(nepali),
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (branchDateText(context, offer.offeredAt)
                                      case final date?)
                                    Text(
                                      date,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          key: Key('outside-accept-${offer.offerId}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.softPeach,
                            foregroundColor: colors.accent,
                            disabledBackgroundColor: colors.field,
                            disabledForegroundColor: colors.muted,
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _busy ? null : () => _acceptOffer(offer),
                          child: Text(
                            copy(
                              ne: 'व्यवस्थापक छान्नुहोस्',
                              en: 'Choose as admin',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
