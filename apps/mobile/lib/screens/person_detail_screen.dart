import 'package:flutter/material.dart';

import '../localization/birth_date_words.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/add_relative.dart';
import '../widgets/call_person_button.dart';
import '../widgets/invite_relative.dart';
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import '../widgets/stale_notice.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/look/look_parts.dart';
import 'access_invite_screen.dart';
import 'chat_screen.dart';
import 'kinship_path_sheet.dart';
import 'link_requests_screen.dart';
import 'member_disputes_screen.dart';
import 'memorial/memorial_page.dart';
import 'memorial/shraddha_section.dart';
import 'read_only_tree_screen.dart';

class PersonDetailScreen extends StatefulWidget {
  final String personId;
  final GenealogyApiService apiService;
  final String? viewerPersonId;

  const PersonDetailScreen({
    super.key,
    required this.personId,
    required this.apiService,
    this.viewerPersonId,
  });

  @override
  State<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends State<PersonDetailScreen> {
  PersonDetail? _person;
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false;
  bool _isLoading = true;
  bool _messaging = false;
  String? _errorKey;
  DateTime? _staleAt;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.apiService, _api) &&
      _api.pushSessionGeneration == _generation;

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _expired = true;
        _person = null;
        _staleAt = null;
        _isLoading = false;
        _messaging = false;
        _errorKey = 'sessionChanged';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _api = widget.apiService;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _fetchDetail();
  }

  Future<void> _fetchDetail() async {
    final key = '/genealogy/people/${widget.personId}';
    if (_person == null) {
      final saved = await _api.lastSeen.get(key);
      if (!_current) return;
      if (saved != null) {
        setState(() {
          _person = PersonDetail.fromJson(
              Map<String, dynamic>.from(saved.value as Map));
          _isLoading = false;
        });
      }
    }
    try {
      final data = await _api.getPerson(widget.personId);
      if (!_current) return;
      setState(() {
        _person = data;
        _isLoading = false;
        _staleAt = null;
      });
    } catch (_) {
      final saved = await _api.lastSeen.get(key);
      if (!_current) return;
      setState(() {
        if (saved != null && _person != null) {
          _staleAt = saved.at;
        } else {
          _person = null;
          _staleAt = null;
          _errorKey = 'unavailable';
        }
        _isLoading = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant PersonDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.apiService, widget.apiService) ||
        oldWidget.personId != widget.personId) {
      _expired = true;
      _sessionChanged();
    }
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  bool _isSelf(PersonDetail p) {
    final accountId = _api.chatAccountId;
    if (accountId != null &&
        p.claimedByUserId != null &&
        p.claimedByUserId == accountId) {
      return true;
    }
    if (widget.viewerPersonId != null && widget.viewerPersonId == p.id) {
      return true;
    }
    return false;
  }

  void _openTree(PersonDetail p) {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReadOnlyTreeScreen(
          rootPersonId: p.id,
          apiService: widget.apiService,
          myPersonId: widget.viewerPersonId,
        ),
      ),
    );
  }

  void _openMemorial(PersonDetail p, String displayName) {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MemorialPage(
          api: _api,
          personId: p.id,
          name: displayName,
        ),
      ),
    );
  }

  void _openInvite() {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AccessInviteScreen(api: _api),
      ),
    );
  }

  Future<void> _openMessage(PersonDetail p) async {
    if (!_current || _messaging) return;
    setState(() => _messaging = true);
    try {
      await openDirectChatWithPerson(
        context: context,
        api: _api,
        personId: p.id,
        isCurrent: () => _current,
      );
    } finally {
      if (_current) {
        setState(() => _messaging = false);
      }
    }
  }

  void _openRelationshipPath(PersonDetail p, String displayName) {
    if (!_current) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => KinshipPathSheet(
        api: _api,
        targetPersonId: p.id,
        targetDisplayName: displayName,
        onOpenFamilyConnections: () {
          Navigator.pop(sheetContext);
          if (_current) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => LinkRequestsScreen(api: _api),
              ),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            copy(ne: 'विवरण लोड हुँदैछ...', en: 'Loading details...'),
          ),
        ),
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_errorKey != null || _person == null) {
      final errorMessage = _errorKey == 'sessionChanged'
          ? copy(
              ne: 'तपाईंको साइन इन बदलियो; विवरण फेरि खोल्नुहोस्।',
              en: 'Your sign-in changed. Open this person again.',
            )
          : _errorKey == 'unavailable'
              ? copy(
                  ne: 'विवरण उपलब्ध छैन।',
                  en: 'Person details unavailable.',
                )
              : copy(ne: 'विवरण फेला परेन', en: 'Details not found');
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'त्रुटि', en: 'Error'))),
        body: Center(child: Text(errorMessage)),
      );
    }

    final p = _person!;
    final displayName = p.displayName(usesNepali);
    if (p.nameOnly) return _nameOnly(context, p, displayName);
    final isDeceased = p.livingStatus == LivingStatus.deceased;

    final birthDateText = _formatPersonDate(
      context,
      dateBs: p.birthDateBs,
      yearBs: p.birthYearBs,
      dateAd: p.birthDateAd,
    );
    final deathDateText = isDeceased
        ? _formatPersonDate(
            context,
            dateBs: p.deathDateBs,
            yearBs: p.deathYearBs,
            dateAd: p.deathDateAd,
          )
        : null;

    final infoRows = <Widget>[
      if (p.branchDisplayName(usesNepali) case final branch?)
        _infoRow(copy(ne: 'शाखा', en: 'Branch'), branch),
      if (p.generation != null)
        _infoRow(
          copy(ne: 'पुस्ता', en: 'Generation'),
          copy(
            ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
            en: 'Generation ${p.generation}',
          ),
        ),
      if (birthDateText != null)
        _infoRow(
          copy(ne: 'जन्म मिति', en: 'Born'),
          birthDateText,
        ),
      if (deathDateText != null)
        _infoRow(
          copy(ne: 'स्वर्गारोहण मिति', en: 'Died'),
          deathDateText,
        ),
      if (_hasText(p.birthPlace))
        _infoRow(copy(ne: 'जन्मस्थान', en: 'Birthplace'), p.birthPlace!.trim()),
      if (_hasText(p.moolGhar))
        _infoRow(copy(ne: 'मूलघर', en: 'Mool Ghar'), p.moolGhar!.trim()),
      if (_hasText(p.gotra))
        _infoRow(copy(ne: 'गोत्र', en: 'Gotra'), p.gotra!.trim()),
      if (_hasText(p.currentAddress))
        _infoRow(
          copy(ne: 'हालको ठेगाना', en: 'Current address'),
          p.currentAddress!.trim(),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(displayName),
        actions: [
          if (p.isClaimed && widget.apiService.authToken != null)
            IconButton(
              icon: const Icon(Icons.flag_outlined),
              tooltip: copy(
                  ne: 'गलत व्यक्ति जोडिएको', en: 'Wrong person linked'),
              onPressed: () {
                if (_current) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          MemberDisputesScreen(api: _api, personId: p.id),
                    ),
                  );
                }
              },
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_staleAt != null)
              StaleNotice(savedAt: _staleAt!, onRetry: _fetchDetail),
            _header(context, p, displayName),
            const SizedBox(height: 20),
            ..._actions(context, p, displayName),
            if (isDeceased)
              ShraddhaSection(
                  api: _api,
                  personId: p.id,
                  name: displayName,
                  photoVersion: p.photoVersion,
                  padding: const EdgeInsets.only(top: 16, bottom: 4)),
            if (infoRows.isNotEmpty) ...[
              _heading(context, copy(ne: 'विवरण', en: 'Details')),
              ...infoRows,
            ],
            _heading(context, copy(ne: 'अभिभावकहरू', en: 'Parents')),
            ..._parents(context, p),
            _heading(context, copy(ne: 'जीवनसाथी', en: 'Spouses')),
            ..._spouses(context, p),
            _heading(
              context,
              '${copy(ne: 'सन्तानहरू', en: 'Children')} (${context.bsNumber(p.children.length)})',
            ),
            ..._children(context, p),
          ],
        ),
      ),
    );
  }

  /// Someone further away: what we may show, and the one thing to do next.
  Widget _nameOnly(BuildContext context, PersonDetail p, String displayName) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(title: Text(displayName)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, p, displayName),
            const SizedBox(height: 8),
            if (p.generation != null)
              Text(
                copy(
                    ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
                    en: 'Generation ${p.generation}'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            const SizedBox(height: 12),
            Text(
              copy(
                  ne: 'टाढाका नातेदारको नाम र पुस्ता मात्र देखिन्छ।',
                  en: 'For distant relatives, only the name and generation are shown.'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const Key('person-action-tree'),
              onPressed: () => _openTree(p),
              icon: const Icon(Icons.account_tree_outlined),
              label: Text(copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, PersonDetail p, String displayName) {
    final copy = context.launchText;
    final deceased = p.livingStatus == LivingStatus.deceased;
    return Column(
      children: [
        ArchFrame(
          child: PersonAvatar(
            api: _api,
            personId: p.id,
            photoVersion: p.photoVersion,
            name: displayName,
            size: 132,
            arch: true,
            deceased: deceased,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          displayName,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (_api.authToken != null)
          AsyncRelationLine(
            api: _api,
            personId: p.id,
            textAlign: TextAlign.center,
            padding: const EdgeInsets.only(top: 4),
          ),
        if (deceased) ...[
          const SizedBox(height: 8),
          SoftPill(copy(ne: 'स्मृतिमा', en: 'In loving memory'),
              background: context.colors.stone),
        ],
      ],
    );
  }

  /// One filled button: Message when it is possible, otherwise the tree.
  List<Widget> _actions(
    BuildContext context,
    PersonDetail p,
    String displayName,
  ) {
    final copy = context.launchText;
    final isSelf = _isSelf(p);
    final isDeceased = p.livingStatus == LivingStatus.deceased;
    final signedIn = _api.authToken != null;
    final canMessage = !isSelf && !isDeceased && signedIn;
    const gap = SizedBox(height: 10);
    final treeLabel = Text(copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree'));
    const treeIcon = Icon(Icons.account_tree_outlined);
    return [
      if (canMessage) ...[
        FilledButton.icon(
          key: const Key('person-action-message'),
          onPressed: _messaging ? null : () => _openMessage(p),
          icon: const Icon(Icons.chat_bubble_outline),
          label: Text(copy(ne: 'सन्देश', en: 'Message')),
        ),
        gap,
        OutlinedButton.icon(
          key: const Key('person-action-tree'),
          onPressed: () => _openTree(p),
          icon: treeIcon,
          label: treeLabel,
        ),
        if (p.contactPhone != null && !p.isMinorProtected) ...[
          gap,
          CallPersonButton(phone: p.contactPhone),
        ],
      ] else ...[
        if (isDeceased && signedIn) ...[
          FilledButton.icon(
            key: const Key('person-action-memorial'),
            onPressed: () => _openMemorial(p, displayName),
            icon: const Icon(Icons.local_florist_outlined),
            label: Text(copy(ne: 'स्मृति पृष्ठ', en: 'Memorial page')),
          ),
          gap,
        ],
        if (isDeceased && signedIn)
          OutlinedButton.icon(
            key: const Key('person-action-tree'),
            onPressed: () => _openTree(p),
            icon: treeIcon,
            label: treeLabel,
          )
        else
          FilledButton.icon(
            key: const Key('person-action-tree'),
            onPressed: () => _openTree(p),
            icon: treeIcon,
            label: treeLabel,
          ),
      ],
      if (signedIn) ...[
        gap,
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (type, key, label) in [
              ('ADD_PARENT', 'parent', copy(ne: 'अभिभावक थप्नुहोस्', en: 'Add parent')),
              ('ADD_CHILD', 'child', copy(ne: 'सन्तान थप्नुहोस्', en: 'Add child')),
              ('ADD_SPOUSE', 'spouse', copy(ne: 'जीवनसाथी थप्नुहोस्', en: 'Add spouse')),
            ])
              OutlinedButton(
                key: Key('person-add-$key'),
                onPressed: () => showAddRelative(context,
                    api: _api,
                    personId: p.id,
                    personName: displayName,
                    type: type),
                child: Text(label),
              ),
          ],
        ),
      ],
      if (!isSelf && signedIn) ...[
        gap,
        OutlinedButton.icon(
          key: const Key('person-action-relationship'),
          onPressed: () => _openRelationshipPath(p, displayName),
          icon: const Icon(Icons.route_outlined),
          label: Text(
            copy(ne: 'हाम्रो नाता के हो?', en: 'How are we related?'),
          ),
        ),
      ],
      if (!isSelf && !isDeceased && !p.isClaimed && signedIn) ...[
        gap,
        InviteRelativeBox(
          api: _api,
          personId: p.id,
          name: displayName,
          otherwise: OutlinedButton.icon(
            key: const Key('person-action-invite'),
            onPressed: _openInvite,
            icon: const Icon(Icons.person_add_alt_outlined),
            label: Text(
              copy(ne: 'सामेल हुन निम्तो दिनुहोस्', en: 'Invite to join'),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _heading(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );

  Widget _none(BuildContext context, String text) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);

  List<Widget> _parents(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
    if (p.parents.isEmpty) {
      return [
        _none(
          context,
          copy(ne: 'कुनै अभिभावक जोडिएको छैन', en: 'No parents linked'),
        ),
      ];
    }
    return [
      for (final parent in p.parents)
        _relative(
          context,
          id: parent.targetPersonId,
          name: parent.person?.displayName(context.usesNepali),
          unknown: copy(ne: 'अज्ञात अभिभावक', en: 'Unknown parent'),
          subtitle: switch (parent.person?.gender) {
            Gender.male => copy(ne: 'पिता', en: 'Father'),
            Gender.female => copy(ne: 'आमा', en: 'Mother'),
            _ => copy(ne: 'अभिभावक', en: 'Parent'),
          },
          deceased: parent.person?.livingStatus == LivingStatus.deceased,
          photoVersion: parent.person?.photoVersion,
        ),
    ];
  }

  List<Widget> _spouses(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
    if (p.spouses.isEmpty) {
      return [
        _none(
          context,
          copy(ne: 'कुनै जीवनसाथी जोडिएको छैन', en: 'No spouses linked'),
        ),
      ];
    }
    return [
      for (final spouse in p.spouses)
        _relative(
          context,
          id: spouse.targetPersonId,
          name: spouse.person?.displayName(context.usesNepali),
          unknown: copy(ne: 'अज्ञात जीवनसाथी', en: 'Unknown spouse'),
          subtitle: spouse.marriageDateBs != null
              ? '${copy(ne: 'विवाह', en: 'Married')}: ${context.bsText(spouse.marriageDateBs!)}'
              : copy(ne: 'जीवनसाथी', en: 'Spouse'),
          deceased: spouse.person?.livingStatus == LivingStatus.deceased,
          photoVersion: spouse.person?.photoVersion,
        ),
    ];
  }

  List<Widget> _children(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
    if (p.children.isEmpty) {
      return [
        _none(
          context,
          copy(ne: 'कुनै सन्तान जोडिएको छैन', en: 'No children linked'),
        ),
      ];
    }
    return [
      for (final child in p.children)
        _relative(
          context,
          id: child.targetPersonId,
          name: child.person?.displayName(context.usesNepali),
          unknown: copy(ne: 'अज्ञात सन्तान', en: 'Unknown child'),
          subtitle: switch (child.person?.gender) {
            Gender.male => copy(ne: 'छोरा', en: 'Son'),
            Gender.female => copy(ne: 'छोरी', en: 'Daughter'),
            _ => copy(ne: 'सन्तान', en: 'Child'),
          },
          deceased: child.person?.livingStatus == LivingStatus.deceased,
          photoVersion: child.person?.photoVersion,
        ),
    ];
  }

  Widget _relative(
    BuildContext context, {
    required String id,
    required String? name,
    required String unknown,
    required String subtitle,
    required bool deceased,
    String? photoVersion,
  }) {
    final shown = name != null && name.isNotEmpty ? name : unknown;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.outline)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
        leading: PersonAvatar(
            api: _api,
            personId: id,
            photoVersion: photoVersion,
            name: shown,
            size: 48,
            deceased: deceased),
        title: Text(shown, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        trailing: Icon(Icons.chevron_right, color: context.colors.muted),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PersonDetailScreen(
                personId: id,
                apiService: widget.apiService,
                viewerPersonId: widget.viewerPersonId,
              ),
            ),
          );
        },
      ),
    );
  }

  bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

  String? _formatPersonDate(
    BuildContext context, {
    required String? dateBs,
    required int? yearBs,
    required String? dateAd,
  }) =>
      birthDateWords(context, bs: dateBs, yearBs: yearBs, ad: dateAd);

  Widget _infoRow(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.outline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: context.colors.muted, fontSize: 14),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 16,
              color: context.colors.text,
            ),
          ),
        ],
      ),
    );
  }
}
