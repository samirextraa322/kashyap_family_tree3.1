import 'package:flutter/material.dart';

import '../localization/birth_date_words.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/families.dart';
import '../services/genealogy_api_service.dart';
import '../services/bs_calendar.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import '../widgets/my_birth_date.dart';
import '../widgets/add_relative.dart';
import '../widgets/call_person_button.dart';
import '../widgets/elder_stories.dart';
import '../widgets/invite_relative.dart';
import '../widgets/person_avatar.dart';
import '../widgets/relation_line.dart';
import '../widgets/stale_notice.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/look/look_parts.dart';
import 'access_invite_screen.dart';
import 'change_request_screen.dart';
import 'chat_screen.dart';
import 'choose_person_screen.dart';
import 'same_person_screen.dart';
import 'joins/join_parts.dart' show mayJoinFamilies;
import 'joins/join_start_screen.dart';
import 'joins/joins_screen.dart' show joinTitleEn, joinTitleNe;
import 'kinship_path_sheet.dart';
import 'link_requests_screen.dart';
import 'member_disputes_screen.dart';
import 'memorial/memorial_page.dart';
import 'memorial/shraddha_section.dart';
import 'our_roots_screen.dart';
import 'read_only_tree_screen.dart';
import '../services/relation_to_me.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/quiet_loading.dart';

class PersonDetailScreen extends StatefulWidget {
  final String personId;
  final GenealogyApiService apiService;
  final String? viewerPersonId;
  /// Source family when opened from an aggregate several-family list.
  /// Leaves the user's selected family unchanged.
  final String? familyId;

  const PersonDetailScreen({
    super.key,
    required this.personId,
    required this.apiService,
    this.viewerPersonId,
    this.familyId,
  });

  @override
  State<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends State<PersonDetailScreen> {
  PersonDetail? _person;
  late final GenealogyApiService _api;
  late final int _generation;
  FamilyOperation? _familyOp;

  /// The family this member may join to others, when that is offered.
  String? _joinFamilyId;

  Future<T> _inFamily<T>(Future<T> Function() work) {
    final op = _familyOp;
    return op == null ? work() : op.run(work);
  }
  bool _expired = false;
  bool _isLoading = true;
  bool _messaging = false;

  /// What the server offers for this person; UNKNOWN when it could not say,
  /// null while asking.
  String? _reach;
  String? _errorKey;
  DateTime? _staleAt;

  /// Who is looking, and their own record as last seen: only to say in plain
  /// words how this person stands to them.
  String? _me;
  PersonDetail? _mine;

  /// The name moves up into the bar once the large one has scrolled away.
  final _nameInBar = ValueNotifier(false);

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
        _mine = null;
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
    final fid = widget.familyId;
    if (fid != null && _api.familyPlaces.contains(fid)) {
      _familyOp = _api.captureFamilyFor(fid);
    }
    _api.sessionChanges.addListener(_sessionChanged);
    _me = widget.viewerPersonId;
    _fetchDetail();
    _loadMine();
    _loadReach();
    _loadMayJoin();
  }

  Future<void> _loadMayJoin() async {
    if (_api.authToken == null) return;
    try {
      if (!(await _api.capabilities()).familyCommonAncestor) return;
      final mine = await loadMyFamilies(_api);
      final family = widget.familyId == null
          ? mine.active
          : mine.families.where((f) => f.id == widget.familyId).firstOrNull;
      if (!_current || family == null || !mayJoinFamilies(family)) return;
      setState(() => _joinFamilyId = family.id);
    } catch (_) {
      // The page is complete without it; My family offers the same.
    }
  }

  Future<void> _loadReach() async {
    if (_api.authToken == null) return;
    final reach = await _inFamily(() => _api.messageReach(widget.personId));
    if (_current) setState(() => _reach = reach ?? 'UNKNOWN');
  }

  Future<void> _addBirthDate() async {
    if (!_current) return;
    await Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => MyBirthDateScreen(api: _api)));
    if (_current) await _loadReach();
  }

  Future<void> _loadMine() async {
    var me = _me;
    final lastSeen = _familyOp?.lastSeen ?? _api.lastSeen;
    if (me == null) {
      final profile = await lastSeen.get('/profile/me');
      final id = profile?.value is Map ? profile!.value['personId'] : null;
      if (id is String && id.isNotEmpty) me = id;
    }
    if (me == null || !_current) return;
    final saved = await lastSeen.get('/genealogy/people/$me');
    if (!_current) return;
    setState(() {
      _me = me;
      if (saved?.value is Map) {
        _mine =
            PersonDetail.fromJson(Map<String, dynamic>.from(saved!.value as Map));
      }
    });
  }

  Future<void> _fetchDetail() async {
    final key = '/genealogy/people/${widget.personId}';
    final lastSeen = _familyOp?.lastSeen ?? _api.lastSeen;
    if (_person == null) {
      final saved = await lastSeen.get(key);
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
      final data = await _inFamily(() => _api.getPerson(widget.personId));
      if (!_current) return;
      setState(() {
        _person = data;
        _isLoading = false;
        _staleAt = null;
      });
    } catch (_) {
      final saved = await lastSeen.get(key);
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
    _nameInBar.dispose();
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
      return Scaffold(appBar: AppBar(), body: const LoadingPerson());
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
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(errorMessage, textAlign: TextAlign.center),
                if (!_expired) ...[
                  const SizedBox(height: 12),
                  TextButton(style: context.redWords, 
                    key: const ValueKey('person-retry'),
                    onPressed: () {
                      setState(() {
                        _errorKey = null;
                        _isLoading = true;
                      });
                      _fetchDetail();
                    },
                    child: Text(
                      copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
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
      if (birthDateText != null)
        _infoRow(
          copy(ne: 'जन्म मिति', en: 'Born'),
          birthDateText,
        ),
      if (deathDateText != null)
        _infoRow(
          copy(ne: 'निधन मिति', en: 'Died'),
          deathDateText,
        ),
      if (_hasText(p.birthPlace))
        _infoRow(copy(ne: 'जन्मस्थान', en: 'Birthplace'), p.birthPlace!.trim()),
      if (_hasText(p.moolGhar))
        _infoRow(copy(ne: 'मूलघर', en: 'Mool Ghar'), p.moolGhar!.trim()),
      if (_hasText(p.gotra))
        p.fromConnectedFamily
            ? _infoRow(copy(ne: 'गोत्र', en: 'Gotra'), p.gotra!.trim())
            : Semantics(
                button: true,
                label: '${copy(ne: 'गोत्र', en: 'Gotra')}: ${p.gotra!.trim()}',
                onTap: () => OurRootsScreen.open(context, widget.apiService),
                excludeSemantics: true,
                child: InkWell(
                  key: const Key('person-gotra'),
                  onTap: () => OurRootsScreen.open(context, widget.apiService),
                  child: Row(children: [
                    Expanded(
                        child: _infoRow(
                            copy(ne: 'गोत्र', en: 'Gotra'), p.gotra!.trim())),
                    AppIcon(AppGlyph.next,
                        size: 20, color: context.colors.muted),
                  ]),
                ),
              ),
      if (_hasText(p.currentAddress))
        _infoRow(
          copy(ne: 'हालको ठेगाना', en: 'Current address'),
          p.currentAddress!.trim(),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: _barTitle(displayName),
        actions: [
          if (p.isClaimed &&
              !p.fromConnectedFamily &&
              widget.apiService.authToken != null)
            IconButton(
              icon: const AppIcon(AppGlyph.flag),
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
          if (_maySayDuplicate(p))
            PopupMenuButton<void>(
              key: const Key('person-menu'),
              icon: const AppIcon(AppGlyph.more),
              tooltip: copy(ne: 'थप', en: 'More'),
              itemBuilder: (_) => [
                if (!_isSelf(p) && p.livingStatus != LivingStatus.deceased)
                  PopupMenuItem<void>(
                    key: const Key('person-record-passing'),
                    height: 48,
                    onTap: () {
                      if (!_current) return;
                      Navigator.push(context, MaterialPageRoute<void>(
                        builder: (_) => ChangeRequestScreen(personId: p.id,
                            personName: displayName, apiService: _api,
                            initialType: 'RECORD_DEATH')));
                    },
                    child: Text(copy(ne: 'मृत्यु विवरण', en: 'Record a passing')),
                  ),
                PopupMenuItem<void>(
                  key: const Key('person-same-as'),
                  onTap: () => _sayDuplicate(p),
                  child: Text(copy(
                      ne: 'यो र अर्को एउटै व्यक्ति हुन सक्छ…',
                      en: 'May be the same person as…')),
                ),
              ],
            ),
        ],
      ),
      body: _watchName(SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_staleAt != null)
              StaleNotice(savedAt: _staleAt!, onRetry: _fetchDetail),
            _header(context, p, displayName),
            const SizedBox(height: 20),
            ..._actions(context, p, displayName),
            ..._joinAction(context, p),
            if (isDeceased && !p.fromConnectedFamily)
              ShraddhaSection(
                  api: _api,
                  personId: p.id,
                  name: displayName,
                  photoVersion: p.photoVersion,
                  padding: const EdgeInsets.only(top: 16, bottom: 4)),
            if (_api.authToken != null && !p.fromConnectedFamily)
              PersonStoriesSection(api: _api, personId: p.id),
            ..._family(context, p, displayName),
            if (infoRows.isNotEmpty) ...[
              _heading(context, copy(ne: 'विवरण', en: 'Details')),
              ...infoRows,
            ],
          ],
        ),
      )),
    );
  }

  /// Signed in, on a page of the family they are in now: the search for the
  /// other person looks there. The server decides who may report.
  bool _maySayDuplicate(PersonDetail p) =>
      _api.authToken != null &&
      !p.fromConnectedFamily &&
      (widget.familyId == null ||
          widget.familyId == _api.familyPlaces.chosenFamilyId);

  void _sayDuplicate(PersonDetail p) {
    if (!_current) return;
    final api = _api;
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (page) => ChoosePersonScreen(
                api: api,
                excludeId: p.id,
                title: page.launchText(ne: 'अर्को व्यक्ति', en: 'The other person'),
                question: page.launchText(
                    ne: '${p.displayName(true)} र कुन व्यक्ति एउटै हुन सक्छन्?',
                    en: 'Who may be the same person as ${p.displayName(false)}?'),
                onChosen: (chooser, other) async {
                  final done = await Navigator.push<bool>(
                      chooser,
                      MaterialPageRoute<bool>(
                          builder: (_) => SamePersonScreen(
                              api: api, first: p, secondId: other.id)));
                  if (done == true && chooser.mounted) Navigator.pop(chooser);
                })));
  }

  Widget _barTitle(String name) => ValueListenableBuilder(
        valueListenable: _nameInBar,
        builder: (context, shown, _) => ExcludeSemantics(
          excluding: !shown,
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            child: shown ? Text(name) : const SizedBox.shrink(),
          ),
        ),
      );

  Widget _watchName(Widget page) => NotificationListener<ScrollNotification>(
        onNotification: (scroll) {
          // The arch and the name under it.
          if (scroll.depth == 0) _nameInBar.value = scroll.metrics.pixels > 230;
          return false;
        },
        child: page,
      );

  /// Parents, spouses and children as faces, then one way to add someone.
  List<Widget> _family(
      BuildContext context, PersonDetail p, String displayName) {
    final copy = context.launchText;
    return [
      if (!p.fromConnectedFamily &&
          p.parents.isEmpty &&
          p.spouses.isEmpty &&
          p.children.isEmpty) ...[
        _heading(context, copy(ne: 'परिवार', en: 'Family')),
        _none(context,
            copy(ne: 'परिवार अझै जोडिएको छैन।', en: 'No family added yet.')),
      ],
      if (p.parents.isNotEmpty) ...[
        _heading(context, copy(ne: 'आमाबुबा', en: 'Parents')),
        ..._parents(context, p),
      ],
      if (p.spouses.isNotEmpty) ...[
        _heading(context, copy(ne: 'जीवनसाथी', en: 'Spouse')),
        ..._spouses(context, p),
      ],
      if (p.children.isNotEmpty) ...[
        _heading(context, copy(ne: 'सन्तान', en: 'Children')),
        ..._children(context, p),
      ],
      if (_api.authToken != null && !p.fromConnectedFamily && !_isSelf(p))
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('person-fix-details'),
            style: TextButton.styleFrom(
                minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
              builder: (_) => ChangeRequestScreen(personId: p.id,
                  personName: displayName, apiService: _api))),
            icon: const AppIcon(AppGlyph.edit, size: 20),
            label: Text(copy(ne: 'विवरण सच्याउन अनुरोध गर्नुहोस्', en: 'Ask to fix details')),
          ),
        ),
      if (_api.authToken != null && !p.fromConnectedFamily)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              key: const Key('person-add-relative'),
              onPressed: () => showAddRelative(context,
                  api: _api, personId: p.id, personName: displayName, isMe: _isSelf(p)),
              icon: const AppIcon(AppGlyph.plus),
              label: Text(copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative')),
            ),
          ),
        ),
    ];
  }

  /// Someone further away: what we may show, and the one thing to do next.
  Widget _nameOnly(BuildContext context, PersonDetail p, String displayName) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(title: _barTitle(displayName)),
      body: _watchName(SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, p, displayName),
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
              icon: const AppIcon(AppGlyph.tree),
              label: Text(copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree')),
            ),
          ],
        ),
      )),
    );
  }

  Widget _header(BuildContext context, PersonDetail p, String displayName) {
    final copy = context.launchText;
    final deceased = p.livingStatus == LivingStatus.deceased;
    final relation = relationToMe(p, _isSelf(p) ? p.id : _me, mine: _mine);
    final who = [
      if (relation != null)
        relationToMeLabel(relation,
            nepali: context.usesNepali, gender: p.gender),
      // A generation number beside "your father" only puzzles.
      if (p.generation != null &&
          (relation == null || relation == RelationToMe.self))
        copy(
            ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
            en: 'Generation ${p.generation}'),
    ].join(' · ');
    return Column(
      children: [
        RoundFrame(
          child: PersonAvatar(
            api: _api,
            personId: p.id,
            photoVersion: p.photoVersion,
            name: displayName,
            size: 132,
            deceased: deceased,
            decorative: true,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          displayName,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        if (who.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            who,
            key: const Key('person-who'),
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: context.colors.muted),
          ),
        ],
        // Further away than the page itself can tell.
        if (!p.fromConnectedFamily &&
            relation == null &&
            !_isSelf(p) &&
            _api.authToken != null)
          AsyncRelationLine(
            api: _api,
            personId: p.id,
            gender: p.gender,
            textAlign: TextAlign.center,
            padding: const EdgeInsets.only(top: 4),
          ),
        if (p.fromConnectedFamily) ...[
          const SizedBox(height: 8),
          SoftPill(
            copy(ne: 'जोडिएको परिवारबाट', en: 'From a connected family'),
            key: const Key('person-from-connected-family'),
            background: context.colors.stone,
          ),
        ],
        if (deceased) ...[
          const SizedBox(height: 8),
          SoftPill(copy(ne: 'स्मृतिमा', en: 'In loving memory'),
              background: context.colors.stone),
        ],
      ],
    );
  }

  /// One filled button at most: Message, or on my own page the tree. Someone
  /// who has died gets a quiet page without red.
  /// For the family's owner or admin: start from this person as the ancestor.
  List<Widget> _joinAction(BuildContext context, PersonDetail p) {
    final familyId = _joinFamilyId;
    if (familyId == null || p.fromConnectedFamily || p.isMinorProtected) {
      return const [];
    }
    return [
      const SizedBox(height: 12),
      SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: LinkRow(
          key: const Key('person-action-ancestor'),
          glyph: AppGlyph.family,
          title: context.launchText(ne: joinTitleNe, en: joinTitleEn),
          subtitle: context.launchText(
              ne: 'उहाँलाई साझा पुर्खा मानेर',
              en: 'With this person as the shared ancestor'),
          onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute<void>(
                  builder: (_) => JoinStartScreen(
                      api: _api, familyId: familyId, person: p))),
        ),
      ),
    ];
  }

  List<Widget> _actions(
    BuildContext context,
    PersonDetail p,
    String displayName,
  ) {
    final copy = context.launchText;
    final isSelf = _isSelf(p);
    final isDeceased = p.livingStatus == LivingStatus.deceased;
    final signedIn = _api.authToken != null;
    final other = !isSelf && !isDeceased && signedIn;
    // Without an answer the button stays, and a refusal explains itself.
    final canMessage =
        other && (_reach == 'MESSAGE' || _reach == 'UNKNOWN');
    final canInvite = other &&
        !p.isClaimed &&
        (_reach == 'INVITE' || _reach == 'UNKNOWN');
    final addBirthDate =
        copy(ne: 'सन्देशका लागि जन्म मिति थप्नुहोस्',
            en: 'Add your birth date to send messages');
    const gap = SizedBox(height: 8);
    final tree = copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'View tree');
    final related = copy(ne: 'हाम्रो नाता के हो?', en: 'How are we related?');
    const treeIcon = AppIcon(AppGlyph.tree, size: 20);
    if (isSelf || !signedIn || p.fromConnectedFamily) {
      return [
        FilledButton.icon(
          key: const Key('person-action-tree'),
          onPressed: () => _openTree(p),
          icon: treeIcon,
          label: Text(tree),
        ),
      ];
    }
    return [
      if (canMessage) ...[
        FilledButton.icon(
          key: const Key('person-action-message'),
          onPressed: _messaging ? null : () => _openMessage(p),
          icon: const AppIcon(AppGlyph.chat, size: 20),
          label: Text(copy(ne: 'सन्देश', en: 'Message')),
        ),
        gap,
      ],
      if (other && _reach == 'BIRTH_DATE') ...[
        FilledButton(
          key: const Key('person-action-birth-date'),
          onPressed: _addBirthDate,
          child: Text(addBirthDate, textAlign: TextAlign.center),
        ),
        gap,
      ],
      if (other && p.contactPhone != null && !p.isMinorProtected) ...[
        CallPersonButton(phone: p.contactPhone),
        gap,
      ],
      if (isDeceased) ...[
        OutlinedButton.icon(
          key: const Key('person-action-memorial'),
          onPressed: () => _openMemorial(p, displayName),
          icon: const AppIcon(AppGlyph.diyo, size: 20),
          label: Text(copy(ne: 'स्मृति पृष्ठ', en: 'Memorial page')),
        ),
        gap,
      ],
      ButtonPair(labels: [tree, related], iconSpace: 0, children: [
        OutlinedButton(
          key: const Key('person-action-tree'),
          onPressed: () => _openTree(p),
          child: Text(tree, textAlign: TextAlign.center),
        ),
        OutlinedButton(
          key: const Key('person-action-relationship'),
          onPressed: () => _openRelationshipPath(p, displayName),
          child: Text(related, textAlign: TextAlign.center),
        ),
      ]),
      if (canInvite) ...[
        const SizedBox(height: 12),
        InviteRelativeBox(
          api: _api,
          personId: p.id,
          name: displayName,
          otherwise: TextButton(style: context.redWords, 
            key: const Key('person-action-invite'),
            onPressed: _openInvite,
            child: Text(
              copy(ne: 'सामेल हुन निम्तो दिनुहोस्', en: 'Invite to join'),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _heading(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(top: 32, bottom: 8),
        child: Semantics(
            header: true,
            child: Text(text, style: Theme.of(context).textTheme.titleLarge)),
      );

  Widget _none(BuildContext context, String text) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);

  List<Widget> _parents(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
    return [
      for (final parent in p.parents)
        _relative(
          context,
          id: parent.targetPersonId,
          name: parent.person?.displayName(context.usesNepali),
          unknown: copy(ne: 'अज्ञात आमाबुबा', en: 'Unknown parent'),
          subtitle: switch (parent.person?.gender) {
            Gender.male => copy(ne: 'बुबा', en: 'Father'),
            Gender.female => copy(ne: 'आमा', en: 'Mother'),
            _ => copy(ne: 'आमाबुबा मध्ये एक', en: 'Parent'),
          },
          deceased: parent.person?.livingStatus == LivingStatus.deceased,
          photoVersion: parent.person?.photoVersion,
        ),
    ];
  }

  List<Widget> _spouses(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
    return [
      for (final spouse in p.spouses)
        _relative(
          context,
          id: spouse.targetPersonId,
          name: spouse.person?.displayName(context.usesNepali),
          unknown: copy(ne: 'अज्ञात जीवनसाथी', en: 'Unknown spouse'),
          subtitle: spouse.marriageDateBs != null
              ? '${copy(ne: 'विवाह', en: 'Married')}: ${_marriageDate(context, spouse.marriageDateBs!)}'
              : copy(ne: 'जीवनसाथी', en: 'Spouse'),
          deceased: spouse.person?.livingStatus == LivingStatus.deceased,
          photoVersion: spouse.person?.photoVersion,
        ),
    ];
  }

  /// The recorded BS day with its AD day; the BS day alone outside the table.
  String _marriageDate(BuildContext context, String recorded) {
    final ad = BsDay.parse(recorded)?.ad;
    return ad == null
        ? context.bsText(recorded)
        : bothDates(ad, nepali: context.usesNepali);
  }

  List<Widget> _children(BuildContext context, PersonDetail p) {
    final copy = context.launchText;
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
    // The reader's own row says so, whatever they are to this person.
    final relation = id == _me
        ? context.launchText(ne: 'तपाईं', en: 'You')
        : subtitle;
    return ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
        horizontalTitleGap: 16,
        leading: PersonAvatar(
            api: _api,
            personId: id,
            photoVersion: photoVersion,
            name: shown,
            size: 56,
            deceased: deceased,
            decorative: true),
        title: Text(shown, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(relation, style: Theme.of(context).textTheme.bodySmall),
        trailing: const RowArrow(),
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
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.bodySmall),
            Text(value, style: theme.titleMedium),
          ],
        ),
      ),
    );
  }
}
