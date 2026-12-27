import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/distant_join.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/person_finder.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';
import 'find_their_place_screen.dart';
import 'how_related_path_screen.dart';
import 'place_not_known_screen.dart';
import 'second_yes_screen.dart';

/// Entry screen opened from "How are they related?" on the invite page.
/// Lets a member trace a step-by-step path (page 16) or invite someone whose
/// place is not known yet (page 18).
class DistantInviteChoiceScreen extends StatefulWidget {
  const DistantInviteChoiceScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<DistantInviteChoiceScreen> createState() =>
      _DistantInviteChoiceScreenState();
}

class _DistantInviteChoiceScreenState extends State<DistantInviteChoiceScreen> {
  bool _busy = false;
  String? _error;
  String? _createdToken;

  Future<void> _inviteExistingPerson() async {
    if (_busy) return;
    final picked = await Navigator.push<PersonSummary>(
      context,
      MaterialPageRoute<PersonSummary>(
        builder: (_) => _ExistingPersonPickerScreen(
          api: widget.api,
          title: context.launchText(
            ne: 'वृक्षमा भएका आफन्त छान्नुहोस्',
            en: 'Choose a relative in the tree',
          ),
          subtitle: context.launchText(
            ne: 'टाढाका आफन्त जो वृक्षमा हुनुहुन्छ। दोस्रो सहमति पछि मात्र जोडिन सक्नुहुन्छ।',
            en: 'For a distant relative already in the tree. A second yes is needed before they join.',
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _createdToken = null;
    });
    try {
      final res = await issueDistantInvite(
        widget.api,
        targetPersonId: picked.id,
      );
      if (!mounted) return;
      setState(() => _createdToken = res['token'] as String?);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyError(error, nepali: context.usesNepali),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createUnplaced({required bool mitOrFriend}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _createdToken = null;
    });
    try {
      final res = await issueUnplacedInvite(
        widget.api,
        kind: mitOrFriend ? 'MIT_FRIEND' : 'NEEDS_PLACE',
      );
      if (!mounted) return;
      setState(() => _createdToken = res['token'] as String?);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = friendlyError(error, nepali: context.usesNepali),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FamilyPageTopBar(
                title: copy(
                  ne: 'उहाँको नाता के पर्छ?',
                  en: 'How are they related?',
                ),
                onBack: () => Navigator.maybePop(context),
                backKey: const Key('distant-choice-back'),
              ),
              const SizedBox(height: 12),
              Text(
                copy(
                  ne: 'टाढाका आफन्त वा स्थान थाहा नभएका व्यक्तिलाई जोड्ने तरिका छान्नुहोस्।',
                  en: 'Choose how to invite a distant relative or someone whose place is not known yet.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
              ),
              const SizedBox(height: 18),
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        copy(
                          ne: 'वृक्षमा हुनुहुन्छ — टाढाका आफन्त',
                          en: 'Already in tree — distant relative',
                        ),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        copy(
                          ne: 'नाम खोजेर छान्नुहोस्। अर्को नजिकको आफन्त वा व्यवस्थापकको दोस्रो सहमति चाहिन्छ।',
                          en: 'Search and pick them. A closer relative or admin must give a second yes.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      FamilySecondaryButton(
                        buttonKey: const Key('distant-choice-existing'),
                        label: copy(
                          ne: 'वृक्षबाट आफन्त छान्नुहोस्',
                          en: 'Choose person in tree',
                        ),
                        onPressed: _busy ? null : _inviteExistingPerson,
                      ),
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
                      Text(
                        copy(
                          ne: 'वृक्षमा हुनुहुन्न — बाटो देखाएर थप्नुहोस्',
                          en: 'Not in tree yet — trace the path',
                        ),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        copy(
                          ne: 'आफैंबाट चरणबद्ध रूपमा देखाउनुहोस्। बिर्सिएको नाम “नाम थाहा छैन” नै रहन्छ।',
                          en: 'Trace step by step from yourself. Any forgotten name stays “Name not known”.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      FamilyPrimaryButton(
                        buttonKey: const Key('distant-choice-path'),
                        label: copy(
                          ne: 'चरणबद्ध बाटो बनाउनुहोस्',
                          en: 'Build step-by-step path',
                        ),
                        onPressed: _busy
                            ? null
                            : () => Navigator.push<void>(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => HowRelatedPathFlowScreen(
                                      api: widget.api,
                                    ),
                                  ),
                                ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SoftCard(
                margin: EdgeInsets.zero,
                color: colors.marigoldSoft,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        copy(
                          ne: 'स्थान थाहा छैन वा मित / साथी',
                          en: 'Place not known yet or mit / friend',
                        ),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        copy(
                          ne: 'वयस्क मात्र। व्यवस्थापकले स्थान नराखुन्जेल वृक्ष लुकाइन्छ।',
                          en: 'Adults only. The family tree stays hidden until an admin finds a place.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      FamilySecondaryButton(
                        buttonKey: const Key('distant-choice-unplaced'),
                        label: copy(
                          ne: 'स्थान थाहा छैन निम्तो बनाउनुहोस्',
                          en: 'Create place-not-known invite',
                        ),
                        onPressed: _busy
                            ? null
                            : () => _createUnplaced(mitOrFriend: false),
                      ),
                      const SizedBox(height: 8),
                      FamilyTertiaryButton(
                        buttonKey: const Key('distant-choice-mit'),
                        label: copy(
                          ne: 'मित वा नजिकको साथीको निम्तो',
                          en: 'Invite as mit or close friend',
                        ),
                        onPressed: _busy
                            ? null
                            : () => _createUnplaced(mitOrFriend: true),
                      ),
                    ],
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                FamilyErrorCard(
                  message: _error!,
                  busy: _busy,
                ),
              ],
              if (_createdToken != null) ...[
                const SizedBox(height: 14),
                SoftCard(
                  key: const Key('distant-created-invite'),
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          copy(
                            ne: 'निम्तो कोड तयार भयो',
                            en: 'Invite code ready',
                          ),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(_createdToken!),
                        const SizedBox(height: 8),
                        FamilySecondaryButton(
                          buttonKey: const Key('distant-copy-token'),
                          label: copy(ne: 'कोड कपी गर्नुहोस्', en: 'Copy code'),
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: _createdToken!),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive container for Page 16: traces missing people step by step and
/// submits only normal change requests (never writes to the tree directly).
class HowRelatedPathFlowScreen extends StatefulWidget {
  const HowRelatedPathFlowScreen({
    super.key,
    required this.api,
    this.unplacedId,
  });

  final GenealogyApiService api;
  final String? unplacedId;

  @override
  State<HowRelatedPathFlowScreen> createState() =>
      _HowRelatedPathFlowScreenState();
}

class _HowRelatedPathFlowScreenState extends State<HowRelatedPathFlowScreen> {
  final List<Map<String, dynamic>> _steps = [];
  String? _targetName;
  bool _submitted = false;

  Future<void> _addStepDialog() async {
    final nameCtrl = TextEditingController();
    var relation = 'PARENT';
    var nameUnknown = false;
    final added = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final copy = ctx.launchText;
          return AlertDialog(
            scrollable: true,
            title: Text(copy(ne: 'अर्को आफन्त थप्नुहोस्', en: 'Next relative')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: relation,
                  decoration: InputDecoration(
                    labelText: copy(ne: 'नाता', en: 'Relation'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'PARENT',
                      child: Text(copy(ne: 'आमा वा बुबा', en: 'Parent')),
                    ),
                    DropdownMenuItem(
                      value: 'CHILD',
                      child: Text(copy(ne: 'सन्तान', en: 'Child')),
                    ),
                    DropdownMenuItem(
                      value: 'SPOUSE',
                      child: Text(copy(ne: 'जीवनसाथी', en: 'Spouse')),
                    ),
                    DropdownMenuItem(
                      value: 'SIBLING',
                      child: Text(copy(ne: 'दाजुभाइ / दिदीबहिनी', en: 'Sibling')),
                    ),
                  ],
                  onChanged: (v) => setLocal(() => relation = v ?? 'PARENT'),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: nameUnknown,
                  onChanged: (v) => setLocal(() => nameUnknown = v == true),
                  title: Text(
                    copy(ne: 'नाम थाहा छैन', en: 'Name not known'),
                  ),
                ),
                if (!nameUnknown)
                  TextField(
                    key: const Key('path-step-name'),
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: copy(ne: 'नाम', en: 'Name'),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('path-step-save'),
                  onPressed: () {
                    final rawName = nameUnknown ? null : nameCtrl.text.trim();
                    Navigator.pop(dialog, {
                      'name': (rawName == null || rawName.isEmpty)
                          ? null
                          : rawName,
                      'relation': relation,
                      'isInTree': false,
                      'fillInLater': nameUnknown || rawName == null || rawName.isEmpty,
                    });
                  },
                  child: Text(copy(ne: 'थप्नुहोस्', en: 'Add')),
                ),
              ],
            ),
          );
        },
      ),
    );
    nameCtrl.dispose();
    if (added == null || !mounted) return;
    setState(() {
      _steps.add(added);
      _targetName = added['name'] as String?;
    });
  }

  HowRelatedPathInfo _toInfo(BuildContext context) {
    final copy = context.launchText;
    final viewSteps = [
      for (var i = 0; i < _steps.length; i++)
        RelationPathStep(
          name: _steps[i]['name'] as String?,
          relationLabel: switch (_steps[i]['relation']) {
            'PARENT' => copy(ne: 'आमा वा बुबा', en: 'Parent'),
            'SPOUSE' => copy(ne: 'जीवनसाथी', en: 'Spouse'),
            'SIBLING' => copy(ne: 'दाजुभाइ / दिदीबहिनी', en: 'Sibling'),
            _ => copy(ne: 'सन्तान', en: 'Child'),
          },
          isInTree: _steps[i]['isInTree'] == true,
          isTarget: i == _steps.length - 1,
          fillInLater: _steps[i]['fillInLater'] == true,
        ),
    ];
    return HowRelatedPathInfo(
      targetName: _targetName,
      steps: viewSteps,
      currentStep: viewSteps.isEmpty ? 1 : viewSteps.length,
      totalSteps: viewSteps.isEmpty ? 1 : viewSteps.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (_submitted) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: pageInsets(context, const EdgeInsets.all(20)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FamilyPageTopBar(
                  title: copy(ne: 'पठाइयो', en: 'Sent for review'),
                  onBack: () => Navigator.maybePop(context),
                ),
                const SizedBox(height: 20),
                Text(
                  copy(
                    ne: 'छुटेका सदस्यहरू सामान्य स्वीकृतिका लागि पठाइएका छन्। स्वीकृत भएपछि मात्र वृक्षमा थपिन्छन्।',
                    en: 'Missing people were sent for normal approval. They are added to the tree only after approval.',
                  ),
                ),
                const SizedBox(height: 20),
                FamilyPrimaryButton(
                  label: copy(ne: 'ठीक छ', en: 'Done'),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return HowRelatedPathScreen(
      info: _steps.isEmpty ? null : _toInfo(context),
      onBack: () => Navigator.maybePop(context),
      onNextRelative: _addStepDialog,
      onAddMissingPeople: () async {
        final unplacedId = widget.unplacedId;
        if (unplacedId != null) {
          await placeUnplacedPath(
            widget.api,
            unplacedId,
            targetName: _targetName,
            steps: _steps,
          );
        } else {
          await submitRelationPath(
            widget.api,
            targetName: _targetName,
            steps: _steps,
          );
        }
        if (mounted) setState(() => _submitted = true);
      },
      onSaveForLater: () async {
        final navigator = Navigator.of(context);
        await saveRelationPathDraft(
          widget.api,
          targetName: _targetName,
          steps: _steps,
        );
        if (mounted) navigator.maybePop();
      },
      onNotSure: () async {
        if (mounted) Navigator.maybePop(context);
      },
    );
  }
}

/// Container for Page 17: loads a pending distant-relative confirmation and
/// submits the second yes / someone else / not sure answer.
class SecondYesFlowScreen extends StatefulWidget {
  const SecondYesFlowScreen({
    super.key,
    required this.api,
    this.initialItem,
  });

  final GenealogyApiService api;
  final DistantJoinRequestItem? initialItem;

  @override
  State<SecondYesFlowScreen> createState() => _SecondYesFlowScreenState();
}

class _SecondYesFlowScreenState extends State<SecondYesFlowScreen> {
  DistantJoinRequestItem? _item;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialItem != null) {
      _item = widget.initialItem;
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await loadPendingSecondYes(widget.api);
      if (!mounted) return;
      setState(() {
        _item = list.isEmpty ? null : list.first;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _reply(String decision) async {
    final item = _item;
    if (item == null) return;
    await answerSecondYes(widget.api, item.id, decision: decision);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return SecondYesScreen(
      info: _item?.toSecondYesInfo(nepali: context.usesNepali),
      isLoading: _loading,
      errorMessage: _error,
      onRetry: _load,
      onBack: () => Navigator.maybePop(context),
      onConfirmYes: () => _reply('YES'),
      onSomeoneElse: () => _reply('SOMEONE_ELSE'),
      onNotSure: () => _reply('NOT_SURE'),
    );
  }
}

/// Container for Page 18: unplaced member's calm landing page with real 1:1
/// chat with their inviter, invited-only posts/events, and leave action.
class PlaceNotKnownFlowScreen extends StatefulWidget {
  const PlaceNotKnownFlowScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<PlaceNotKnownFlowScreen> createState() =>
      _PlaceNotKnownFlowScreenState();
}

class _PlaceNotKnownFlowScreenState extends State<PlaceNotKnownFlowScreen> {
  UnplacedMeData? _me;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final me = await loadUnplacedMe(widget.api);
      if (!mounted) return;
      setState(() {
        _me = me;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _openInvites() async {
    final items = await loadUnplacedInvites(widget.api);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) {
        final copy = sheet.launchText;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  copy(ne: 'मेरा निम्ता', en: 'My invites'),
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (items.isEmpty)
                  Text(
                    copy(
                      ne: 'अहिले नाम तोकेर निम्ता गरिएका पोस्ट वा कार्यक्रम छैनन्।',
                      en: 'No posts or events invited by name yet.',
                    ),
                  )
                else
                  for (final item in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.title),
                      subtitle: Text(
                        item.kind == 'EVENT'
                            ? copy(ne: 'कार्यक्रम', en: 'Event')
                            : copy(ne: 'पोस्ट', en: 'Post'),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openChat() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _UnplacedChatScreen(api: widget.api),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlaceNotKnownScreen(
      info: _me?.toInfo(nepali: context.usesNepali),
      isLoading: _loading,
      errorMessage: _error,
      onRetry: _load,
      onChat: _openChat,
      onViewInvites: _openInvites,
    );
  }
}

/// Container for Page 19: admin queue of members without a tree place yet.
class FindTheirPlaceFlowScreen extends StatefulWidget {
  const FindTheirPlaceFlowScreen({
    super.key,
    required this.api,
    required this.familyId,
    required this.familyName,
  });

  final GenealogyApiService api;
  final String familyId;
  final String familyName;

  @override
  State<FindTheirPlaceFlowScreen> createState() =>
      _FindTheirPlaceFlowScreenState();
}

class _FindTheirPlaceFlowScreenState extends State<FindTheirPlaceFlowScreen> {
  UnplacedAdminQueue? _queue;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final queue = await loadUnplacedAdminQueue(widget.api, widget.familyId);
      if (!mounted) return;
      setState(() {
        _queue = queue;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _showMemberActions(WaitingMemberInfo member) async {
    final copy = context.launchText;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(member.name, style: Theme.of(sheet).textTheme.titleMedium),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('find-place-action-existing'),
                onPressed: () => Navigator.pop(sheet, 'existing'),
                child: Text(
                  copy(
                    ne: 'यो पहिले नै भएको व्यक्ति हो',
                    en: 'This is an existing person',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('find-place-action-path'),
                onPressed: () => Navigator.pop(sheet, 'path'),
                child: Text(
                  copy(
                    ne: 'आफन्तसहित थप्नुहोस्',
                    en: 'Add with relatives',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(sheet, 'mit'),
                child: Text(
                  member.status == WaitingMemberStatus.mitOrFriend
                      ? copy(ne: 'स्थान खोज्न बाँकी बनाउनुहोस्', en: 'Mark as needs a place')
                      : copy(ne: 'मित / साथी बनाउनुहोस्', en: 'Mark as mit / friend'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(sheet, 'end'),
                child: Text(copy(ne: 'हटाउनुहोस्', en: 'End waiting')),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'existing') {
      final picked = await Navigator.push<PersonSummary>(
        context,
        MaterialPageRoute<PersonSummary>(
          builder: (_) => _ExistingPersonPickerScreen(
            api: widget.api,
            title: copy(
              ne: 'यो पहिले नै भएको व्यक्ति हो',
              en: 'This is an existing person',
            ),
            subtitle: copy(
              ne: 'तपाईंले देख्न सक्ने व्यक्तिमध्येबाट छान्नुहोस्। दोस्रो सहमति पछि मात्र जोडिनेछ।',
              en: 'Choose from people you can see. A second yes is needed before they are linked.',
            ),
          ),
        ),
      );
      if (picked == null || !mounted) return;
      await placeExistingMember(widget.api, member.id, picked.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            copy(
              ne: 'दोस्रो सहमतिका लागि पठाइयो।',
              en: 'Sent for a second yes.',
            ),
          ),
        ),
      );
      await _load();
    } else if (action == 'path') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HowRelatedPathFlowScreen(
            api: widget.api,
            unplacedId: member.id,
          ),
        ),
      );
      await _load();
    } else if (action == 'mit') {
      await markUnplacedMit(
        widget.api,
        member.id,
        mitOrFriend: member.status != WaitingMemberStatus.mitOrFriend,
      );
      await _load();
    } else if (action == 'end') {
      await endUnplacedMember(widget.api, member.id);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _queue?.familyName(context.usesNepali) ?? widget.familyName;
    return FindTheirPlaceScreen(
      familyName: name,
      members: _queue?.members ?? const [],
      isLoading: _loading,
      errorMessage: _error,
      onRetry: _load,
      onBack: () => Navigator.maybePop(context),
      onPlaceInTree: _showMemberActions,
      onViewDetails: _showMemberActions,
      onChat: (member) async {
        await Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => _UnplacedChatScreen(
              api: widget.api,
              unplacedId: member.id,
              title: member.name,
            ),
          ),
        );
      },
    );
  }
}

class _ExistingPersonPickerScreen extends StatelessWidget {
  const _ExistingPersonPickerScreen({
    required this.api,
    required this.title,
    this.subtitle,
  });

  final GenealogyApiService api;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FamilyPageTopBar(
                title: title,
                onBack: () => Navigator.maybePop(context),
                backKey: const Key('existing-picker-back'),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle!,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: colors.muted),
                ),
              ],
              const SizedBox(height: 16),
              PersonFinder(
                api: api,
                label: copy(ne: 'नाम खोज्नुहोस्', en: 'Search by name'),
                onTap: (person) => Navigator.pop(context, person),
                trailing: (_) => AppIcon(
                  AppGlyph.next,
                  size: 20,
                  color: colors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnplacedChatScreen extends StatefulWidget {
  const _UnplacedChatScreen({
    required this.api,
    this.unplacedId,
    this.title,
  });

  final GenealogyApiService api;
  final String? unplacedId;
  final String? title;

  @override
  State<_UnplacedChatScreen> createState() => _UnplacedChatScreenState();
}

class _UnplacedChatScreenState extends State<_UnplacedChatScreen> {
  final _ctrl = TextEditingController();
  List<UnplacedChatMessage> _messages = const [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await loadUnplacedChat(
        widget.api,
        unplacedId: widget.unplacedId,
      );
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final sent = await sendUnplacedChat(
        widget.api,
        text,
        unplacedId: widget.unplacedId,
      );
      if (!mounted) return;
      _ctrl.clear();
      setState(() => _messages = [..._messages, sent]);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = friendlyError(error, nepali: context.usesNepali));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? copy(ne: 'कुरा गर्नुहोस्', en: 'Chat')),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: FamilyLoadingBody(cardCount: 2),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _messages.length,
                      itemBuilder: (ctx, i) {
                        final m = _messages[i];
                        return Align(
                          alignment: m.isMine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: m.isMine ? colors.softPeach : colors.stone,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(m.text),
                          ),
                        );
                      },
                    ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: copy(
                          ne: 'सन्देश लेख्नुहोस्…',
                          en: 'Write a message…',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: copy(ne: 'पठाउनुहोस्', en: 'Send'),
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
