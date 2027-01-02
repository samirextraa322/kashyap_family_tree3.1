import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/event_names.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/person_avatar.dart';
import '../widgets/person_finder.dart';
import 'calendar_event_form_widgets.dart';
import 'calendar_session_guard.dart';
import '../widgets/look/app_icon.dart';

/// What the organizer had picked, so "Change" opens where they left it.
class AudienceChoice {
  const AudienceChoice(
      {required this.type,
      this.people = const [],
      this.branch,
      this.generation = '',
      this.ancestor});

  final String type, generation;
  final List<PersonSummary> people;
  final String? branch;
  final PersonSummary? ancestor;
}

/// Who should come? The organizer chooses a group or names people, sees exactly
/// who is invited, and only then uses that list for the event.
class CalendarAudiencePicker extends StatefulWidget {
  const CalendarAudiencePicker(
      {super.key,
      required this.api,
      this.familyId,
      this.initial,
      this.startWithPeople = false,
      this.editingGuests = false});

  final GenealogyApiService api;
  final String? familyId;
  final AudienceChoice? initial;

  /// Opened by "Choose people": that choice is marked already.
  final bool startWithPeople;

  /// The guests of an event that exists: people only, and the result is the
  /// chosen list of person ids.
  final bool editingGuests;

  @override
  State<CalendarAudiencePicker> createState() => _CalendarAudiencePickerState();
}

class _CalendarAudiencePickerState extends State<CalendarAudiencePicker>
    with CalendarSessionGuard<CalendarAudiencePicker> {
  static const _maxPeople = 200;

  final _generation = TextEditingController();
  final _scroll = ScrollController();
  final Map<String, PersonSummary> _people = {};
  String _type = 'DEFAULT';
  bool _moreOpen = false;
  String? _branch;
  PersonSummary? _ancestor;
  List<Map<String, dynamic>> _branches = [];
  Map<String, dynamic>? _preview;
  String? _errorKey, _errorText;
  bool _busy = false;
  int _epoch = 0;

  @override
  GenealogyApiService get calendarApi => widget.api;

  FamilyOperation? _familyOp;

  Future<T> _inFamily<T>(Future<T> Function() work) {
    final op = _familyOp;
    return op == null ? work() : op.run(work);
  }

  @override
  void initState() {
    super.initState();
    final fid = widget.familyId;
    if (fid != null && widget.api.familyPlaces.contains(fid)) {
      _familyOp = widget.api.captureFamilyFor(fid);
    }
    final choice = widget.initial;
    if (choice == null) {
      if (widget.startWithPeople) _type = 'PEOPLE';
      return;
    }
    _type = choice.type;
    _moreOpen = const {'BRANCH', 'GENERATION', 'DESCENDANTS'}.contains(_type);
    for (final person in choice.people) {
      _people[person.id] = person;
    }
    _branch = choice.branch;
    _generation.text = choice.generation;
    _ancestor = choice.ancestor;
    if (_type == 'BRANCH' || _type == 'GENERATION') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadBranches());
    }
  }

  @override
  void clearCalendarSession() {
    _epoch++;
    _generation.clear();
    _people.clear();
    _branch = null;
    _ancestor = null;
    _branches = [];
    _preview = null;
    _busy = false;
    _errorKey = 'sessionChanged';
  }

  @override
  void dispose() {
    _epoch++;
    _generation.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' =>
        calendarSessionChangedMessage(nepali: context.usesNepali),
      'chooseBranch' => copy(ne: 'शाखा छान्नुहोस्।', en: 'Choose a branch.'),
      'chooseGeneration' => copy(
          ne: 'शाखा र पुस्ता (१–१००) छान्नुहोस्।',
          en: 'Choose a branch and a generation from 1 to 100.'),
      'chooseAncestor' =>
        copy(ne: 'पूर्वज छान्नुहोस्।', en: 'Choose an ancestor.'),
      'choosePeople' => copy(
          ne: 'कम्तीमा एक जना छान्नुहोस्।', en: 'Choose at least one person.'),
      'notAllowed' => _type == 'PEOPLE'
          ? copy(
              ne: 'छानिएकामध्ये कसैलाई बोलाउन मिल्दैन। उहाँको विवरण निजी हुन सक्छ। कसैलाई हटाएर फेरि हेर्नुहोस्।',
              en: 'Someone you chose cannot be invited. Their details may be private. Remove them and check again.')
          : copy(
              ne: 'यो समूह बोलाउन तपाईंको खाता परिवारको अभिलेखसँग जोडिएको हुनुपर्छ।',
              en: 'To invite this group, your account must be connected to that part of the family.'),
      'notLinked' => copy(
          ne: 'पहिले वंशावलीमा आफूलाई जोड्नुहोस्। होममा गएर "परिवार खोज्नुहोस्" थिच्नुहोस्। त्यसपछि आफन्त बोलाउन मिल्छ।',
          en: 'First add yourself to the family tree: go to Home and tap “Find my family”. Then you can invite relatives.'),
      'previewExpired' => copy(
          ne: 'धेरै समय बित्यो। सूची फेरि हेर्नुहोस्।',
          en: 'That took a while. Please check the list again.'),
      _ => _errorText,
    };
  }

  /// Any change makes the shown guest list out of date.
  void _change(VoidCallback change) {
    if (!checkCalendarSession()) return;
    _epoch++;
    setState(() {
      change();
      _preview = null;
      _errorKey = null;
      _errorText = null;
      _busy = false;
    });
  }

  void _choose(String type) {
    _change(() => _type = type);
    if ((type == 'BRANCH' || type == 'GENERATION') && _branches.isEmpty) {
      _loadBranches();
    }
  }

  Future<void> _run(Future<void> Function(int epoch) action) async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _errorKey = null;
      _errorText = null;
    });
    try {
      await action(epoch);
    } catch (error) {
      if (!mounted || epoch != _epoch || !checkCalendarSession()) return;
      setState(() {
        if (error is ApiRequestException &&
            error.errorCode == 'ORGANIZER_NOT_LINKED') {
          _errorKey = 'notLinked';
        } else if (failureStatus(error) == 403) {
          _errorKey = 'notAllowed';
        } else {
          _errorText = friendlyError(error, nepali: context.usesNepali);
        }
      });
    } finally {
      if (mounted && epoch == _epoch && checkCalendarSession()) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _loadBranches() => _run((epoch) async {
        final result =
            await _inFamily(() => widget.api.requestJson('/genealogy/branches'));
        if (epoch != _epoch || !checkCalendarSession()) return;
        setState(() => _branches = [
              for (final branch in result as List)
                Map<String, dynamic>.from(branch as Map),
            ]);
      });

  Map<String, dynamic>? _selection() {
    switch (_type) {
      case 'DEFAULT':
        return {'type': 'DEFAULT'};
      case 'PEOPLE':
        if (_people.isNotEmpty) {
          return {'type': 'PEOPLE', 'personIds': _people.keys.toList()};
        }
        _errorKey = 'choosePeople';
      case 'DESCENDANTS':
        final ancestor = _ancestor;
        if (ancestor != null) {
          return {'type': 'DESCENDANTS', 'ancestorPersonId': ancestor.id};
        }
        _errorKey = 'chooseAncestor';
      case 'GENERATION':
        final generation = int.tryParse(_generation.text.trim());
        if (_branch != null &&
            generation != null &&
            generation >= 1 &&
            generation <= 100) {
          return {
            'type': 'GENERATION',
            'branchId': _branch,
            'generation': generation
          };
        }
        _errorKey = 'chooseGeneration';
      default:
        if (_branch != null) return {'type': 'BRANCH', 'branchId': _branch};
        _errorKey = 'chooseBranch';
    }
    return null;
  }

  Future<void> _resolve() async {
    if (!checkCalendarSession()) return;
    final selection = _selection();
    if (selection == null) {
      setState(() => _errorText = null);
      return;
    }
    FocusScope.of(context).unfocus();
    await _run((epoch) async {
      final result = await _inFamily(() => widget.api.requestJson('/calendar/events/preview',
          method: 'POST',
          data: {
            'audienceScope': 'INVITED_ONLY',
            'audienceSelection': selection,
          }));
      if (epoch != _epoch || !checkCalendarSession()) return;
      setState(() => _preview = Map<String, dynamic>.from(result as Map));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });
    });
  }

  void _use() {
    final preview = _preview;
    if (!checkCalendarSession() || preview == null) return;
    final expires = DateTime.tryParse(preview['expiresAt'] as String);
    if (expires == null || !expires.isAfter(DateTime.now())) {
      setState(() {
        _preview = null;
        _errorKey = 'previewExpired';
        _errorText = null;
      });
      return;
    }
    Navigator.pop(context, {
      'audienceSelection': preview['selection'],
      'audiencePreviewId': preview['previewId'],
      'expiresAt': preview['expiresAt'],
      'recipientCount': preview['recipientCount'],
      'unclaimedPersonCount': _withoutApp,
      'recipients': preview['recipients'],
      'choice': AudienceChoice(
          type: _type,
          people: _people.values.toList(),
          branch: _branch,
          generation: _generation.text,
          ancestor: _ancestor),
    });
  }

  int get _withApp => (_preview?['recipientCount'] as num?)?.toInt() ?? 0;
  int get _withoutApp =>
      (_preview?['unclaimedPersonCount'] as num?)?.toInt() ?? 0;

  Widget _option(String type, String title, String subtitle) =>
      CalendarAudienceOption(
        key: ValueKey('audience-$type'),
        title: title,
        subtitle: subtitle,
        selected: _type == type,
        onTap: _busy ? null : () => _choose(type),
      );

  Widget _peopleFields(BuildContext context) {
    final copy = context.launchText;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final person in _people.values)
          InputChip(
            label: Text(person.displayName(context.usesNepali)),
            deleteButtonTooltipMessage: copy(ne: 'हटाउनुहोस्', en: 'Remove'),
            onDeleted:
                _busy ? null : () => _change(() => _people.remove(person.id)),
          ),
      ]),
      SizedBox(height: _people.isEmpty ? 0 : 12),
      PersonFinder(
        api: widget.api,
        enabled: !_busy,
        label: copy(ne: 'नामबाट आफन्त खोज्नुहोस्', en: 'Find relatives by name'),
        onTap: (person) => _change(() {
          if (_people.remove(person.id) == null &&
              _people.length < _maxPeople) {
            _people[person.id] = person;
          }
        }),
        trailing: (person) => _people.containsKey(person.id)
            ? const AppIcon(AppGlyph.done)
            : const AppIcon(AppGlyph.addCircle),
      ),
    ]);
  }

  Widget _ancestorFields(BuildContext context) => PersonFinder(
        api: widget.api,
        enabled: !_busy,
        label: context.launchText(
            ne: 'पूर्वजको नाम खोज्नुहोस्', en: 'Find the ancestor by name'),
        onTap: (person) => _change(() => _ancestor = person),
        trailing: (person) => _ancestor?.id == person.id
            ? const AppIcon(AppGlyph.done)
            : const AppIcon(AppGlyph.ring),
      );

  Widget _branchFields(BuildContext context) {
    final copy = context.launchText;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final branch in _branches)
          ChoiceChip(
            label: Text(
                '${branch[context.usesNepali ? 'nameNepali' : 'nameEnglish'] ?? branch['nameEnglish'] ?? branch['nameNepali']}'),
            selected: _branch == branch['id'],
            onSelected: _busy
                ? null
                : (_) => _change(() => _branch = branch['id'] as String),
          ),
      ]),
      if (_branches.isEmpty && !_busy)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(style: context.redWords, 
              onPressed: _loadBranches,
              child: Text(copy(ne: 'शाखाहरू देखाउनुहोस्', en: 'Show branches'))),
        ),
      if (_type == 'GENERATION') ...[
        const SizedBox(height: 12),
        TextField(
          key: const Key('audience-generation'),
          controller: _generation,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
              labelText: copy(ne: 'कुन पुस्ता?', en: 'Which generation?')),
          onChanged: (_) => _change(() {}),
        ),
      ],
    ]);
  }

  Widget _guestList(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    final guests = _preview!['recipients'] as List;
    final withApp = localDigits('$_withApp', nepali: nepali);
    final withoutApp = localDigits('$_withoutApp', nepali: nepali);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 20),
      Text(
          _withApp == 0
              ? copy(
                  ne: 'यहाँ एप चलाउने कोही छैनन्',
                  en: 'Nobody here uses the app yet')
              : copy(
                  ne: '$withApp जनाले एपमा निम्तो पाउनेछन्',
                  en: _withApp == 1
                      ? '1 person will be invited in the app'
                      : '$withApp people will be invited in the app'),
          style: theme.textTheme.titleMedium),
      if (_withoutApp > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(copy(
              ne: '$withoutApp जना आफन्तसँग एप छैन। कार्यक्रम बनाएपछि WhatsApp मा कार्ड पठाउनुहोस्। एप चलाउन थालेपछि उहाँहरूले पनि यो देख्नुहुन्छ।',
              en: _withoutApp == 1
                  ? '1 relative does not have the app. Send them the card on WhatsApp after you create the event. They will see it here once they join.'
                  : '$withoutApp relatives do not have the app. Send them the card on WhatsApp after you create the event. They will see it here once they join.')),
        ),
      const SizedBox(height: 8),
      for (final guest in guests.cast<Map>())
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: PersonAvatar(
            api: widget.api,
            personId: guest['personId'] as String? ?? '',
            name: personNameIn(guest, nepali, guest['name']) ?? '',
            photoVersion: _people[guest['personId']]?.photoVersion,
            size: 40,
          ),
          title: Text(personNameIn(guest, nepali, guest['name']) ?? ''),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final nepali = context.usesNepali;
    final copy = context.launchText;
    final error = _errorMessage(context);
    if (!calendarSessionCurrent) {
      return Scaffold(
        appBar: AppBar(),
        body:
            Center(child: Text(calendarSessionChangedMessage(nepali: nepali))),
      );
    }
    final fields = switch (_type) {
      'PEOPLE' => _peopleFields(context),
      'DESCENDANTS' => _ancestorFields(context),
      'BRANCH' || 'GENERATION' => _branchFields(context),
      _ => null,
    };
    final total = _withApp + _withoutApp;
    if (widget.editingGuests) {
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'पाहुनाहरू', en: 'Guests'))),
        body: SafeArea(
          child: Column(children: [
            Expanded(
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    children: [_peopleFields(context)])),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('guests-save'),
                  onPressed: () {
                    if (!checkCalendarSession()) return;
                    Navigator.pop(context, {'personIds': _people.keys.toList()});
                  },
                  child: Text(copy(ne: 'राख्नुहोस्', en: 'Save')),
                ),
              ),
            ),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
          title: Text(copy(ne: 'कसलाई बोलाउने?', en: 'Who should come?'))),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                _option(
                    'DEFAULT',
                    copy(
                        ne: 'नजिक र टाढाका नातेदार',
                        en: 'Close and extended family'),
                    copy(
                        ne: 'बुबाआमा, हजुरबा-हजुरआमा, काका, मामा, दाजुभाइ-दिदीबहिनी र उहाँहरूका जीवनसाथी',
                        en: 'Parents, grandparents, uncles, aunts, cousins and their husbands and wives')),
                _option(
                    'PEOPLE',
                    copy(ne: 'मानिस आफैँ छान्छु', en: 'Choose people'),
                    copy(
                        ne: 'नामबाट खोजेर एक-एक जना छान्नुहोस्',
                        en: 'Search by name and pick them one by one')),
                if (_moreOpen) ...[
                  _option(
                      'BRANCH',
                      copy(ne: 'पूरै शाखा', en: 'A whole branch'),
                      copy(
                          ne: 'एउटा शाखाका सबै',
                          en: 'Everyone in one branch')),
                  _option(
                      'GENERATION',
                      copy(ne: 'एउटै पुस्ता', en: 'One generation'),
                      copy(
                          ne: 'शाखाको एउटा पुस्ता मात्र',
                          en: 'One generation of a branch')),
                  _option(
                      'DESCENDANTS',
                      copy(ne: 'एक पूर्वजका सन्तान', en: 'One ancestor’s family'),
                      copy(
                          ne: 'छानिएको पूर्वजका सबै सन्तान',
                          en: 'All descendants of someone you choose')),
                ] else
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(style: context.redWords, 
                      key: const Key('audience-more'),
                      onPressed: () => setState(() => _moreOpen = true),
                      icon: const AppIcon(AppGlyph.expand),
                      label: Text(copy(
                          ne: 'शाखा, पुस्ता वा पूर्वजबाट',
                          en: 'By branch, generation or ancestor')),
                    ),
                  ),
                if (fields != null) ...[const SizedBox(height: 12), fields],
                if (_preview != null) _guestList(context),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(error,
                            key: const Key('audience-error'),
                            style: TextStyle(color: context.colors.accent)),
                      ),
                    ),
                  if (_preview == null)
                    FilledButton(
                      key: const Key('audience-check'),
                      onPressed: _busy ? null : _resolve,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(copy(
                              ne: 'को-को पर्छन् हेर्नुहोस्',
                              en: 'See who is invited')),
                    )
                  else
                    FilledButton(
                      key: const Key('audience-use'),
                      onPressed: total == 0 ? null : _use,
                      child: Text(total == 0
                          ? copy(ne: 'कोही भेटिएन', en: 'Nobody to invite')
                          : copy(
                              ne: 'उहाँहरूलाई बोलाउनुहोस्',
                              en: 'Invite them')),
                    ),
                ]),
          ),
        ]),
      ),
    );
  }
}
