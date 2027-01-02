import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/relation_to_me.dart';
import '../theme/app_theme.dart';
import '../widgets/no_family_yet.dart';
import '../widgets/family_code.dart';
import '../widgets/heritage.dart';
import '../widgets/person_avatar.dart';
import '../widgets/add_relative.dart';
import 'link_requests_screen.dart';
import 'start/ask_to_be_added_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

/// Proposes a parent-child relationship. Pops with the resulting status, or
/// `unconfirmed` when the request exists but the sender's side is not recorded.
class LinkRequestCreateScreen extends StatefulWidget {
  const LinkRequestCreateScreen(
      {super.key,
      required this.api,
      required this.ownPersonId,
      this.childFirst = false,
      this.spouseFirst = false,
      this.codeAccepted = false,
      this.query = ''});
  final GenealogyApiService api;

  /// Null for an account that is not yet in the tree; the server then lets it
  /// ask for a parent, and with invitations on for a spouse, brother or sister.
  final String? ownPersonId;

  /// Open with "My child" already chosen. Ignored outside the tree.
  final bool childFirst;

  /// Start on "my spouse", for somebody who is not in the tree yet.
  final bool spouseFirst;

  /// A family code was just used: say so above the search.
  final bool codeAccepted;

  /// A name to look for at once.
  final String query;
  @override
  State<LinkRequestCreateScreen> createState() =>
      _LinkRequestCreateScreenState();
}

class _LinkRequestCreateScreenState extends State<LinkRequestCreateScreen> {
  final _query = TextEditingController();
  late final int _session;
  List<PersonSummary> _results = [];
  PersonSummary? _selected;
  String _relation = 'PARENT_OF_ME';
  String _role = 'BIOLOGICAL';
  String? _searchMessage;
  String? _error;
  String? _key;
  String? _keyFor;
  bool _searching = false;
  bool _busy = false;
  int _searchSerial = 0;
  Timer? _debounce;
  bool _nobody = false;
  bool _codesOn = false;
  bool _moreRelations = false;
  // Birth or adoptive is asked only of somebody who opens "More".
  bool _showRole = false;
  late bool _codeAccepted;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  /// A newcomer who has used no family code finds no relatives yet.
  bool _needsCode = false;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    if (widget.ownPersonId == null && !widget.codeAccepted) {
      needsFamilyCode(widget.api).then((needs) {
        if (_current) setState(() => _needsCode = needs);
      });
    }
    widget.api.sessionChanges.addListener(_changed);
    if (widget.childFirst && widget.ownPersonId != null) {
      _relation = 'CHILD_OF_ME';
    } else if (widget.spouseFirst && widget.ownPersonId == null) {
      _relation = 'SPOUSE_OF_ME';
    }
    _codeAccepted = widget.codeAccepted;
    widget.api.capabilities().then((capabilities) {
      if (_current) {
        setState(() {
          _codesOn = capabilities.familyCodes;
          _moreRelations =
              capabilities.relativeInvites && widget.ownPersonId == null;
        });
      }
    });
    if (widget.query.trim().isNotEmpty) {
      _query.text = widget.query.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    } else {
      _restoreDraft();
    }
  }

  static const _draftKey = '/draft/link-request';

  /// What was typed and chosen stays when the app is closed before sending.
  Future<void> _restoreDraft() async {
    final saved = await widget.api.lastSeen.get(_draftKey);
    final draft = saved?.value;
    if (!_current || draft is! Map || _query.text.isNotEmpty) return;
    setState(() {
      _query.text = '${draft['query'] ?? ''}';
      if (draft['relation'] is String &&
          (widget.ownPersonId == null) != (draft['relation'] == 'CHILD_OF_ME')) {
        _relation = draft['relation'] as String;
      }
      if (draft['role'] == 'ADOPTIVE') _role = 'ADOPTIVE';
    });
    if (_query.text.trim().isNotEmpty) await _search();
  }

  void _storeDraft() {
    if (!_current) return;
    widget.api.lastSeen.put(_draftKey,
        {'query': _query.text, 'relation': _relation, 'role': _role});
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      _debounce?.cancel();
      _query.clear();
      setState(() {
        _nobody = false;
        _results = [];
        _selected = null;
        _searchMessage = null;
        _error = null;
        _key = null;
        _keyFor = null;
      });
    }
  }

  String _name(PersonSummary person) {
    final ne = person.primaryNameNepali.trim();
    final en = person.primaryNameEnglish?.trim() ?? '';
    final name = context.usesNepali
        ? (ne.isNotEmpty ? ne : en)
        : (en.isNotEmpty ? en : ne);
    return name.isNotEmpty
        ? name
        : context.launchText(ne: 'नाम उपलब्ध छैन', en: 'Name unavailable');
  }

  /// Searches by itself once typing pauses, from two letters on.
  void _typed(String value) {
    _storeDraft();
    _debounce?.cancel();
    // An answer for the earlier text is no longer wanted.
    _searchSerial++;
    final enough = value.trim().characters.length >= 2;
    setState(() {
      _searching = false;
      if (!enough) {
        _results = [];
        _selected = null;
        _searchMessage = null;
        _nobody = false;
      }
    });
    if (enough) {
      _debounce = Timer(const Duration(milliseconds: 400), _search);
    }
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final query = _query.text.trim();
    if (!_current || _busy || query.isEmpty) return;
    final serial = ++_searchSerial;
    setState(() {
      _searching = true;
      _selected = null;
      _results = [];
      _searchMessage = null;
      _nobody = false;
      _error = null;
    });
    try {
      final found = await widget.api.searchPersons(query: query);
      if (!mounted || !_current || serial != _searchSerial) return;
      final results = found
          .where((person) =>
              person.id.isNotEmpty &&
              person.id != widget.ownPersonId &&
              !person.isArchived &&
              person.livingStatus == LivingStatus.living)
          .toList();
      setState(() {
        _results = results;
        _searching = false;
        if (results.isEmpty) {
          _nobody = true;
          _searchMessage = _codesOn && !_codeAccepted
              ? context.launchText(
                  ne: 'कोही भेटिएन। एप चलाउने आफन्तसँग उहाँको पारिवारिक कोड माग्नुहोस्।',
                  en: 'Nobody found. Ask a relative who uses the app for their family code.')
              : context.launchText(
                  ne: 'कोही भेटिएन। नाम मिलाएर फेरि खोज्नुहोस्।',
                  en: 'Nobody found. Refine the name and search again.');
        }
      });
    } catch (_) {
      if (mounted && _current && serial == _searchSerial) {
        setState(() {
          _searching = false;
          _searchMessage = context.launchText(
              ne: 'खोजी गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not search. Try again.');
        });
      }
    }
  }

  String _newKey() {
    final random = Random.secure();
    return List<String>.generate(
        16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _notListed() async {
    final sent = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
            builder: (_) => AskToBeAddedScreen(
                api: widget.api,
                relativeName: _query.text.trim(),
                isParent: _relation == 'PARENT_OF_ME')));
    if (sent != true || !_current) return;
    await widget.api.lastSeen.remove(_draftKey);
    if (mounted && _current) Navigator.pop(context);
  }

  bool get _parentChild =>
      _relation == 'PARENT_OF_ME' || _relation == 'CHILD_OF_ME';

  Future<void> _send() async {
    final person = _selected;
    if (!_current || _busy || person == null) return;
    final body = <String, dynamic>{
      'targetPersonId': person.id,
      'relation': _relation,
      if (_parentChild) 'parentRole': _role,
    };
    // Same request, same key; any change is a new request.
    final identity = '${person.id}|$_relation|$_role';
    if (_keyFor != identity) {
      _keyFor = identity;
      _key = _newKey();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final request = LinkRequest.parse(await widget.api.postIdempotent(
          '/genealogy/link-requests',
          idempotencyKey: _key!,
          data: body));
      if (!_current) return;
      var status = request.status;
      // The server does not count proposing as consent, so record ours now.
      if (request.actionable && !request.viewerAccepted) {
        try {
          status = LinkRequest.parse(await widget.api.requestJson(
                  '/genealogy/link-requests/${Uri.encodeComponent(request.id)}/accept',
                  method: 'POST'))
              .status;
        } catch (_) {
          status = 'unconfirmed';
        }
      }
      await widget.api.lastSeen.remove(_draftKey);
      if (mounted && _current) Navigator.pop(context, status);
    } catch (error) {
      if (mounted && _current) {
        setState(() {
          _busy = false;
          _error = !_parentChild &&
                  error is ApiRequestException &&
                  error.errorCode == 'PARENT_NOT_LINKED'
              ? context.launchText(
                  ne: 'उहाँ अझै एपमा हुनुहुन्न। एप चलाउने अर्को आफन्तलाई रोज्नुहोस्।',
                  en: 'They are not in the app yet. Choose a relative who is.')
              : linkRequestFailure(context, error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (!_current) {
      return Scaffold(
          body: Center(
              child:
                  Text(copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'))));
    }
    final selected = _selected;
    Widget choice(String key, String label, bool picked, VoidCallback pick) =>
        ChoiceChip(
            key: Key(key),
            // A chip keeps one line; long words shrink a little instead of being cut.
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
            selected: picked,
            onSelected: _busy
                ? null
                : (_) {
                    setState(pick);
                    _storeDraft();
                  });
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'नातेदार थप्नुहोस्', en: 'Add a relative'))),
        body: SafeArea(
            child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                    children: [
              if (_codeAccepted)
                Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppIcon(AppGlyph.done,
                                  color: context.colors.green),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: Text(copy(
                                      ne: 'पारिवारिक कोड मिल्यो। अब तपाईं कोड पठाउने आफन्तको परिवार खोज्न सक्नुहुन्छ।',
                                      en: 'Family code accepted. You can now find the family of the relative who sent it.'))),
                            ]))),
              Text(
                  _needsCode
                      ? NoFamilyYet.why(context)
                      : copy(
                          ne: 'एपमा भएका आफन्तलाई खोज्नुहोस्। उहाँले पुष्टि गरेपछि सम्बन्ध जोडिन्छ।',
                          en: 'Find a relative who uses the app. You are connected once they confirm.'),
                  style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 20),
              if (_needsCode) ...[
                NoFamilyYet(
                    api: widget.api,
                    onAddMe: _notListed,
                    onCodeAccepted: () {
                      setState(() {
                        _codeAccepted = true;
                        _needsCode = false;
                      });
                      _search();
                    }),
                const SizedBox(height: 20),
              ],
              Wrap(spacing: 8, runSpacing: 4, children: [
                choice(
                    'link-relation-parent',
                    copy(ne: 'मेरा आमाबुबा', en: 'My parent'),
                    _relation == 'PARENT_OF_ME',
                    () => _relation = 'PARENT_OF_ME'),
                if (widget.ownPersonId != null)
                  choice(
                      'link-relation-child',
                      copy(ne: 'मेरो सन्तान', en: 'My child'),
                      _relation == 'CHILD_OF_ME',
                      () => _relation = 'CHILD_OF_ME'),
                // A placed member adds a spouse by their details.
                if (!_moreRelations && widget.ownPersonId != null)
                  ActionChip(
                      key: const Key('link-add-spouse'),
                      label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(copy(ne: 'मेरो जीवनसाथी', en: 'My spouse'))),
                      onPressed: _busy
                          ? null
                          : () => showAddRelative(context,
                              api: widget.api,
                              personId: widget.ownPersonId!,
                              personName: '',
                              isMe: true,
                              type: 'ADD_SPOUSE')),
                if (_moreRelations) ...[
                  choice(
                      'link-relation-spouse',
                      copy(ne: 'मेरो जीवनसाथी', en: 'My spouse'),
                      _relation == 'SPOUSE_OF_ME',
                      () => _relation = 'SPOUSE_OF_ME'),
                  choice(
                      'link-relation-sibling',
                      copy(
                          ne: 'मेरो दाजुभाइ वा दिदीबहिनी',
                          en: 'My brother or sister'),
                      _relation == 'SIBLING_OF_ME',
                      () => _relation = 'SIBLING_OF_ME'),
                ],
              ]),
              if (_relation == 'SPOUSE_OF_ME') ...[
                const SizedBox(height: 8),
                const OwnFamilyStays(),
              ],
              const SizedBox(height: 12),
              TextField(
                  key: const Key('link-search'),
                  controller: _query,
                  enabled: !_busy,
                  textInputAction: TextInputAction.search,
                  onChanged: _typed,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                      labelText: copy(
                          ne: 'नामबाट खोज्नुहोस्', en: 'Search by name'),
                      suffixIcon: IconButton(
                          key: const Key('link-search-go'),
                          tooltip: copy(ne: 'खोज्नुहोस्', en: 'Search'),
                          onPressed: _busy || _searching ? null : _search,
                          icon: const AppIcon(AppGlyph.search)))),
              if (_searching)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child: LoadingRows(count: 2)),
              if (_searchMessage != null && !(_nobody && _needsCode))
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                        liveRegion: true, child: Text(_searchMessage!))),
              // Never a dead end: the family admin can place a newcomer.
              if (_nobody && !_needsCode && widget.ownPersonId == null && !_busy)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: OutlinedButton.icon(
                        key: const Key('link-not-listed'),
                        onPressed: _notListed,
                        icon: const AppIcon(AppGlyph.addPerson),
                        label: Text(copy(
                            ne: 'म सूचीमा छैन, थपिदिनुहोस्',
                            en: 'I am not listed, add me')))),
              // A member's other relatives may be in a tree not yet joined.
              if (!_codeAccepted &&
                  !_busy &&
                  !(_nobody && _needsCode) &&
                  (_nobody || widget.ownPersonId != null))
                FamilyCodeButton(
                    api: widget.api,
                    onRedeemed: () {
                      setState(() => _codeAccepted = true);
                      _search();
                    }),
              for (final person in _results)
                ListTile(
                  key: Key('link-person-${person.id}'),
                  contentPadding: EdgeInsets.zero,
                  selected: selected?.id == person.id,
                  leading: PersonAvatar(
                      api: widget.api,
                      personId: person.id,
                      photoVersion: person.photoVersion,
                      name: _name(person),
                      size: 44,
                      deceased: person.livingStatus == LivingStatus.deceased),
                  title: Text(_name(person)),
                  subtitle: person.generation == null
                      ? null
                      : Text(copy(
                          ne: 'पुस्ता ${localDigits('${person.generation}', nepali: true)}',
                          en: 'Generation ${person.generation}')),
                  trailing: selected?.id == person.id
                      ? const AppIcon(AppGlyph.done)
                      : null,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                            _selected = person;
                            _error = null;
                          }),
                ),
              const SizedBox(height: 12),
              if (_parentChild && !_showRole)
                Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(style: context.redWords, 
                        key: const Key('link-more'),
                        onPressed: _busy
                            ? null
                            : () => setState(() => _showRole = true),
                        icon: const AppIcon(AppGlyph.expand),
                        label: Text(copy(ne: 'थप', en: 'More')))),
              if (_parentChild && _showRole) Wrap(spacing: 8, children: [
                choice(
                    'link-role-biological',
                    copy(ne: 'जन्म दिने', en: 'Biological'),
                    _role == 'BIOLOGICAL',
                    () => _role = 'BIOLOGICAL'),
                choice(
                    'link-role-adoptive',
                    copy(ne: 'दत्तक', en: 'Adoptive'),
                    _role == 'ADOPTIVE',
                    () => _role = 'ADOPTIVE'),
              ]),
              if (selected != null) ...[
                HeritageHeading(copy(ne: 'जाँच्नुहोस्', en: 'Review')),
                if (_relation == 'SPOUSE_OF_ME')
                  Text(copy(
                      ne: '${_name(selected)} तपाईंको जीवनसाथी',
                      en: '${_name(selected)} is your spouse'))
                else if (_relation == 'SIBLING_OF_ME')
                  Text(copy(
                      ne: '${_name(selected)} तपाईंको दाजुभाइ वा दिदीबहिनी',
                      en: '${_name(selected)} is your brother or sister'))
                else Text(_relation == 'PARENT_OF_ME'
                    ? copy(
                        ne: '${_name(selected)} तपाईंको ${parentWordNepali(selected.gender)}${_role == 'ADOPTIVE' ? ' (दत्तक)' : ''}',
                        en: '${_name(selected)} is your ${parentWord(selected.gender, nepali: false)?.toLowerCase() ?? 'parent'} (${_role == 'ADOPTIVE' ? 'adoptive' : 'biological'})')
                    : copy(
                        ne: '${_name(selected)} तपाईंको सन्तान${_role == 'ADOPTIVE' ? ' (दत्तक)' : ''}',
                        en: '${_name(selected)} is your child (${_role == 'ADOPTIVE' ? 'adoptive' : 'biological'})')),
              ],
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)))),
              const SizedBox(height: 16),
              FilledButton(
                  key: const Key('link-send'),
                  onPressed: _busy || selected == null ? null : _send,
                  child: Text(_busy
                      ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                      : copy(
                          ne: 'पुष्टि गरी पठाउनुहोस्',
                          en: 'Confirm and send'))),
              if (widget.ownPersonId case final own?) ...[
                const SizedBox(height: 28),
                HeritageHeading(copy(
                    ne: 'उहाँ एपमा हुनुहुन्न?', en: 'Are they not on the app?')),
                Text(copy(
                    ne: 'जीवनसाथी, दिवंगत आफन्त वा खाता नभएका व्यक्तिलाई यहाँबाट थप्नुहोस्।',
                    en: 'Add a spouse, someone who has passed away or a person without an account here.')),
                const SizedBox(height: 12),
                OutlinedButton(
                    key: const Key('link-add-other'),
                    onPressed: _busy
                        ? null
                        // The words above promise a choice, so it is asked.
                        : () => showAddRelative(context,
                            api: widget.api,
                            personId: own,
                            personName: '',
                            isMe: true,
                            usesApp: false),
                    child: Text(copy(
                        ne: 'विवरण लेखेर थप्नुहोस्', en: 'Write their details'))),
              ],
            ])));
  }
}
