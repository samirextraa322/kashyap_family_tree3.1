import 'dart:async';
import 'package:flutter/material.dart';
import '../../localization/birth_date_words.dart';
import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/bs_calendar.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/newcomer.dart';
import '../../theme/app_theme.dart';
import '../../widgets/family_date_picker.dart';
import '../../widgets/gender_choice.dart';
import '../../widgets/person_avatar.dart';
import '../link_request_create_screen.dart';
import '../../widgets/look/app_icon.dart';

/// "I could not find myself": name one relative, or the parents, check your own
/// name and birth date, and somebody who can answer gets it. Pops true once sent.
class AskToBeAddedScreen extends StatefulWidget {
  const AskToBeAddedScreen(
      {super.key,
      required this.api,
      this.waiting,
      this.relativeName = '',
      this.isParent = false});

  /// A name already searched for, so it is not typed twice.
  final String relativeName;

  /// It was looked for as a parent: the reader may say which one.
  final bool isParent;

  final GenealogyApiService api;

  /// The request already waiting, when it is being changed.
  final WaitingItem? waiting;

  @override
  State<AskToBeAddedScreen> createState() => _AskToBeAddedScreenState();
}

class _AskToBeAddedScreenState extends State<AskToBeAddedScreen> {
  static const _draftKey = '/draft/ask-to-join';
  final _name = TextEditingController();
  final _father = TextEditingController();
  final _mother = TextEditingController();
  final _query = TextEditingController();
  late final int _session;
  Timer? _debounce;
  List<PersonSummary> _results = [];
  String? _relativeId, _relativeName;

  /// The chosen relative has the app, so they can be asked themself.
  bool _relativeUsesApp = false;
  Map<String, dynamic>? _profile;
  String _birth = '', _calendar = 'AD';
  String? _gender;
  String? _error;
  bool _busy = false, _searched = false, _keepDraft = false;

  /// Told to the admin, who then looks for their own record first.
  late bool _usedBefore = widget.waiting?.usedBefore ?? false;
  int _serial = 0;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _father.text = widget.waiting?.fatherName ?? '';
    _mother.text = widget.waiting?.motherName ?? '';
    _relativeId = widget.waiting?.relativePersonId;
    _load();
  }

  Future<void> _load() async {
    final saved = await widget.api.lastSeen.get(_draftKey);
    if (!_current) return;
    final draft = saved?.value;
    if (draft is Map) {
      setState(() {
        if (_father.text.isEmpty) _father.text = '${draft['father'] ?? ''}';
        if (_mother.text.isEmpty) _mother.text = '${draft['mother'] ?? ''}';
        _relativeId ??= draft['relativeId'] as String?;
        _relativeName = draft['relativeName'] as String?;
        _relativeUsesApp = draft['usesApp'] == true;
        _usedBefore = _usedBefore || draft['usedBefore'] == true;
      });
    }
    _relativeName ??= widget.waiting?.names.values.firstOrNull;
    _keepDraft = true;
    if (widget.relativeName.isNotEmpty && _relativeId == null) {
      _query.text = widget.relativeName;
      _typed(widget.relativeName);
    }
    _father.addListener(_store);
    _mother.addListener(_store);
    await _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await widget.api.getMyProfile();
      final personal = profile['personalProfile'];
      if (!_current || personal is! Map) return;
      final birth = personal['birthDate'];
      setState(() {
        _profile = Map<String, dynamic>.from(personal);
        // A name typed while the profile was not there yet stays.
        if (_name.text.isEmpty) _name.text = '${personal['fullName'] ?? ''}';
        _gender ??= personal['gender'] as String?;
        if (birth is Map) {
          _birth = '${birth['value'] ?? ''}';
          _calendar = birth['calendar'] == 'BS' ? 'BS' : 'AD';
        }
        if (_father.text.isEmpty) {
          _father.text = '${personal['fatherName'] ?? ''}';
        }
        if (_mother.text.isEmpty) {
          _mother.text = '${personal['motherName'] ?? ''}';
        }
        _error = null;
      });
    } catch (error) {
      if (_current) {
        setState(() =>
            _error = friendlyError(error, nepali: context.usesNepali));
      }
    }
  }

  void _store() {
    if (!_keepDraft || !_current) return;
    widget.api.lastSeen.put(_draftKey, {
      'father': _father.text,
      'mother': _mother.text,
      'relativeId': _relativeId,
      'relativeName': _relativeName,
      'usesApp': _relativeUsesApp,
      'usedBefore': _usedBefore,
    });
  }

  void _typed(String value) {
    _debounce?.cancel();
    _serial++;
    if (value.trim().characters.length < 2) {
      setState(() {
        _results = [];
        _searched = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final serial = _serial;
      try {
        // The same search a newcomer has everywhere else; nothing more.
        final found = await widget.api.searchPersons(query: value.trim());
        if (!_current || serial != _serial) return;
        setState(() {
          _results = found.where((p) => !p.isArchived).take(8).toList();
          _searched = true;
        });
      } catch (error) {
        if (_current && serial == _serial) {
          setState(() =>
              _error = friendlyError(error, nepali: context.usesNepali));
        }
      }
    });
  }

  void _choose(PersonSummary person) {
    setState(() {
      _relativeId = person.id;
      _relativeName = person.displayName(context.usesNepali);
      _relativeUsesApp = person.isClaimed &&
          person.livingStatus == LivingStatus.living &&
          !person.isMinorProtected;
      _results = [];
      _searched = false;
      _query.clear();
      _error = null;
    });
    _store();
  }

  void _drop() {
    setState(() {
      _relativeId = null;
      _relativeName = null;
      _relativeUsesApp = false;
    });
    _store();
  }

  Future<void> _pickBirth() async {
    final picked = await showFamilyDatePicker(context,
        initial: _calendar == 'BS'
            ? BsDay.parse(_birth)?.ad
            : DateTime.tryParse('${_birth}T00:00:00Z'),
        first: DateTime.utc(1900),
        last: DateTime.now().toUtc(),
        startInBs: _calendar == 'BS',
        startWithYear: true,
        title: context.launchText(
            ne: 'जन्ममिति छान्नुहोस्', en: 'Choose birth date'));
    if (!_current || picked == null) return;
    final bs = picked.bs ?? BsDay.fromAd(picked.ad);
    setState(() {
      if (_calendar == 'BS' && bs != null) {
        _birth = bs.iso;
      } else {
        _calendar = 'AD';
        _birth = picked.ad.toIso8601String().substring(0, 10);
      }
    });
  }

  /// Saves the own name and birth date first, when they were corrected here.
  Future<void> _saveOwn() async {
    final old = _profile!;
    final birth = old['birthDate'] is Map ? old['birthDate'] as Map : const {};
    final name = _name.text.trim();
    if (name == old['fullName'] &&
        _birth == birth['value'] &&
        _calendar == birth['calendar'] &&
        _gender == old['gender']) {
      return;
    }
    await widget.api.completePersonalProfile(
        fullName: name,
        nameLanguage: RegExp(r'[\u0904-\u0939]').hasMatch(name) ? 'ne' : 'en',
        calendar: _calendar,
        birthDate: _birth,
        fatherName: '${old['fatherName'] ?? ''}',
        motherName: '${old['motherName'] ?? ''}',
        gender: _gender);
  }

  Future<void> _send() async {
    if (!_current || _busy || _profile == null) return;
    final copy = context.launchText;
    final father = _father.text.trim(), mother = _mother.text.trim();
    if (_name.text.trim().isEmpty) {
      setState(() => _error =
          copy(ne: 'आफ्नो नाम लेख्नुहोस्।', en: 'Write your name.'));
      return;
    }
    if (_relativeId == null && father.isEmpty && mother.isEmpty) {
      setState(() => _error = copy(
          ne: 'एक जना आफन्त रोज्नुहोस्, वा बुबा र आमाको नाम लेख्नुहोस्।',
          en: 'Choose one relative, or write your father’s and mother’s names.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _saveOwn();
      await widget.api.askToBeAdded(
          relativePersonId: _relativeId,
          fatherName: father,
          motherName: mother,
          usedBefore: _usedBefore);
      await _done();
    } catch (error) {
      if (!mounted || !_current) return;
      final code = error is ApiRequestException ? error.errorCode : null;
      setState(() {
        _busy = false;
        _error = switch (code) {
          'ALREADY_WAITING' => context.launchText(
              ne: 'तपाईंको एउटा अनुरोध पहिले नै पर्खाइमा छ। पहिले त्यसलाई फिर्ता लिनुहोस्।',
              en: 'You already have a request waiting. Take it back first.'),
          'ASK_LIMIT' => context.launchText(
              ne: 'आज धेरै पटक पठाइसक्नुभयो। भोलि फेरि पठाउनुहोस्।',
              en: 'You have sent this many times today. Try again tomorrow.'),
          _ => friendlyError(error, nepali: context.usesNepali),
        };
      });
    }
  }

  Future<void> _done() async {
    _keepDraft = false;
    await widget.api.lastSeen.remove(_draftKey);
    if (!mounted || !_current) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(context.launchText(
            ne: 'तपाईंको अनुरोध पठाइयो।', en: 'Your request was sent.'))));
    Navigator.pop(context, true);
  }

  Future<void> _askThem() async {
    final session = _session;
    final status = await Navigator.push<String>(
        context,
        MaterialPageRoute<String>(
            builder: (_) => LinkRequestCreateScreen(
                api: widget.api,
                ownPersonId: null,
                query: _relativeName ?? '')));
    if (status != null && mounted && widget.api.pushSessionGeneration == session) {
      await _done();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _father.dispose();
    _mother.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final nepali = context.usesNepali;
    final bs = _calendar == 'BS';
    Widget heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Semantics(
            header: true,
            child: Text(text, style: theme.textTheme.titleLarge)));
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'थपिदिन अनुरोध', en: 'Ask to be added'))),
        body: SafeArea(
            child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                children: [
              Text(
                  copy(
                      ne: 'तपाईं वंशावलीमा भेटिनुभएन भने यहाँबाट भन्नुहोस्। परिवारको व्यवस्थापकले हेरेर तपाईंलाई सही ठाउँमा थप्नेछन्।',
                      en: 'If you are not in the family tree yet, say so here. The family admin looks and adds you in the right place.'),
                  style: theme.textTheme.bodyLarge),
              heading(copy(
                  ne: 'वंशावलीमा भएका एक जना आफन्त',
                  en: 'One relative who is in the tree')),
              if (_relativeId != null) ...[
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AppIcon(AppGlyph.done,
                        color: context.colors.green),
                    title: Text(_relativeName ??
                        copy(ne: 'रोजिएको आफन्त', en: 'The relative you chose')),
                    trailing: IconButton(
                        key: const Key('ask-relative-drop'),
                        tooltip: copy(ne: 'हटाउनुहोस्', en: 'Remove'),
                        onPressed: _busy ? null : _drop,
                        icon: const AppIcon(AppGlyph.close))),
                if (_relativeUsesApp && widget.waiting == null) ...[
                  Text(
                      copy(
                          ne: 'उहाँ एप चलाउनुहुन्छ। तपाईंको आमा वा बुबा हुनुहुन्छ भने सिधै उहाँलाई सोध्नुहोस्।',
                          en: 'They use the app. If they are your mother or father, ask them yourself.'),
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 8),
                  OutlinedButton(
                      key: const Key('ask-them'),
                      onPressed: _busy ? null : _askThem,
                      child: Text(copy(ne: 'उहाँलाई सोध्नुहोस्', en: 'Ask them'))),
                ],
              ] else ...[
                TextField(
                    key: const Key('ask-search'),
                    controller: _query,
                    onChanged: _typed,
                    decoration: InputDecoration(
                        labelText: copy(
                            ne: 'आफन्तको नाम', en: 'Their name'))),
                for (final person in _results)
                  ListTile(
                      key: Key('ask-person-${person.id}'),
                      contentPadding: EdgeInsets.zero,
                      leading: PersonAvatar(
                          api: widget.api,
                          personId: person.id,
                          photoVersion: person.photoVersion,
                          name: person.displayName(nepali),
                          size: 44,
                          deceased:
                              person.livingStatus == LivingStatus.deceased),
                      title: Text(person.displayName(nepali)),
                      onTap: () => _choose(person)),
                if (_searched && _results.isEmpty)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(copy(
                          ne: 'भेटिएन। तल बुबा र आमाको नाम लेख्नुहोस्।',
                          en: 'Not found. Write your father’s and mother’s names below.'))),
              ],
              heading(copy(ne: 'बुबा र आमा', en: 'Father and mother')),
              if (widget.isParent && widget.relativeName.isNotEmpty) ...[
                Text(
                    copy(
                        ne: '“${widget.relativeName}” तपाईंको बुबा कि आमा?',
                        en: 'Is “${widget.relativeName}” your father or your mother?'),
                    style: theme.textTheme.bodyLarge),
                Wrap(spacing: 8, children: [
                  ActionChip(
                      key: const Key('ask-carried-father'),
                      label: Text(copy(ne: 'बुबा', en: 'Father')),
                      onPressed: () => _father.text = widget.relativeName),
                  ActionChip(
                      key: const Key('ask-carried-mother'),
                      label: Text(copy(ne: 'आमा', en: 'Mother')),
                      onPressed: () => _mother.text = widget.relativeName),
                ]),
                const SizedBox(height: 8),
              ],
              TextField(
                  key: const Key('ask-father'),
                  controller: _father,
                  maxLength: 100,
                  decoration: InputDecoration(
                      counterText: '',
                      labelText:
                          copy(ne: 'बुबाको नाम', en: 'Father’s name'))),
              const SizedBox(height: 12),
              TextField(
                  key: const Key('ask-mother'),
                  controller: _mother,
                  maxLength: 100,
                  decoration: InputDecoration(
                      counterText: '',
                      labelText:
                          copy(ne: 'आमाको नाम', en: 'Mother’s name'))),
              heading(copy(
                  ne: 'आफ्नो विवरण जाँच्नुहोस्', en: 'Check your own details')),
              TextField(
                  key: const Key('ask-name'),
                  controller: _name,
                  maxLength: 100,
                  decoration: InputDecoration(
                      counterText: '',
                      labelText: copy(ne: 'तपाईंको नाम', en: 'Your name'))),
              const SizedBox(height: 12),
              GenderChoice(
                  value: _gender,
                  onChanged: _busy || _profile == null
                      ? null
                      : (value) => setState(() => _gender = value)),
              const SizedBox(height: 12),
              OutlinedButton(
                  key: const Key('ask-birth'),
                  onPressed: _busy || _profile == null ? null : _pickBirth,
                  child: Text(
                      '${copy(ne: 'जन्ममिति', en: 'Birth date')}: '
                      '${birthDateWords(context, bs: bs ? _birth : null, ad: bs ? null : _birth) ?? ''}',
                      textAlign: TextAlign.center)),
              const SizedBox(height: 12),
              CheckboxListTile(
                  key: const Key('ask-used-before'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _usedBefore,
                  onChanged: _busy
                      ? null
                      : (value) {
                          setState(() => _usedBefore = value ?? false);
                          _store();
                        },
                  title: Text(copy(
                      ne: 'पहिले अर्को नम्बर वा इमेलबाट एप चलाएको थिएँ',
                      en: 'I used the app before, with another number or e-mail'))),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            style: TextStyle(
                                color: theme.colorScheme.error)))),
              if (_profile == null && _error != null)
                TextButton(style: context.redWords, 
                    onPressed: _loadProfile,
                    child: Text(copy(
                        ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
              const SizedBox(height: 16),
              FilledButton(
                  key: const Key('ask-send'),
                  onPressed: _busy || _profile == null ? null : _send,
                  child: Text(_busy
                      ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                      : copy(
                          ne: 'व्यवस्थापकलाई पठाउनुहोस्',
                          en: 'Send to the family admin'))),
            ])));
  }
}
