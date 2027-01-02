import 'dart:async';

import 'package:flutter/material.dart';
import '../widgets/app_dialog.dart';
import '../widgets/date_typing.dart';
import '../widgets/family_choice.dart';
import '../widgets/family_date_picker.dart';
import '../localization/birth_date_words.dart';
import '../localization/launch_copy.dart';
import '../localization/record_labels.dart';
import '../models/person.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/throw_away_question.dart';
import '../widgets/waiting_person.dart';
import 'chat_screen.dart' show openDirectChatWithPerson;
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

const _correctableTypes = {
  'EDIT_PERSON',
  'RECORD_DEATH',
  'ADD_CHILD',
  'ADD_SPOUSE',
  'ADD_SPOUSE_LINK',
  'ADD_PARENT',
  'ADD_PARENT_LINK'
};
bool _spouseProposal(Object? type) =>
    type == 'ADD_SPOUSE' || type == 'ADD_SPOUSE_LINK';
bool _parentProposal(Object? type) =>
    type == 'ADD_PARENT' || type == 'ADD_PARENT_LINK';
bool _namedRelativeProposal(Object? type) =>
    type == 'ADD_CHILD' || _spouseProposal(type) || _parentProposal(type);
String _relativeKey(Object? type) => _parentProposal(type)
    ? 'parent'
    : _spouseProposal(type)
        ? 'spouse'
        : 'child';
bool _existingRelative(Map proposal, Object? type) => _parentProposal(type)
    ? proposal['parentPersonId'] != null || proposal['parentId'] != null
    : _spouseProposal(type)
        ? proposal['spousePersonId'] != null || proposal['spouseId'] != null
        : proposal['childPersonId'] != null;
String? _existingRelativeId(Map item) {
  final proposed = item['proposedChanges'];
  if (proposed is! Map || !_namedRelativeProposal(item['type'])) return null;
  final keys = _parentProposal(item['type'])
      ? const ['parentPersonId', 'parentId']
      : _spouseProposal(item['type'])
          ? const ['spousePersonId', 'spouseId']
          : const ['childPersonId'];
  for (final key in keys) {
    final value = proposed[key];
    if (value is String && value.isNotEmpty) return value;
  }
  return null;
}
bool _supportedParentShape(Map row) {
  if (!_parentProposal(row['type'])) return true;
  final proposal = row['proposedChanges'] as Map;
  return !(row['type'] == 'ADD_PARENT_LINK' && proposal['isChild'] == true) &&
      (proposal['parentType'] == null ||
          proposal['parentType'] == 'BIOLOGICAL');
}

/// Member proposals only; administration remains in the authorized portal.
class MyChangeRequestsScreen extends StatefulWidget {
  final GenealogyApiService api;
  final String? initialId;
  final DateTime Function()? now;
  const MyChangeRequestsScreen(
      {super.key, required this.api, this.initialId, this.now});
  @override
  State<MyChangeRequestsScreen> createState() => _MyChangeRequestsScreenState();
}

class _MyChangeRequestsScreenState extends State<MyChangeRequestsScreen> {
  late final int _session;
  late final String? _owner;
  final _birth = TextEditingController(),
      _occupation = TextEditingController(),
      _reason = TextEditingController(),
      _deathDate = TextEditingController(),
      _deathYear = TextEditingController(),
      _childNepali = TextEditingController(),
      _childEnglish = TextEditingController();
  final _birthDate = TextEditingController();
  String _birthCalendar = 'BS';
  String? _childGender;
  List<Map<String, dynamic>> _items = [];
  final Map<Object?, PersonSummary> _names = {};
  WaitingAdditions _waiting = WaitingAdditions.none;
  Map<String, dynamic>? _selected;
  String? _id, _errorKey, _told, _toldId;
  bool _busy = false, _expired = false;
  int _epoch = 0;
  bool _resubmitUnconfirmed = false;

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' => copy(ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed'),
      'unavailable' => copy(
          ne: 'अनुरोध उपलब्ध छैन वा अनुमति छैन।',
          en: 'Request unavailable or access denied.',
        ),
      'nameRequired' => copy(ne: 'सही नाम लेख्नुहोस्।', en: 'Write the right name.'),
      'reasonRequired' => copy(ne: 'कारण आवश्यक छ', en: 'Reason is required'),
      'parentRequired' => copy(
          ne: 'आमाबुबाको नाम र लिङ्ग आवश्यक छ',
          en: 'Parent name and gender required',
        ),
      'spouseRequired' => copy(
          ne: 'जीवनसाथीको नाम र लिङ्ग आवश्यक छ',
          en: 'Spouse name and gender required',
        ),
      'childRequired' => copy(
          ne: 'बच्चाको नाम र लिङ्ग आवश्यक छ',
          en: 'Child name and gender required',
        ),
      'birthDateInvalid' => copy(ne: 'सही जन्म मिति लेख्नुहोस्।', en: 'Write a valid birth date.'),
      'deathDateInvalid' => copy(
          ne: 'पूरा वि.सं. मिति वा वर्ष मात्र लेख्नुहोस्',
          en: 'Enter the full BS date, or only the year',
        ),
      'remindFailed' => copy(
          ne: 'पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Could not send it. Try again.',
        ),
      'withdrawFailed' => copy(
          ne: 'फिर्ता भएको पुष्टि भएन। पुनः लोड गरेर हेर्नुहोस्।',
          en: 'That may not have been withdrawn. Refresh to check.',
        ),
      'resubmitRefused' => copy(
          ne: 'पठाउन सकिएन। विवरण जाँचेर फेरि पठाउनुहोस्।',
          en: 'It was not sent. Check the details and send again.',
        ),
      'notRefreshed' => copy(
          ne: 'ताजा गर्न सकिएन। तपाईंले लेखेको यहीँ छ।',
          en: 'Could not refresh. What you wrote is still here.',
        ),
      'resubmitFailed' => copy(
          ne: 'पठाइएको पुष्टि भएन। फेरि जाँच्नुहोस्।',
          en: 'That may not have been sent. Check again.',
        ),
      _ => null,
    };
  }
  bool get _current =>
      mounted &&
      !_expired &&
      widget.api.pushSessionGeneration == _session &&
      widget.api.chatAccountId == _owner &&
      _owner != null;
  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _owner = widget.api.chatAccountId;
    _id = widget.initialId;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  void _clear() {
    _items = [];
    _waiting = WaitingAdditions.none;
    _names.clear();
    _selected = null;
    _resubmitUnconfirmed = false;
    _birth.clear();
    _occupation.clear();
    _reason.clear();
    _deathDate.clear();
    _deathYear.clear();
    _childNepali.clear();
    _childEnglish.clear();
    _birthDate.clear();
    _birthCalendar = 'BS';
    _childGender = null;
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _expired = true;
        _epoch++;
        _clear();
        _busy = false;
        _told = null;
        _toldId = null;
        _errorKey = 'sessionChanged';
      });
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _birth.dispose();
    _occupation.dispose();
    _reason.dispose();
    _deathDate.dispose();
    _deathYear.dispose();
    _childNepali.dispose();
    _childEnglish.dispose();
    _birthDate.dispose();
    super.dispose();
  }

  /// Who can say yes to what still waits. Best effort: an older server has no
  /// answer and the general words stay.
  Future<void> _loadWaiting(int epoch) async {
    try {
      final waiting = await widget.api.myWaitingAdditions();
      if (!_current || epoch != _epoch) return;
      syncRemindedFromServer(widget.api, waiting);
      setState(() => _waiting = waiting);
    } catch (_) {
      return;
    }
  }

  /// Best effort: a person the member can no longer see stays unnamed.
  Future<void> _loadNames(int epoch) async {
    final ids = {
      for (final item in [..._items, if (_selected != null) _selected!]) ...[
        if (item['targetPersonId'] case final String id) id,
        if (_existingRelativeId(item) case final String id) id,
      ],
    };
    for (final id in ids) {
      try {
        final person = await widget.api.getPerson(id);
        if (!_current || epoch != _epoch) return;
        setState(() => _names[id] = person);
      } catch (_) {
        if (!_current || epoch != _epoch) return;
      }
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _errorKey = null;
      _clear();
    });
    try {
      if (_id == null) {
        final result = await widget.api
            .requestJson('/change-requests', boundAccountId: _owner);
        if (result is! List) throw const FormatException();
        final rows = result
            .whereType<Map>()
            .where((r) => r['requesterUserId'] == _owner)
            .map((r) => Map<String, dynamic>.from(r))
            .toList();
        if (_current && epoch == _epoch) {
          setState(() => _items = rows);
          unawaited(_loadNames(epoch));
          unawaited(_loadWaiting(epoch));
        }
      } else {
        final result = await widget.api.requestJson(
            '/change-requests/${Uri.encodeComponent(_id!)}',
            boundAccountId: _owner);
        if (result is! Map ||
            result['id'] != _id ||
            result['requesterUserId'] != _owner ||
            result['proposedChanges'] is! Map ||
            result['status'] is! String) {
          throw const FormatException();
        }
        if (_current && epoch == _epoch) {
          setState(() {
            _selected = Map<String, dynamic>.from(result);
            _birth.text =
                result['proposedChanges']['birthPlace']?.toString() ?? '';
            _occupation.text =
                result['proposedChanges']['occupation']?.toString() ?? '';
            final proposal = result['proposedChanges'] as Map;
            _birthCalendar = proposal['birthDateBs'] != null || proposal['birthYearBs'] != null ? 'BS' : 'AD';
            _birthDate.text = (proposal['birthDateBs'] ?? proposal['birthYearBs'] ?? proposal['birthDateAd'])?.toString() ?? '';
            _reason.text = result['reason']?.toString() ?? '';
            _childNepali.text =
                result['proposedChanges']['primaryNameNepali']?.toString() ??
                    '';
            _childEnglish.text =
                result['proposedChanges']['primaryNameEnglish']?.toString() ??
                    '';
            final gender = result['proposedChanges']['gender'];
            _childGender = {
              'MALE',
              'FEMALE',
              'OTHER',
              if (_spouseProposal(result['type']) ||
                  _parentProposal(result['type']))
                'UNKNOWN'
            }.contains(gender)
                ? gender as String
                : null;
            _deathDate.text =
                result['proposedChanges']['deathDateBs']?.toString() ?? '';
            _deathYear.text =
                result['proposedChanges']['deathYearBs']?.toString() ?? '';
          });
          unawaited(_loadNames(epoch));
          unawaited(_loadWaiting(epoch));
        }
      }
    } catch (_) {
      if (_current && epoch == _epoch) {
        setState(() => _errorKey = 'unavailable');
      }
    } finally {
      if (_current && epoch == _epoch) setState(() => _busy = false);
    }
  }

  bool _hasBirthProposal(Map proposal) =>
      ['birthDateBs', 'birthDateAd', 'birthYearBs'].any((key) => proposal[key] != null);

  Future<void> _pickBirthDate() async {
    final day = await showFamilyDatePicker(context,
        first: DateTime.utc(1900), last: DateTime.now().toUtc(),
        startInBs: _birthCalendar == 'BS', startWithYear: true,
        title: context.launchText(ne: 'जन्म मिति', en: 'Birth date'));
    if (day == null || !_current) return;
    setState(() {
      final bs = day.bs;
      _birthCalendar = bs == null ? 'AD' : 'BS';
      _birthDate.text = bs == null ? day.ad.toIso8601String().substring(0, 10) :
          '${bs.year}-${'${bs.month}'.padLeft(2, '0')}-${'${bs.day}'.padLeft(2, '0')}';
    });
  }

  List<Widget> _birthDateFields(BuildContext context) {
    final copy = context.launchText;
    return [
      FamilyChoice<String>(key: const ValueKey('proposal-birth-calendar'),
        label: copy(ne: 'जन्म मिति कुन पात्रोमा?', en: 'Birth date in which calendar?'),
        options: {'BS': copy(ne: 'वि.सं.', en: 'Nepali (BS)'), 'AD': copy(ne: 'ई.सं.', en: 'English (AD)')},
        value: _birthCalendar,
        onChanged: _busy || _resubmitUnconfirmed ? null : (value) => setState(() {
          if (_birthCalendar != value) _birthDate.clear();
          _birthCalendar = value;
        })),
      TextField(key: const ValueKey('proposal-birth-date'), controller: _birthDate,
        enabled: !_busy && !_resubmitUnconfirmed,
        keyboardType: TextInputType.number, inputFormatters: dateTyping,
        decoration: InputDecoration(
          labelText: copy(ne: 'जन्म मिति', en: 'Birth date'),
          hintText: dateTypingHint(context, bs: _birthCalendar == 'BS'),
          suffixIcon: IconButton(key: const ValueKey('proposal-birth-date-pick'),
            tooltip: copy(ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from calendar'),
            onPressed: _busy || _resubmitUnconfirmed ? null : _pickBirthDate,
            icon: const AppIcon(AppGlyph.calendar)))),
      TypedDateWords(_birthDate, bs: _birthCalendar == 'BS'),
      const SizedBox(height: 12),
    ];
  }

  Future<void> _resubmit() async {
    final row = _selected;
    if (!_current ||
        _busy ||
        _resubmitUnconfirmed ||
        row == null ||
        !_correctableTypes.contains(row['type']) ||
        !_supportedParentShape(row) ||
        !{'CORRECTION_REQUESTED', 'CONFLICT_DETECTED'}
            .contains(row['status'])) {
      return;
    }
    if (_reason.text.trim().isEmpty) {
      setState(() => _errorKey = 'reasonRequired');
      return;
    }
    final proposed = Map<String, dynamic>.from(row['proposedChanges'] as Map);
    if (_namedRelativeProposal(row['type'])) {
      // Existing-person links retain their immutable target; do not turn them into new people.
      if (!_existingRelative(proposed, row['type'])) {
        if (_childNepali.text.trim().isEmpty || _childGender == null) {
          setState(() => _errorKey = _parentProposal(row['type'])
              ? 'parentRequired'
              : _spouseProposal(row['type'])
                  ? 'spouseRequired'
                  : 'childRequired');
          return;
        }
        proposed['primaryNameNepali'] = _childNepali.text.trim();
        proposed['gender'] = _childGender;
        proposed.remove('primaryNameEnglish');
        if (_childEnglish.text.trim().isNotEmpty) {
          proposed['primaryNameEnglish'] = _childEnglish.text.trim();
        }
      }
    } else if (row['type'] == 'RECORD_DEATH') {
      final date = _deathDate.text.trim(), year = _deathYear.text.trim();
      if ((date.isNotEmpty &&
              !RegExp(r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[0-2])$')
                  .hasMatch(date)) ||
          (year.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(year))) {
        setState(() => _errorKey = 'deathDateInvalid');
        return;
      }
      proposed.remove('deathDateBs');
      proposed.remove('deathYearBs');
      if (date.isNotEmpty) proposed['deathDateBs'] = date;
      if (year.isNotEmpty) proposed['deathYearBs'] = int.parse(year);
    } else {
      for (final entry in {
        'primaryNameNepali': _childNepali,
        'primaryNameEnglish': _childEnglish,
      }.entries) {
        if (!proposed.containsKey(entry.key)) continue;
        if (entry.value.text.trim().isEmpty) {
          setState(() => _errorKey = 'nameRequired');
          return;
        }
        proposed[entry.key] = entry.value.text.trim();
      }
      if (_hasBirthProposal(proposed)) {
        final value = typedDate(_birthDate.text);
        final yearOnly = _birthCalendar == 'BS' && RegExp(r'^\d{4}$').hasMatch(value);
        if (!yearOnly && !validBirthDate(value, _birthCalendar)) {
          setState(() => _errorKey = 'birthDateInvalid');
          return;
        }
        proposed.remove('birthDateBs');
        proposed.remove('birthDateAd');
        proposed.remove('birthYearBs');
        proposed[yearOnly ? 'birthYearBs' : _birthCalendar == 'BS' ? 'birthDateBs' : 'birthDateAd'] =
            yearOnly ? int.parse(value) : value;
      }
      // Preserve unrelated original proposal fields.
      if (proposed.containsKey('birthPlace') || _birth.text.trim().isNotEmpty) {
        proposed['birthPlace'] = _birth.text.trim();
      }
      if (proposed.containsKey('occupation') ||
          _occupation.text.trim().isNotEmpty) {
        proposed['occupation'] = _occupation.text.trim();
      }
    }
    setState(() => _busy = true);
    var confirmed = false;
    try {
      await widget.api.requestJson(
          '/change-requests/${Uri.encodeComponent(_id!)}/resubmit',
          method: 'POST',
          boundAccountId: _owner,
          data: {'proposedChanges': proposed, 'reason': _reason.text.trim()});
      confirmed = true;
    } catch (error) {
      if (_current) {
        // A clear no means nothing was sent: the words stay and can be put right.
        final refused = const {400, 422, 429}.contains(failureStatus(error));
        setState(() {
          _errorKey = refused ? 'resubmitRefused' : 'resubmitFailed';
          _resubmitUnconfirmed = !refused;
        });
      }
    } finally {
      if (_current) {
        setState(() {
          if (confirmed) _selected = null;
          _busy = false;
        });
        if (confirmed) await _load();
      }
    }
  }

  /// Words written in the open request that are not sent yet.
  bool get _hasUnsentWords {
    final row = _selected;
    if (row == null) return false;
    final sent = row['proposedChanges'] as Map;
    if (_hasBirthProposal(sent) && (_birthDate.text != (sent['birthDateBs'] ?? sent['birthYearBs'] ?? sent['birthDateAd'])?.toString() ||
        _birthCalendar != (sent['birthDateBs'] != null || sent['birthYearBs'] != null ? 'BS' : 'AD'))) {
      return true;
    }
    return {
      _birth: sent['birthPlace'],
      _occupation: sent['occupation'],
      _childNepali: sent['primaryNameNepali'],
      _childEnglish: sent['primaryNameEnglish'],
      _deathDate: sent['deathDateBs'],
      _deathYear: sent['deathYearBs'],
      _reason: row['reason'],
    }.entries.any((e) => e.key.text != (e.value?.toString() ?? ''));
  }

  /// Asks for the request again and keeps the member's unsent words.
  Future<void> _checkResubmit() async {
    final row = _selected;
    if (!_current || _busy || row == null) return;
    setState(() => _busy = true);
    try {
      final result = await widget.api.requestJson(
          '/change-requests/${Uri.encodeComponent(_id!)}',
          boundAccountId: _owner);
      if (!_current) return;
      if (result is! Map || result['id'] != _id ||
          result['requesterUserId'] != _owner ||
          result['proposedChanges'] is! Map || result['status'] is! String) {
        throw const FormatException();
      }
      setState(() {
        _selected = Map<String, dynamic>.from(result);
        _resubmitUnconfirmed = false;
        _errorKey = null;
      });
    } catch (_) {
      if (_current) {
        setState(() =>
            _errorKey = _resubmitUnconfirmed ? 'resubmitFailed' : 'notRefreshed');
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Widget _editField(String key, TextEditingController controller, String label,
      {int maxLines = 2}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label),
      const SizedBox(height: 6),
      Semantics(label: label, textField: true,
        child: TextField(key: ValueKey(key), controller: controller,
          enabled: !_busy, minLines: 1, maxLines: maxLines,
          decoration: const InputDecoration())),
    ]),
  );

  /// Taken back or replaced: nothing more happens with these.
  static const _closed = {'WITHDRAWN', 'SUPERSEDED', 'CANCELLED'};

  /// One closed because of somebody else's answer is news, so it stays in sight.
  static bool _putAway(Map item) =>
      _closed.contains(item['status']) &&
      !{'FIRST_REFUSED', 'NOT_POSSIBLE'}.contains(item['closedBecause']);

  /// Why one that hung on another addition ended without an answer of its own.
  String? _closedBecause(BuildContext context, Map item) {
    final copy = context.launchText;
    return switch (item['closedBecause']) {
      'FIRST_REFUSED' => copy(
          ne: 'जसमा जोडेर थप्नुभएको थियो, उहाँ थपिनुभएन। त्यसैले यो पनि बन्द भयो।',
          en: 'Closed, because the person you added them to was not added.'),
      'FIRST_TAKEN_BACK' => copy(
          ne: 'जसमा जोडेर थप्नुभएको थियो, उहाँलाई तपाईंले फिर्ता लिनुभयो।',
          en: 'Closed, because you took back the person you added them to.'),
      'NOT_POSSIBLE' => copy(
          ne: 'यो अगाडि बढाउन मिलेन। वंशवृक्षबाट फेरि थप्नुहोस्।',
          en: 'This could not go on. Please add them again from the family tree.'),
      _ => null,
    };
  }
  bool _showClosed = false;

  static const _withdrawable = {
    'SUBMITTED',
    'PENDING',
    'CORRECTION_REQUESTED',
    'RESUBMITTED',
    'ESCALATED',
    'CONFLICT_DETECTED',
    'ON_HOLD',
  };

  String _status(BuildContext context, Map item) {
    final asked = _waiting.byId(item['id'] as String?);
    if (asked != null && const {'PENDING', 'ON_HOLD'}.contains(item['status'])) {
      return waitingLine(context, asked, _waiting, everyone: true);
    }
    return item['status'] == 'PENDING' && item['confirmation'] == 'RELATIVE'
        ? context.launchText(
            ne: 'नातेदार वा व्यवस्थापकको पुष्टि बाँकी',
            en: 'Waiting for a relative or an admin')
        : changeStatusLabel(context, item['status']);
  }

  /// The name typed for a new person, or null for any other request.
  String? _newName(BuildContext context, Map item) {
    final proposed = item['proposedChanges'];
    if (proposed is! Map || !_namedRelativeProposal(item['type'])) return null;
    String? text(String key) {
      final value = proposed[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    final nepali = text('primaryNameNepali');
    final english = text('primaryNameEnglish');
    final typed = context.usesNepali ? nepali ?? english : english ?? nepali;
    if (typed != null) return typed;
    final relativeId = _existingRelativeId(item);
    return relativeId == null
        ? null
        : _names[relativeId]?.displayName(context.usesNepali);
  }

  String _title(BuildContext context, Map item) {
    final name = _newName(context, item);
    final type = changeTypeLabel(context, item['type']);
    return name == null ? type : '$type: $name';
  }

  /// The app writes its own line when the member leaves the note empty.
  bool _hasNote(Map item) {
    final note = item['reason']?.toString().trim() ?? '';
    return note.isNotEmpty &&
        !const {'No note was given.', 'टिप्पणी दिइएको छैन।'}.contains(note);
  }

  /// What was asked, in the member's own words, so the page is never empty.
  List<Widget> _facts(BuildContext context, Map row) {
    final copy = context.launchText;
    final proposed = row['proposedChanges'] as Map;
    String value(String key) => proposed[key]?.toString().trim() ?? '';
    String first(List<String> keys) =>
        keys.map(value).firstWhere((v) => v.isNotEmpty, orElse: () => '');
    final person = _names[row['targetPersonId']];
    final name = _newName(context, row);
    final gender = switch (value('gender')) {
      'MALE' => copy(ne: 'पुरुष', en: 'Male'),
      'FEMALE' => copy(ne: 'महिला', en: 'Female'),
      'OTHER' => copy(ne: 'अन्य', en: 'Other'),
      _ => '',
    };
    final rows = [
      if (name != null) (copy(ne: 'नाम', en: 'Name'), name),
      if (person != null)
        (
          _namedRelativeProposal(row['type'])
              ? copy(ne: 'कसको परिवारमा', en: 'Added to')
              : copy(ne: 'व्यक्ति', en: 'Person'),
          person.displayName(context.usesNepali)
        ),
      (copy(ne: 'लिङ्ग', en: 'Gender'), gender),
      (
        copy(ne: 'जीवित हुनुहुन्छ?', en: 'Living?'),
        switch (value('livingStatus')) {
          'LIVING' => copy(ne: 'जीवित', en: 'Living'),
          'DECEASED' => copy(ne: 'दिवंगत', en: 'Passed away'),
          'UNKNOWN' => copy(ne: 'थाहा छैन', en: 'Not sure'),
          _ => '',
        }
      ),
      (
        copy(ne: 'जन्म', en: 'Born'),
        birthDateWords(context,
                bs: first(['birthDateBs', 'birthYearBs']),
                ad: value('birthDateAd')) ??
            ''
      ),
      (
        copy(ne: 'मृत्यु', en: 'Passed away'),
        birthDateWords(context, bs: first(['deathDateBs', 'deathYearBs'])) ?? ''
      ),
      (copy(ne: 'जन्मस्थान', en: 'Birth place'), value('birthPlace')),
      (copy(ne: 'पेशा', en: 'Occupation'), value('occupation')),
      (
        copy(ne: 'पठाएको', en: 'Sent'),
        bothDatesTime(row['createdAt'], nepali: context.usesNepali)
      ),
    ];
    return [
      for (final (label, text) in rows)
        if (text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  Text(text, style: Theme.of(context).textTheme.bodyLarge),
                ],
              ),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  /// Sends a reminder to one relative without opening a chat. Writing a chat
  /// message is a separate optional button.
  Future<void> _remind(WaitingAddition item, CanConfirm person) async {
    if (!_current || _busy) return;
    if (isRemindDisabled(widget.api, item.id, person,
        now: widget.now?.call())) {
      return;
    }
    final copy = context.launchText;
    final who = person.name(context.usesNepali) ??
        copy(ne: 'नातेदार', en: 'your relative');
    setState(() {
      _busy = true;
      _errorKey = null;
      _told = null;
      _toldId = null;
    });
    String? blocked;
    var alreadySent = false;
    var failed = false;
    var sent = true;
    try {
      final result =
          await widget.api.askRelatives(item.id, personId: person.personId);
      sent = result.sent;
      if (result.after != null) {
        markRemindedUntil(widget.api, item.id, person.personId, result.after!);
      } else if (result.sent) {
        markReminded(widget.api, item.id, person.personId);
      }
    } catch (error) {
      if (!mounted) return;
      blocked = reminderBlockedMessage(context, error);
      alreadySent = isReminderAlreadySent(error);
      final rawAfter = error is ApiRequestException ? error.after : null;
      final after = rawAfter == null ? null : DateTime.tryParse(rawAfter);
      if (alreadySent) {
        if (after != null) {
          markRemindedUntil(widget.api, item.id, person.personId, after);
        } else {
          markReminded(widget.api, item.id, person.personId);
        }
      }
      failed = true;
    }
    if (!mounted || !_current) return;
    if (!failed) {
      _told = sent
          ? copy(ne: '$whoलाई सम्झना पठाइयो।', en: 'Reminder sent to $who.')
          : reminderNotSentNow(context);
      _toldId = item.id;
    } else if (blocked != null) {
      _told = blocked;
      _toldId = item.id;
    } else {
      _errorKey = 'remindFailed';
    }
    if (!failed || alreadySent) {
      await _loadWaiting(_epoch);
      if (!_current) return;
    }
    setState(() => _busy = false);
  }

  Future<void> _message(WaitingAddition item, CanConfirm person) async {
    if (!_current || _busy) return;
    final draft = reminderDraft(context, item.name(context));
    final session = _session;
    if (!mounted) return;
    await openDirectChatWithPerson(
      context: context,
      api: widget.api,
      personId: person.personId,
      isCurrent: () => mounted && widget.api.pushSessionGeneration == session,
      initialDraft: draft,
    );
  }

  List<Widget> _chase(BuildContext context, Map row) {
    final copy = context.launchText;
    final item = _waiting.byId(row['id'] as String?);
    final told = _toldId == row['id'] ? _told : null;
    final note = [
      if (told != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Semantics(
            liveRegion: true,
            child: Text(
              told,
              key: const ValueKey('request-reminded-note'),
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: context.colors.accent),
            ),
          ),
        ),
    ];
    if (item == null || row['status'] != 'PENDING') return note;
    final now = widget.now?.call();
    return [
      ...note,
      for (final (person, _) in remindable(item))
        if (person.name(context.usesNepali) case final who?) ...[
          Builder(builder: (context) {
            final until = remindBlockedUntil(
                widget.api, item.id, person,
                now: now);
            final disabled = isRemindDisabled(
                widget.api, item.id, person,
                now: now);
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    key: ValueKey('request-remind-${person.personId}'),
                    icon: AppIcon(disabled
                        ? AppGlyph.done
                        : AppGlyph.bell),
                    onPressed: _busy || disabled
                        ? null
                        : () => _remind(item, person),
                    label: Text(disabled
                        ? copy(ne: 'सम्झाइयो', en: 'Reminded')
                        : copy(ne: '$whoलाई सम्झाउनुहोस्', en: 'Remind $who')),
                  ),
                  if (until != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        remindAgainLine(context, until),
                        key: ValueKey(
                            'request-remind-after-${person.personId}'),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.muted),
                      ),
                    ),
                ],
              ),
            );
          }),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TextButton.icon(style: context.redWords, 
              key: ValueKey('request-message-${person.personId}'),
              icon: const AppIcon(AppGlyph.chat),
              onPressed: _busy ? null : () => _message(item, person),
              label: Text(copy(
                  ne: '$whoलाई सन्देश लेख्नुहोस्', en: 'Message $who')),
            ),
          ),
        ],
    ];
  }

  Future<void> _withdraw() async {
    final row = _selected;
    if (!_current || _busy || row == null) return;
    final copy = context.launchText;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(copy(ne: 'यो अनुरोध फिर्ता लिने?', en: 'Withdraw this request?')),
        content: Text([
          copy(
              ne: 'यसलाई कसैले जाँच्ने छैन।',
              en: 'Nobody will check it after this.'),
          if (_namedRelativeProposal(row['type']))
            copy(
                ne: 'यो व्यक्तिमा जोडेर अरू थप्नुभएको छ भने तिनी पनि फिर्ता हुन्छन्।',
                en: 'Anyone you added to this person is taken back too.'),
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पछाडि', en: 'Back'))),
          FilledButton(
              key: const ValueKey('proposal-withdraw-yes'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw'))),
        ],
      ),
    );
    if (yes != true || !_current) return;
    setState(() => _busy = true);
    var failed = false;
    try {
      await widget.api.requestJson(
          '/change-requests/${Uri.encodeComponent(_id!)}/withdraw',
          method: 'POST',
          boundAccountId: _owner);
    } catch (_) {
      failed = true;
    }
    if (!_current) return;
    setState(() => _busy = false);
    await _load();
    if (failed && _current) setState(() => _errorKey = 'withdrawFailed');
  }

  /// Those sent together on "Add my close family" stand as one.
  List<List<Map<String, dynamic>>> _groups() {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final item in _items) {
      if (_putAway(item)) continue;
      (groups['${item['familySendingId'] ?? item['id']}'] ??= []).add(item);
    }
    return groups.values.toList();
  }

  Widget _familyCard(BuildContext context, List<Map<String, dynamic>> items) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return SoftCard(
      key: ValueKey('request-family-${items.first['familySendingId']}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
              '${copy(ne: 'नजिकको परिवार', en: 'Close family')} · '
              '${bothDatesTime(items.first['createdAt'], nepali: context.usesNepali)}',
              style: theme.titleMedium),
        ),
        for (final item in items)
          ListTile(
              key: ValueKey('request-family-person-${item['id']}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              title: Text(_title(context, item)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  SoftPill(_status(context, item),
                      background: context.colors.raised),
                  if (_waiting.byId(item['id'] as String?) case final asked?)
                    if (saidNotRightLine(context, asked) case final note?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          note,
                          key: ValueKey('request-said-not-right-${item['id']}'),
                          style: theme.bodySmall
                              ?.copyWith(color: context.colors.muted),
                        ),
                      ),
                  if (_closedBecause(context, item) case final why?) Text(why),
                ],
              ),
              trailing: const RowArrow(),
              onTap: () {
                _id = item['id'] as String;
                _load();
              }),
        const SizedBox(height: 8),
      ]),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> item) =>
      SoftCard(
                child: ListTile(
                    contentPadding: const EdgeInsets.all(16),
                    title: Text(_title(context, item)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text([
                          if (_names[item['targetPersonId']] case final person?)
                            person.displayName(context.usesNepali),
                          bothDatesTime(item['createdAt'],
                              nepali: context.usesNepali),
                        ].join(' · ')),
                        if (_hasNote(item))
                          Text(item['reason'].toString()),
                        const SizedBox(height: 8),
                        SoftPill(_status(context, item),
                            background: context.colors.raised),
                        if (_waiting.byId(item['id'] as String?)
                            case final asked?)
                          if (saidNotRightLine(context, asked) case final note?)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                note,
                                key: ValueKey(
                                    'request-said-not-right-${item['id']}'),
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: context.colors.muted),
                              ),
                            ),
                        if (_closedBecause(context, item) case final why?)
                          Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(why)),
                      ],
                    ),
                    trailing: const RowArrow(),
                    onTap: () {
                      _id = item['id'] as String;
                      _load();
                    }));

  Widget _messageBox(BuildContext context, String errorMessage) =>
            Container(
              margin: const EdgeInsets.only(top: 8, bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(
                errorMessage,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.colors.accent),
              ),
              if (_resubmitUnconfirmed)
                TextButton(style: context.redWords, 
                  key: const ValueKey('proposal-check-resubmit'),
                  onPressed: _busy ? null : _checkResubmit,
                  child: Text(context.launchText(ne: 'फेरि जाँच्नुहोस्', en: 'Check again'))),
              ]),
            );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    final row = _selected;
    final editable = row != null &&
        _correctableTypes.contains(row['type']) &&
        _supportedParentShape(row) &&
        {'CORRECTION_REQUESTED', 'CONFLICT_DETECTED'}.contains(row['status']);
    // What went wrong with sending is said where the send button is.
    final besideSend = editable && _errorKey != 'notRefreshed';
    // Back asks first when words written here have not been sent.
    return AskBeforeThrowingAway(typed: () => _current && _hasUnsentWords, child: Scaffold(
        appBar: AppBar(
            title: BarTitle(copy(ne: 'थप र सच्याउने अनुरोध', en: 'Additions and changes')),
            actions: [
              if (_id != null)
                IconButton(
                    tooltip: copy(ne: 'सबै मेरा अनुरोधहरू', en: 'All my requests'),
                    onPressed: _busy || !_current
                        ? null
                        : () async {
                            if (_hasUnsentWords && !await askToThrowAway(context)) return;
                            if (!mounted) return;
                            _id = null;
                            _load();
                          },
                    icon: const AppIcon(AppGlyph.list)),
            ]),
        body: PullToRefresh(
            onRefresh: () async {
              if (!_busy) {
                if (_resubmitUnconfirmed || _hasUnsentWords) {
                  await _checkResubmit();
                } else {
                  await _load();
                }
              }
            },
            child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: pageInsets(context, const EdgeInsets.all(20)), children: [
          if (_busy) const BusyLine(),
          if (errorMessage != null && !besideSend) _messageBox(context, errorMessage),
          if (!_busy && !_expired && _id == null && _items.isEmpty)
            HeritageEmpty(
              icon: AppGlyph.edit,
              message: copy(
                ne: 'तपाईंले अहिलेसम्म कुनै सच्याउने अनुरोध पठाउनुभएको छैन।',
                en: 'You have not asked for any change yet.',
              ),
              action: Text(
                copy(
                  ne: 'विवरण सच्याउन वंशवृक्षमा त्यो व्यक्ति खोल्नुहोस्।',
                  en: 'Open a person in the family tree to suggest a change.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          for (final group in _groups())
            if (group.length == 1)
              _card(context, group.single)
            else
              _familyCard(context, group),
          if (_items.any(_putAway)) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(style: context.redWords, 
                key: const ValueKey('requests-closed'),
                onPressed: () => setState(() => _showClosed = !_showClosed),
                child: Text(_showClosed
                    ? copy(ne: 'फिर्ता लिएका लुकाउनुहोस्', en: 'Hide withdrawn requests')
                    : copy(ne: 'फिर्ता लिएका हेर्नुहोस्', en: 'Show withdrawn requests')),
              ),
            ),
            if (_showClosed)
              for (final item in _items)
                if (_putAway(item)) _card(context, item),
          ],
          if (row != null) ...[
            Align(
                alignment: AlignmentDirectional.centerStart,
                child: SoftPill('${changeTypeLabel(context, row['type'])} · ${_status(context, row)}')),
            if (_waiting.byId(row['id'] as String?) case final asked?)
              if (saidNotRightLine(context, asked) case final note?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    note,
                    key: const ValueKey('request-said-not-right'),
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: context.colors.muted),
                  ),
                ),
            if (_closedBecause(context, row) case final why?)
              Padding(
                  padding: const EdgeInsets.only(top: 14), child: Text(why)),
            if (editable)
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 12),
                child: Text(
                  _names[row['targetPersonId']]?.displayName(context.usesNepali) ??
                      copy(ne: 'व्यक्तिको नाम उपलब्ध छैन', en: 'Person name unavailable'),
                  key: const ValueKey('proposal-edit-person'),
                  style: Theme.of(context).textTheme.titleMedium),
              ),
            if (!editable) ..._facts(context, row),
            if (row['correctionNotes'] is String)
              Text(row['correctionNotes'] as String),
            if (row['reviewNotes'] is String)
              Text(row['reviewNotes'] as String),
            if (editable) ...[
              if (_namedRelativeProposal(row['type'])) ...[
                if (!_existingRelative(
                    row['proposedChanges'] as Map, row['type'])) ...[
                  if (_parentProposal(row['type']))
                    Text(copy(
                        ne: 'जन्म दिने आमाबुबा थप्ने प्रस्ताव',
                        en: 'Adding a birth parent')),
                  TextField(
                      key: ValueKey(
                          'proposal-${_relativeKey(row['type'])}-nepali'),
                      controller: _childNepali,
                      enabled: !_busy,
                      decoration: InputDecoration(
                          labelText: _parentProposal(row['type'])
                              ? copy(ne: 'आमाबुबाको नेपाली नाम', en: 'Parent name in Nepali')
                              : _spouseProposal(row['type'])
                                  ? copy(ne: 'जीवनसाथीको नेपाली नाम', en: 'Spouse name in Nepali')
                                  : copy(ne: 'बच्चाको नेपाली नाम', en: 'Child name in Nepali'))),
                  const SizedBox(height: 12),
                  TextField(
                      key: ValueKey(
                          'proposal-${_relativeKey(row['type'])}-english'),
                      controller: _childEnglish,
                      enabled: !_busy,
                      decoration: InputDecoration(
                          labelText: _parentProposal(row['type'])
                              ? copy(ne: 'आमाबुबाको अंग्रेजी नाम', en: 'Parent name in English')
                              : _spouseProposal(row['type'])
                                  ? copy(ne: 'जीवनसाथीको अंग्रेजी नाम', en: 'Spouse name in English')
                                  : copy(ne: 'बच्चाको अंग्रेजी नाम', en: 'Child name in English'))),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                      isExpanded: true,
                      key: ValueKey(
                          'proposal-${_relativeKey(row['type'])}-gender'),
                      initialValue: _childGender,
                      decoration:
                          InputDecoration(labelText: copy(ne: 'लिङ्ग', en: 'Gender')),
                      items: [
                        DropdownMenuItem(
                            value: 'MALE', child: Text(copy(ne: 'पुरुष', en: 'Male'))),
                        DropdownMenuItem(
                            value: 'FEMALE', child: Text(copy(ne: 'महिला', en: 'Female'))),
                        DropdownMenuItem(
                            value: 'OTHER', child: Text(copy(ne: 'अन्य', en: 'Other'))),
                        if (_spouseProposal(row['type']) ||
                            _parentProposal(row['type']))
                          DropdownMenuItem(
                              value: 'UNKNOWN', child: Text(copy(ne: 'अज्ञात', en: 'Unknown')))
                      ],
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _childGender = value)),
                ] else
                  Text(_parentProposal(row['type'])
                      ? copy(
                          ne: 'छानिएका आमा वा बुबा उही रहन्छन्।',
                          en: 'The parent you chose stays the same.',
                        )
                      : _spouseProposal(row['type'])
                          ? copy(
                              ne: 'छानिएका जीवनसाथी उही रहन्छन्।',
                              en: 'The spouse you chose stays the same.',
                            )
                          : copy(
                              ne: 'छानिएका सन्तान उही रहन्छन्।',
                              en: 'The child you chose stays the same.',
                            )),
              ] else if (row['type'] == 'RECORD_DEATH') ...[
                TextField(
                    key: const ValueKey('proposal-death-date'),
                    controller: _deathDate,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: dateTyping,
                    decoration: InputDecoration(
                        hintText: dateTypingHint(context, bs: true),
                        helper: TypedDateWords(_deathDate, bs: true),
                        labelText: copy(
                            ne: 'मृत्यु मिति (वि.सं.)',
                            en: 'Date of passing (BS)'))),
                TextField(
                    key: const ValueKey('proposal-death-year'),
                    controller: _deathYear,
                    enabled: !_busy,
                    decoration: InputDecoration(
                        labelText: copy(ne: 'वर्ष मात्र थाहा भए (वि.सं.)', en: 'Only the year, if that is all you know (BS)'))),
              ] else ...[
                if ((row['proposedChanges'] as Map).containsKey('primaryNameNepali'))
                  _editField('proposal-edit-nepali', _childNepali,
                      copy(ne: 'नेपालीमा सही नाम', en: 'Correct name in Nepali')),
                if ((row['proposedChanges'] as Map).containsKey('primaryNameEnglish'))
                  _editField('proposal-edit-english', _childEnglish,
                      copy(ne: 'अंग्रेजीमा सही नाम', en: 'Correct name in English')),
                if (_hasBirthProposal(row['proposedChanges'] as Map)) ..._birthDateFields(context),
                _editField('proposal-birth', _birth,
                    copy(ne: 'जन्मस्थान', en: 'Birth place')),
                _editField('proposal-occupation', _occupation,
                    copy(ne: 'पेशा', en: 'Occupation')),
              ],
              const SizedBox(height: 12),
              _editField('proposal-reason', _reason,
                  copy(ne: 'कारण', en: 'Reason'), maxLines: 3),
              if (errorMessage != null && besideSend)
                _messageBox(context, errorMessage),
              const SizedBox(height: 16),
              FilledButton(
                  key: const ValueKey('proposal-resubmit'),
                  onPressed: _busy || _resubmitUnconfirmed ? null : _resubmit,
                  child: Text(copy(ne: 'फेरि पठाउनुहोस्', en: 'Send again'))),
            ] else if (_hasNote(row))
              Text(row['reason'].toString()),
            if (_parentProposal(row['type']) && !_supportedParentShape(row))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(copy(
                    ne: 'यो अनुरोध यहाँबाट सच्याउन मिल्दैन। आफ्नो परिवारको व्यवस्थापकसँग कुरा गर्नुहोस्।',
                    en: 'This request cannot be corrected here. Please ask your family admin.')),
              ),
            if (!_correctableTypes.contains(row['type']) &&
                {'CORRECTION_REQUESTED', 'CONFLICT_DETECTED'}
                    .contains(row['status']))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(copy(
                    ne: 'यो अनुरोध यहाँबाट सच्याउन मिल्दैन। आफ्नो परिवारको व्यवस्थापकसँग कुरा गर्नुहोस्।',
                    en: 'This kind of request cannot be corrected here. Please ask your family admin.')),
              ),
            ..._chase(context, row),
            if (_withdrawable.contains(row['status'])) ...[
              const SizedBox(height: 8),
              TextButton(
                  key: const ValueKey('proposal-withdraw'),
                  onPressed: _busy || _resubmitUnconfirmed ? null : _withdraw,
                  child: Text(copy(ne: 'अनुरोध फिर्ता लिनुहोस्', en: 'Withdraw request'))),
            ],
          ],
        ]))));
  }
}
