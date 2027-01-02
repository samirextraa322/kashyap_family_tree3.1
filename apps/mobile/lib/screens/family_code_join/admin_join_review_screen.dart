import '../../services/review_queue.dart' show alreadyAnsweredText;
import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/calendar_time.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../new_family/family_page_parts.dart';
import 'family_code_chat_screen.dart';
import 'family_code_tree_view.dart';
import '../../widgets/look/app_icon.dart';

/// Said of somebody who asks again after a refusal.
const askedBeforeNe = 'पहिले ‘होइन’ भनिएको थियो। फेरि सोध्नुभएको छ।';
const askedBeforeEn = 'An admin said no before. They are asking again.';

/// Page 6 (`code-6-admin.png`): Admin review screen for a family-code join
/// request ("… wants to join"). Supports Yes, Another place in the tree (free
/// person or beside a relative), Talk to them first, and No with confirmation.
class AdminJoinReviewScreen extends StatefulWidget {
  const AdminJoinReviewScreen({
    super.key,
    required this.api,
    required this.requestId,
    this.initialRequest,
    this.initialTree,
    this.askedBefore = false,
  });

  final GenealogyApiService api;
  final String requestId;
  final FamilyCodeJoinRequest? initialRequest;
  final FamilyCodeNamesTree? initialTree;
  final bool askedBefore;

  @override
  State<AdminJoinReviewScreen> createState() => _AdminJoinReviewScreenState();
}

class _AdminJoinReviewScreenState extends State<AdminJoinReviewScreen> {
  late final int _session;
  FamilyCodeJoinRequest? _request;
  FamilyCodeNamesTree? _tree;
  final _declineReason = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _alreadyAnswered = false;
  bool _savedFirstApproval = false;
  String? _inlineNotice;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _tree = widget.initialTree;
    if (widget.initialRequest != null) {
      _request = widget.initialRequest;
      _loading = false;
      _alreadyAnswered = !widget.initialRequest!.status.isWaiting;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _declineReason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail =
          await loadAdminFamilyCodeJoinDetail(widget.api, widget.requestId);
      if (!_current) return;
      setState(() {
        _request = detail;
        _alreadyAnswered = !detail.status.isWaiting;
        _loading = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loading = false;
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _handleDecision(
    String decision, {
    String? existingPersonId,
    String? relativePersonId,
    FamilyCodeJoinRelation? relationToRelative,
    String? proposedName,
    String? proposedNameLanguage,
    String? reason,
  }) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _inlineNotice = null;
    });
    try {
      final updated = await decideAdminFamilyCodeJoin(
        widget.api,
        widget.requestId,
        decision: decision,
        existingPersonId: existingPersonId,
        relativePersonId: relativePersonId,
        relationToRelative: relationToRelative,
        proposedName: proposedName,
        proposedNameLanguage: proposedNameLanguage,
        reason: reason,
      );
      if (!_current || !mounted) return;
      final copy = context.launchText;
      if (updated.status.isWaiting && updated.needsOneMoreAdmin) {
        setState(() {
          _busy = false;
          _request = updated;
          _savedFirstApproval = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copy(
                ne: 'राखियो। उहाँ १८ वर्षमुनिको भएकाले अर्को एक जना व्यवस्थापकले पनि ‘हो’ भन्नुपर्छ।',
                en: 'Saved. One more admin must also say yes, because this person is under 18.',
              ),
            ),
          ),
        );
        return;
      }
      setState(() {
        _busy = false;
        _request = updated;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            switch (decision) {
              'DECLINE' => copy(
                  ne: 'अनुरोध अस्वीकार गरियो।',
                  en: 'Request declined.',
                ),
              'OTHER_PLACE' => copy(
                  ne: 'अर्को ठाउँमा राखियो।',
                  en: 'Placed in the tree.',
                ),
              _ => copy(
                  ne: 'परिवारमा स्वागत गरियो।',
                  en: 'Added to the family.',
                ),
            },
          ),
        ),
      );
      if (decision == 'DECLINE') {
        setState(() => _alreadyAnswered = true);
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (!_current) return;
      final isRace = error is ApiRequestException &&
          const {
            'REQUEST_ALREADY_ANSWERED',
            'INVALID_REQUEST_STATE',
            'ALREADY_DECIDED',
            'REQUEST_ALREADY_DECIDED',
          }.contains(error.errorCode);
      final isChildNotice = error is ApiRequestException &&
          const {
            'CHILD_REVIEW_REQUIRED',
            'SECOND_REVIEWER_MUST_DIFFER',
            'CHILD_PLACEMENT_CHANGED',
          }.contains(error.errorCode);
      final message =
          familyCodeJoinErrorText(error, nepali: context.usesNepali);
      setState(() {
        _busy = false;
        if (isRace) {
          _alreadyAnswered = true;
        } else if (isChildNotice) {
          _inlineNotice = message;
        }
      });
      if (!isRace && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    }
  }

  Future<void> _undoDecline() async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      final updated = await undoAdminFamilyCodeJoinDecline(widget.api, widget.requestId);
      if (!_current) return;
      setState(() {
        _request = updated;
        _busy = false;
        _alreadyAnswered = false;
        _savedFirstApproval = false;
        _declineReason.clear();
      });
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(familyCodeJoinErrorText(error, nepali: context.usesNepali)),
      ));
    }
  }

  Future<void> _confirmDecline() async {
    final req = _request;
    if (req == null || _busy || !_current) return;
    final copy = context.launchText;
    final first = req.requesterFirstName(nepali: context.usesNepali);
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(
          copy(
            ne: 'अनुरोध अस्वीकार गर्ने?',
            en: 'Decline request?',
          ),
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(copy(
              ne: '$firstको यो परिवार हेर्ने पहुँच बन्द हुन्छ। वृक्षको पुरानो विवरण मेटिँदैन।',
              en: '$first loses access to this family. Existing tree details stay.',
            )),
            const SizedBox(height: 12),
            Text(copy(ne: 'कारण (वैकल्पिक, उहाँले देख्नुहुन्छ)', en: 'Reason (optional, shown to them)')),
            Semantics(
              label: copy(ne: 'कारण', en: 'Reason'),
              child: TextField(
                key: const Key('fcjoin-decline-reason'),
                controller: _declineReason,
                minLines: 2,
                maxLines: 4,
                maxLength: 300,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'फर्कनुहोस्', en: 'Cancel')),
          ),
          FilledButton(
            style: context.refusal,
            key: const Key('fcjoin-admin-decline-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'अस्वीकार गर्नुहोस्', en: 'Decline')),
          ),
        ],
      ),
    );
    if (yes == true) {
      await _handleDecision('DECLINE', reason: _declineReason.text.trim());
    }
  }

  Future<void> _openOtherPlace() async {
    final req = _request;
    if (req == null || _busy || !_current) return;
    FamilyCodeNamesTree? tree = _tree;
    if (tree == null) {
      try {
        tree = await loadFamilyCodeTree(widget.api, familyId: req.familyId);
        if (!_current) return;
        setState(() => _tree = tree);
      } catch (error) {
        if (!_current || !mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              familyCodeJoinErrorText(error, nepali: context.usesNepali),
            ),
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    final choice = await showModalBottomSheet<_OtherPlaceResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _OtherPlaceSheet(
        request: req,
        nodes: tree!.nodes,
      ),
    );
    if (choice == null || !_current) return;
    if (choice.existingPersonId != null) {
      await _handleDecision(
        'OTHER_PLACE',
        existingPersonId: choice.existingPersonId,
      );
    } else if (choice.relativePersonId != null &&
        choice.relationToRelative != null) {
      final name = choice.proposedName?.trim() ??
          (mounted
              ? req.requesterDisplayName(nepali: context.usesNepali)
              : req.requesterDisplayName(nepali: false));
      final isNe = RegExp(r'[\u0900-\u097F]').hasMatch(name);
      await _handleDecision(
        'OTHER_PLACE',
        relativePersonId: choice.relativePersonId,
        relationToRelative: choice.relationToRelative,
        proposedName: name,
        proposedNameLanguage: isNe ? 'ne' : 'en',
      );
    }
  }

  void _openChat() {
    final req = _request;
    if (req == null) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FamilyCodeChatScreen(
          api: widget.api,
          requestId: req.id,
          isAdmin: true,
          titleHint: req.requesterDisplayName(nepali: context.usesNepali),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final req = _request;

    if (_loading) {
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
                    copy(ne: 'जोडिने अनुरोध', en: 'Join request'),
                    compact: true,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: FamilyLoadingBody(cardCount: 2),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_error != null || req == null) {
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
                    copy(ne: 'जोडिने अनुरोध', en: 'Join request'),
                    compact: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: FamilyErrorCard(
                    message: _error ??
                        copy(
                          ne: 'यो अनुरोध भेटिएन।',
                          en: 'This request could not be found.',
                        ),
                    onRetry: _load,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final first = req.requesterFirstName(nepali: nepali);
    final full = req.requesterDisplayName(nepali: nepali);
    final sentAt = DateTime.tryParse(req.createdAt);
    final when = sentAt != null && sentAt.isUtc
        ? bothDates(nepalWallClock(sentAt), nepali: nepali)
        : friendlyRelative(req.createdAt, nepali: nepali);
    final inviter = req.issuerFirstName?.trim();
    final subtitleParts = [
      if (inviter != null && inviter.isNotEmpty)
        copy(ne: '$inviterको कोडबाट', en: 'By $inviter’s code')
      else
        copy(ne: 'पारिवारिक कोडबाट', en: 'With the family code'),
      if (when.isNotEmpty) when,
    ].join(' · ');

    if (_savedFirstApproval) {
      return Theme(
        data: AppTheme.tabLook(Theme.of(context)),
        child: Builder(
          builder: (context) => Scaffold(
            key: const Key('fcjoin-admin-first-approval-saved'),
            backgroundColor: context.colors.background,
            body: Column(
              children: [
                PageHeader(
                  compact: true,
                  leading: const HeaderBack(),
                  child: PageTitle(
                    copy(
                      ne: '$first जोडिन चाहनुहुन्छ',
                      en: '$first wants to join',
                    ),
                    subtitle: subtitleParts,
                    compact: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            copy(
                              ne: 'राखियो। उहाँ १८ वर्षमुनिको भएकाले अर्को एक जना व्यवस्थापकले पनि ‘हो’ भन्नुपर्छ।',
                              en: 'Saved. One more admin must also say yes, because this person is under 18.',
                            ),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 18),
                          FamilyPrimaryButton(
                            key: const Key('fcjoin-admin-saved-back'),
                            label: copy(ne: 'फर्कनुहोस्', en: 'Go back'),
                            onPressed: () => Navigator.pop(context, true),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final canUndoDecline = req.status == FamilyCodeJoinStatus.declined &&
        (DateTime.tryParse(req.undoUntil ?? '')?.isAfter(DateTime.now()) ?? false);
    if (_alreadyAnswered) {
      return Theme(
        data: AppTheme.tabLook(Theme.of(context)),
        child: Builder(
          builder: (context) => Scaffold(
            key: const Key('fcjoin-admin-already-answered'),
            backgroundColor: context.colors.background,
            body: SingleChildScrollView(child: Column(
              children: [
                PageHeader(
                  compact: true,
                  leading: const HeaderBack(),
                  child: PageTitle(
                    copy(
                      ne: '$first जोडिन चाहनुहुन्छ',
                      en: '$first wants to join',
                    ),
                    subtitle: subtitleParts,
                    compact: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            alreadyAnsweredText(req.alreadyAnswered, nepali: context.usesNepali) ??
                            (req.status == FamilyCodeJoinStatus.declined
                                ? copy(
                                    ne: 'यो अनुरोध अस्वीकार गरिएको छ।',
                                    en: 'This request was declined.',
                                  )
                                : copy(
                                    ne: 'यो अनुरोधको जवाफ पहिले नै दिइसकिएको छ।',
                                    en: 'This request has already been answered.',
                                  )),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            copy(
                              ne: canUndoDecline ? 'गल्तीले हो भने फिर्ता लिनुहोस्। उहाँ फेरि जवाफको पर्खाइमा रहनुहुन्छ।' : 'तपाईंले केही गर्नु पर्दैन।',
                              en: canUndoDecline ? 'If it was a mistake, undo it: they will wait for an answer again.' : 'You do not need to do anything.',
                            ),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                          if (canUndoDecline) ...[
                            const SizedBox(height: 12),
                            TextButton(
                              style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                                  minimumSize: const Size.fromHeight(48)),
                              key: const Key('fcjoin-admin-undo-decline'),
                              onPressed: _busy ? null : _undoDecline,
                              child: Text(
                                copy(ne: 'अस्वीकार फिर्ता लिनुहोस्', en: 'Undo this refusal'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FamilyPrimaryButton(
                            label: copy(ne: 'फर्कनुहोस्', en: 'Go back'),
                            onPressed: () => Navigator.pop(context, true),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            )),
          ),
        ),
      );
    }

    final anchorName = req.isAddSelf
        ? (req.relativePersonName?.trim() ??
            copy(ne: 'आफन्त', en: 'relative'))
        : (req.targetPersonName?.trim() ?? copy(ne: 'व्यक्ति', en: 'person'));
    final anchorFirst = anchorName.split(RegExp(r'\s+')).first;
    final relWord = req.relationToRelative?.inlineLabel(nepali: nepali) ??
        copy(ne: 'सदस्य', en: 'relative');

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
                  copy(
                    ne: '$first जोडिन चाहनुहुन्छ',
                    en: '$first wants to join',
                  ),
                  subtitle: subtitleParts,
                  compact: true,
                ),
              ),
          Expanded(
            child: SingleChildScrollView(
              padding: pageInsets(
                context,
                const EdgeInsets.fromLTRB(18, 12, 18, 24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(child: Column(
                                children: [
                                  FamilyCodeFaceCircle(
                                    name: anchorName,
                                    toneKey: req.relativePersonId ??
                                        req.targetPersonId ??
                                        anchorName,
                                    size: 68,
                                  ),
                                  const SizedBox(height: 6),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      anchorFirst,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                  ),
                                ],
                              )),
                              const Flexible(
                                child: Padding(
                                  padding: EdgeInsets.only(bottom: 24),
                                  child: DottedHorizontalLine(width: 68),
                                ),
                              ),
                              Flexible(child: Column(
                                children: [
                                  FamilyCodeFaceCircle(
                                    name: full,
                                    toneKey: req.id,
                                    size: 68,
                                    waiting: true,
                                  ),
                                  const SizedBox(height: 6),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      first,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                  ),
                                ],
                              )),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text.rich(
                            req.isAddSelf
                                ? TextSpan(
                                    style: theme.textTheme.titleMedium,
                                    children: [
                                      TextSpan(
                                        text: copy(
                                          ne: '$first भन्नुहुन्छ: “म $anchorFirstको ',
                                          en: "$first says: “I am $anchorFirst’s ",
                                        ),
                                      ),
                                      TextSpan(
                                        text: relWord,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      TextSpan(
                                        text: copy(ne: ' हुँ”', en: '”'),
                                      ),
                                    ],
                                  )
                                : TextSpan(
                                    style: theme.textTheme.titleMedium,
                                    text: copy(
                                      ne: '$first भन्नुहुन्छ: “वृक्षको $anchorName म नै हुँ”',
                                      en: '$first says: “I am $anchorName in the tree”',
                                    ),
                                  ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (req.needsOneMoreAdmin) ...[
                    Container(
                      key: const Key('fcjoin-admin-one-more-needed'),
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colors.marigoldSoft,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        copy(
                          ne: 'उहाँ १८ वर्षमुनिको भएकाले अर्को एक जना व्यवस्थापकले पनि ‘हो’ भन्नुपर्छ।',
                          en: 'One more admin must also say yes, because this person is under 18.',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.marigoldInk,
                        ),
                      ),
                    ),
                  ],
                  if (_inlineNotice != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        key: const Key('fcjoin-admin-inline-notice'),
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colors.softPeach,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text(
                          _inlineNotice!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (widget.askedBefore) ...[
                    const SizedBox(height: 8),
                    Text(
                      copy(ne: askedBeforeNe, en: askedBeforeEn),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    copy(
                      ne: 'स्वीकार भएपछि उहाँ परिवारमा जोडिनुहुन्छ र परिवारका कुरा देख्नुहुन्छ।',
                      en: 'Once approved, they join the family and can see what it shares.',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  FamilyPrimaryButton(
                    buttonKey: const Key('fcjoin-admin-approve'),
                    label: _busy
                        ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                        : copy(ne: 'स्वीकार गर्नुहोस्', en: 'Approve join request'),
                    onPressed: _busy
                        ? null
                        : () {
                            final saved = req.needsOneMoreAdmin
                                ? req.firstApprovalPlacement
                                : null;
                            if (saved != null &&
                                saved.decision == 'OTHER_PLACE') {
                              _handleDecision(
                                'OTHER_PLACE',
                                existingPersonId: saved.existingPersonId,
                                relativePersonId: saved.relativePersonId,
                                relationToRelative: saved.relationToRelative,
                                proposedName: saved.proposedName,
                                proposedNameLanguage:
                                    saved.proposedNameLanguage,
                              );
                            } else {
                              _handleDecision('APPROVE');
                            }
                          },
                  ),
                  const SizedBox(height: 16),
                  SoftCard(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _OptionRow(
                            optionKey: const Key('fcjoin-admin-other-place'),
                            title: copy(
                              ne: 'वृक्षमा अर्को ठाउँ',
                              en: 'Another place in the tree',
                            ),
                            subtitle: copy(
                              ne: '$first वास्तवमा को हुनुहुन्छ वा कहाँ पर्नुहुन्छ छान्नुहोस्',
                              en: 'Choose who $first really is, or where they belong',
                            ),
                            onTap: _busy ? null : _openOtherPlace,
                          ),
                          _OptionRow(
                            optionKey: const Key('fcjoin-admin-talk'),
                            title: copy(
                              ne: 'पहिले $firstसँग कुरा गर्नुहोस्',
                              en: 'Talk to $first first',
                            ),
                            subtitle: copy(
                              ne: 'सन्देश पठाउनुहोस्',
                              en: 'Send a message',
                            ),
                            onTap: _busy ? null : _openChat,
                          ),
                          _OptionRow(
                            optionKey: const Key('fcjoin-admin-decline'),
                            title: copy(
                              ne: 'होइन, हाम्रो परिवार होइन',
                              en: 'No, not our family',
                            ),
                            subtitle: copy(
                              ne: 'यो परिवार हेर्ने पहुँच बन्द हुन्छ',
                              en: 'Ends access to this family',
                            ),
                            onTap: _busy ? null : _confirmDecline,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    copy(
                      ne: 'आफ्नो जवाफ ७ दिनसम्म “मेरो परिवार” बाट फिर्ता लिन सकिन्छ।',
                      en: 'You can undo your answer in My family within 7 days.',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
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

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.optionKey,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Key optionKey;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: colors.field,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: optionKey,
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OtherPlaceResult {
  const _OtherPlaceResult({
    this.existingPersonId,
    this.relativePersonId,
    this.relationToRelative,
    this.proposedName,
  });

  final String? existingPersonId;
  final String? relativePersonId;
  final FamilyCodeJoinRelation? relationToRelative;
  final String? proposedName;
}

class _OtherPlaceSheet extends StatefulWidget {
  const _OtherPlaceSheet({
    required this.request,
    required this.nodes,
  });

  final FamilyCodeJoinRequest request;
  final List<FamilyCodeTreeNode> nodes;

  @override
  State<_OtherPlaceSheet> createState() => _OtherPlaceSheetState();
}

class _OtherPlaceSheetState extends State<_OtherPlaceSheet> {
  bool _besideRelative = false;
  FamilyCodeJoinRelation? _relation;
  String? _selectedId;

  /// One answer of several: the chosen one has the colour and a check.
  Widget _choice(
    String label, {
    required bool chosen,
    required VoidCallback onTap,
    Widget? face,
  }) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        selected: chosen,
        button: true,
        child: Material(
          color: chosen ? colors.softPeach : colors.stone,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    if (face != null) ...[face, const SizedBox(width: 12)],
                    Expanded(child: Text(label)),
                    if (chosen) AppIcon(AppGlyph.check, color: colors.accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    final freeNodes = [
      for (final n in widget.nodes)
        if (n.state == FamilyCodeTreeNodeState.free) n,
    ];
    final anchorNodes = [
      for (final n in widget.nodes)
        if (n.state == FamilyCodeTreeNodeState.joined ||
            n.state == FamilyCodeTreeNodeState.free)
          n,
    ];
    final list = _besideRelative ? anchorNodes : freeNodes;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.80,
      ),
      child: Padding(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 0, 20, 20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Questions and names scroll together; the button stays in view
            // however many people the family has.
            Flexible(
              child: CustomScrollView(
                shrinkWrap: true,
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          copy(
                            ne: 'वृक्षमा अर्को ठाउँ छान्नुहोस्',
                            en: 'Choose another place in the tree',
                          ),
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        _choice(
                          copy(ne: 'खाली नाम छान्नुहोस्', en: 'Choose an existing person'),
                          chosen: !_besideRelative,
                          onTap: () => setState(() {
                            _besideRelative = false;
                            _selectedId = null;
                          }),
                        ),
                        _choice(
                          copy(ne: 'आफन्तको छेउमा राख्नुहोस्', en: 'Beside a relative'),
                          chosen: _besideRelative,
                          onTap: () => setState(() {
                            _besideRelative = true;
                            _selectedId = null;
                          }),
                        ),
                        if (_besideRelative) ...[
                          const SizedBox(height: 8),
                          for (final rel in FamilyCodeJoinRelation.values)
                            _choice(
                              rel.optionLabel(nepali: nepali),
                              chosen: _relation == rel,
                              onTap: () => setState(() => _relation = rel),
                            ),
                        ],
                        const SizedBox(height: 12),
                        if (list.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              copy(
                                ne: 'यहाँ छान्न मिल्ने कोही भेटिएनन्।',
                                en: 'No matching people in the tree.',
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final node = list[i];
                      return _choice(
                        node.name,
                        chosen: node.id == _selectedId,
                        face: FamilyCodeFaceCircle(
                          name: node.name,
                          toneKey: node.id,
                          size: 40,
                        ),
                        onTap: () => setState(() => _selectedId = node.id),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FamilyPrimaryButton(
              buttonKey: const Key('fcjoin-other-place-confirm'),
              label: copy(ne: 'यहाँ राख्नुहोस्', en: 'Place here'),
              onPressed: _selectedId == null || (_besideRelative && _relation == null)
                  ? null
                  : () {
                      Navigator.pop(
                        context,
                        _besideRelative
                            ? _OtherPlaceResult(
                                relativePersonId: _selectedId,
                                relationToRelative: _relation,
                                proposedName: widget.request
                                    .requesterDisplayName(nepali: nepali),
                              )
                            : _OtherPlaceResult(
                                existingPersonId: _selectedId,
                              ),
                      );
                    },
            ),
          ],
        ),
      ),
    );
  }
}
