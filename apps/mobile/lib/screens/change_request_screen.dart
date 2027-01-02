import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../widgets/app_dialog.dart';
import '../widgets/my_birth_date.dart';
import '../widgets/other_parent.dart';
import '../widgets/date_typing.dart';
import '../widgets/heritage.dart';
import 'package:flutter/services.dart';

import 'community/community_photo.dart' show communityUploadId;

import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';

import '../services/genealogy_api_service.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../models/person.dart';
import '../widgets/family_choice.dart';
import '../widgets/family_date_picker.dart';
import '../widgets/waiting_person.dart';
import 'my_change_requests_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../localization/birth_date_words.dart';

class ChangeRequestScreen extends StatefulWidget {
  final String personId;
  final String personName;
  final GenealogyApiService apiService;

  const ChangeRequestScreen({
    super.key,
    required this.personId,
    required this.personName,
    required this.apiService,
    this.initialType = 'EDIT_PERSON',
    this.existingRelative = false,
    this.recordedBirth,
    this.recordedName,
    this.waitsForId,
    this.siblingOfName,
    this.parentGender,
    this.newName,
  });

  /// A name already searched for, for the new relative's name field.
  final String? newName;

  /// Already chosen when the tree said "Add mother" or "Add father".
  final String? parentGender;

  /// When non-null, `ADD_CHILD` is shown as adding a brother or sister of this
  /// person through their parent ([personId]). Still submits as `ADD_CHILD`,
  /// and asks whether they are living or have died.
  final String? siblingOfName;

  /// Adds to one of the member's own additions that is still waiting, instead
  /// of to [personId].
  final String? waitsForId;

  /// Set when the member came only to change their birth date: the recorded
  /// one, so nothing else is asked.
  final ({String value, bool bs})? recordedBirth;

  /// Set when the member came only to change their name: the recorded one.
  final ({String nepali, String english})? recordedName;

  /// Start on "they are already in the tree".
  final bool existingRelative;

  /// What the member came to do, such as `ADD_CHILD`.
  final String initialType;

  @override
  State<ChangeRequestScreen> createState() => _ChangeRequestScreenState();
}

class _RelativeSelectionDraft {
  final query = TextEditingController();
  bool existing = false, searching = false;
  int revision = 0;
  PersonSummary? selected;
  List<PersonSummary> results = [];
  String? message;

  void invalidateSearch() {
    revision++;
    searching = false;
    results = [];
    message = null;
  }

  void clear() {
    invalidateSearch();
    query.clear();
    selected = null;
    existing = false;
  }
}

class _ChangeRequestScreenState extends State<ChangeRequestScreen> {
  late String _changeType = widget.initialType;
  late final int _session;
  late final GenealogyApiService _api;
  late final String _targetPersonId;
  static const _picker = MethodChannel('kashyap/chat_attachments');
  Map<String, String> _evidenceTypes(BuildContext context) => {
        'family_photo':
            context.launchText(ne: 'पारिवारिक फोटो', en: 'Family photo'),
        'event_invitation': context.launchText(
            ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
        'clan_record':
            context.launchText(ne: 'पारिवारिक अभिलेख', en: 'Family record'),
      };
  final _evidence = <String, String>{};
  String _evidenceType = 'family_photo';
  String? _evidenceErrorKey;
  bool _evidenceNotice = false;
  bool _uploadingEvidence = false;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.apiService, _api) &&
      widget.personId == _targetPersonId &&
      _api.pushSessionGeneration == _session;

  bool get _canEditEvidence =>
      _current && !_submitting && !_isSuccess && !_uploadingEvidence;
  bool _expired = false;
  final _nepaliName = TextEditingController(),
      _englishName = TextEditingController(),
      _deathDate = TextEditingController(),
      _deathYear = TextEditingController(),
      _spouseNepaliName = TextEditingController(),
      _spouseEnglishName = TextEditingController(),
      _parentNepaliName = TextEditingController(),
      _parentEnglishName = TextEditingController();
  List<SpouseRelation> _recordedSpouses = [];
  String? _secondParent;
  String? _childGender,
      _childLivingStatus,
      _spouseGender,
      _spouseLivingStatus,
      _parentLivingStatus;
  late String? _parentGender = widget.parentGender;
  bool get _addingSibling =>
      widget.siblingOfName != null &&
      _changeType == 'ADD_CHILD' &&
      _waitsFor == widget.waitsForId;
  String get _siblingName => widget.siblingOfName?.trim() ?? '';
  final _parentSelection = _RelativeSelectionDraft();
  final _spouseSelection = _RelativeSelectionDraft();
  _RelativeSelectionDraft get _relativeSelection =>
      _addingParent ? _parentSelection : _spouseSelection;
  bool get _addingParent => _changeType == 'ADD_PARENT';
  String get _relativeKey => _addingParent ? 'parent' : 'spouse';
  TextEditingController get _relativeNepaliName =>
      _addingParent ? _parentNepaliName : _spouseNepaliName;
  TextEditingController get _relativeEnglishName =>
      _addingParent ? _parentEnglishName : _spouseEnglishName;
  String? get _relativeGender => _addingParent ? _parentGender : _spouseGender;
  String? get _relativeLivingStatus =>
      _addingParent ? _parentLivingStatus : _spouseLivingStatus;
  @override
  void initState() {
    super.initState();
    _api = widget.apiService;
    _targetPersonId = widget.personId;
    _session = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _parentSelection.existing = widget.existingRelative;
    _spouseSelection.existing = widget.existingRelative;
    if (widget.newName?.trim() case final typed? when typed.isNotEmpty) {
      // Each name goes in the box of its own script.
      final nepali = RegExp(r'[\u0900-\u097F]').hasMatch(typed);
      for (final field in nepali
          ? [_nepaliName, _spouseNepaliName, _parentNepaliName]
          : [_englishName, _spouseEnglishName, _parentEnglishName]) {
        field.text = typed;
      }
    }
    if (widget.waitsForId == null && _changeType == 'ADD_CHILD') _loadSpouses();
    final birth = widget.recordedBirth;
    if (birth != null) {
      _editCalendar = birth.bs ? 'BS' : 'AD';
      if (birth.value.length >= 10) {
        _editBirth.text = birth.value.substring(0, 10);
      }
    }
    if (widget.recordedName case final name?) {
      _editNepali.text = name.nepali;
      _editEnglish.text = name.english;
    }
    // Only once a correction is being written: it is what "now → new" needs.
    for (final c in [
      _editNepali,
      _editEnglish,
      _editBirth,
      _birthPlaceController,
      _occupationController,
      _addressController,
    ]) {
      c.addListener(() {
        if (c.text.isNotEmpty && _changeType == 'EDIT_PERSON') _loadPerson();
      });
    }
  }

  Future<void> _loadSpouses() async {
    try {
      final person = await _api.getPerson(_targetPersonId);
      if (_current) setState(() => _recordedSpouses = person.spouses);
    } catch (_) {}
  }

  /// Shown beside each correction as "now". Without it the form still works.
  Future<void> _loadPerson() async {
    if (_loadingPerson || _person != null) return;
    _loadingPerson = true;
    try {
      final person = await _api.getPerson(_targetPersonId);
      if (_current) setState(() => _person = person);
    } catch (_) {
      // The member may not see the record; corrections still go to review.
    } finally {
      _loadingPerson = false;
    }
  }

  PersonDetail? _person;
  bool _loadingPerson = false;
  final _editNepali = TextEditingController(),
      _editEnglish = TextEditingController(),
      _editBirth = TextEditingController();
  String? _editGender;
  String _editCalendar = 'BS';
  String? _sentRoute;
  String? _sentId;
  bool _sentSimilar = false;
  bool _sentNeedsBirthDate = false;

  @override
  void didUpdateWidget(covariant ChangeRequestScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sessionChanged();
  }

  void _sessionChanged() {
    if (mounted && !_expired && !_current) {
      setState(() {
        _expired = true;
        _additionYear.clear();
        _additionBirthChoice = null;
        _evidence.clear();
        _evidenceNotice = false;
        _evidenceErrorKey = null;
        for (final c in [
          _birthPlaceController,
          _occupationController,
          _addressController,
          _reasonController,
          _nepaliName,
          _englishName,
          _deathDate,
          _deathYear,
          _spouseNepaliName,
          _spouseEnglishName,
          _parentNepaliName,
          _parentEnglishName,
          _editNepali,
          _editEnglish,
          _editBirth,
        ]) {
          c.clear();
        }
        _person = null;
        _editGender = null;
        _parentSelection.clear();
        _spouseSelection.clear();
        _childGender = null;
        _childLivingStatus = null;
        _recordedSpouses = [];
        _secondParent = null;
        _spouseGender = null;
        _spouseLivingStatus = null;
        _parentGender = null;
        _parentLivingStatus = null;
        _message = null;
      });
    }
  }

  String? _additionBirthChoice;
  final _additionYear = TextEditingController();
  bool get _newAddition => _changeType == 'ADD_CHILD' ||
      ((_addingParent || _changeType == 'ADD_SPOUSE') && !_relativeSelection.existing);

  String? _yearError() {
    final text = _additionYear.text.trim().replaceAllMapped(RegExp('[०-९]'),
        (m) => '०१२३४५६७८९'.indexOf(m[0]!).toString());
    final year = int.tryParse(text);
    final copy = context.launchText;
    if (!RegExp(r'^\d{4}$').hasMatch(text) || year == null) {
      return copy(ne: 'चार अङ्कको साल लेख्नुहोस्।', en: 'Write a four-digit year.');
    }
    if (year < BsDay.first.year || year > BsDay.last.year) {
      return copy(ne: 'यो साल उपलब्ध पात्रोको दायराबाहिर छ।', en: 'That year is outside the available calendar.');
    }
    final now = BsDay.today();
    if (now == null) return copy(ne: 'अहिलेको साल उपलब्ध छैन।', en: 'The current year is unavailable.');
    if (year > now.year) return copy(ne: 'जन्म साल भविष्यमा हुन सक्दैन।', en: 'The birth year cannot be in the future.');
    return null;
  }

  Map<String, dynamic> _additionBirthFacts() {
    if (_additionBirthChoice == 'year') {
      final error = _yearError();
      if (error != null) throw FormatException(error);
      final year = _additionYear.text.trim().replaceAllMapped(RegExp('[०-९]'),
          (m) => '०१२३४५६७८९'.indexOf(m[0]!).toString());
      return {'birthYearBs': int.parse(year)};
    }
    if (_additionBirthChoice != 'date') return {};
    final value = _editBirth.text.trim();
    final day = _editCalendar == 'BS' ? BsDay.parse(value)?.ad :
        (validBirthDate(value, 'AD') ? DateTime.tryParse('${value}T00:00:00Z') : null);
    final wall = nepalWallClock(DateTime.now());
    final today = DateTime.utc(wall.year, wall.month, wall.day);
    if (day == null || day.isBefore(BsDay.first.ad!) || day.isAfter(today) ||
        day.isAfter(BsDay.last.ad!)) {
      throw FormatException(context.launchText(
          ne: 'उपलब्ध पात्रोबाट आज वा अघिको पूरा जन्म मिति छान्नुहोस्।',
          en: 'Choose a whole birth date within the available calendar, up to today.'));
    }
    return {_editCalendar == 'BS' ? 'birthDateBs' : 'birthDateAd': value};
  }

  /// Under 18, or not surely 18: a year alone leaves the last one open.
  bool get _maybeUnder18 {
    final text = (_additionBirthChoice == 'year' ? _additionYear : _editBirth)
        .text
        .trim()
        .replaceAllMapped(RegExp('[०-९]'), (m) => '०१२३४५६७८९'.indexOf(m[0]!).toString());
    final year = RegExp(r'^\d{4}').stringMatch(text);
    final now = _additionBirthChoice == 'date' && _editCalendar == 'AD'
        ? nepalWallClock(DateTime.now()).year
        : BsDay.today()?.year;
    if (year == null || now == null || _additionBirthChoice == 'unknown') return false;
    final age = now - int.parse(year);
    return age >= 0 && age <= 18;
  }

  List<Widget> _additionBirthFields(bool enabled) {
    final copy = context.launchText;
    return [
      FamilyChoice<String>(
        key: const ValueKey('addition-birth'),
        label: copy(ne: 'जन्म कहिले? (ऐच्छिक)', en: 'When were they born? (optional)'),
        options: {
          'date': copy(ne: 'मिति थाहा छ', en: 'I know the date'),
          'year': copy(ne: 'साल मात्र थाहा छ', en: 'Only the year'),
          'unknown': copy(ne: 'थाहा छैन', en: 'Not sure'),
        },
        value: _additionBirthChoice,
        onChanged: enabled
            ? (value) => setState(() {
                _additionBirthChoice = value;
                _editBirth.clear();
                _additionYear.clear();
                _editCalendar = 'BS';
              })
            : null,
      ),
      if (_additionBirthChoice == 'date') ..._birthFields(context, enabled),
      if (_additionBirthChoice == 'year') ...[
        _field('addition-birth-year-input', _additionYear,
            copy(ne: 'जन्म साल (वि.सं.)', en: 'Birth year (BS)'),
            hint: copy(ne: 'जस्तै २०४०', en: 'For example 2040'),
            keyboard: TextInputType.number),
        ValueListenableBuilder<TextEditingValue>(valueListenable: _additionYear,
            builder: (context, value, _) => Text(value.text.isEmpty ? '' : _yearError() ?? '',
                key: const ValueKey('addition-year-error'))),
      ],
      // Said only when it may be about a child; nobody adds a parent under 18.
      if (!_addingParent)
        ListenableBuilder(
          listenable: Listenable.merge([_additionYear, _editBirth]),
          builder: (context, _) => _maybeUnder18
              ? Text(
                  copy(ne: '१८ वर्ष नपुगेकाको विवरण सुरक्षित राखिन्छ।',
                      en: 'Details of people under 18 are kept protected.'),
                  key: const ValueKey('addition-under-18'))
              : const SizedBox.shrink(),
        ),
      const SizedBox(height: 16),
    ];
  }

  final _birthPlaceController = TextEditingController();
  final _occupationController = TextEditingController();
  final _addressController = TextEditingController();
  final _reasonController = TextEditingController();
  bool _submitting = false;
  String? _message;
  String? _clientRequestId;
  String? _attemptFingerprint;
  bool _isSuccess = false;

  /// Whom the next person is added to. It moves on to somebody just added, so
  /// several can be added in one sitting.
  late String? _waitsFor = widget.waitsForId;
  late String _ontoName = widget.personName;

  /// Everything this member has waiting, read again after each addition.
  WaitingAdditions _waiting = WaitingAdditions.none;
  WaitingAddition? _added;
  bool _addedNew = false;

  /// Parents the tree already shows for the person this page is about. Two
  /// until it is known, so a third is never offered.
  int _parents = 2;
  String _addedName = '';

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    for (final c in [
      _nepaliName,
      _englishName,
      _deathDate,
      _deathYear,
      _spouseNepaliName,
      _spouseEnglishName,
      _parentNepaliName,
      _parentEnglishName,
      _editNepali,
      _editEnglish,
      _editBirth,
    ]) {
      c.dispose();
    }
    _additionYear.dispose();
    _parentSelection.query.dispose();
    _spouseSelection.query.dispose();
    _birthPlaceController.dispose();
    _occupationController.dispose();
    _addressController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickDeathDateBs() async {
    if (!_current || _submitting || _isSuccess || _uploadingEvidence) {
      return;
    }
    final copy = context.launchText;
    final nepalNow = nepalWallClock(DateTime.now());
    final today = DateTime.utc(nepalNow.year, nepalNow.month, nepalNow.day);
    final tableFirst = BsDay.first.ad!;
    final tableLast = BsDay.last.ad!;
    final last = today.isAfter(tableLast)
        ? tableLast
        : today.isBefore(tableFirst)
            ? tableFirst
            : today;
    final picked = await showFamilyDatePicker(
      context,
      initial: BsDay.parse(_deathDate.text)?.ad,
      first: tableFirst,
      last: last,
      startInBs: true,
      startWithYear: true,
      title: copy(
        ne: 'मृत्यु मिति वि.सं. छान्नुहोस्',
        en: 'Choose death date (BS)',
      ),
    );
    if (!_current || _submitting || _isSuccess || picked == null) {
      return;
    }
    final bs = picked.bs ?? BsDay.fromAd(picked.ad);
    if (bs == null) return;
    setState(() {
      _deathDate.text = bs.iso;
    });
  }

  final _messageKey = GlobalKey();

  /// What went wrong stands above the button, never under the edge.
  void _showMessage() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _messageKey.currentContext;
        if (!mounted || box == null) return;
        Scrollable.ensureVisible(box,
            alignment: .5,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      });

  /// Who has to confirm the one just added. The page says so without it too.
  Future<void> _loadAdded(Object? id) async {
    try {
      final waiting = await _api.myWaitingAdditions();
      if (!_current || !_isSuccess) return;
      setState(() {
        _waiting = waiting;
        _added = waiting.byId('$id');
      });
      if (_changeType != 'ADD_PARENT' || _waitsFor != null) return;
      final person = await _api.getPerson(widget.personId);
      if (_current) setState(() => _parents = person.parents.length);
    } catch (_) {}
  }

  Future<void> _submitChangeRequest() async {
    if (!_current || _submitting || _isSuccess || _uploadingEvidence) {
      return;
    }
    // Only a passing must say how it is known; adding family needs no essay.
    final reason = _reasonController.text.trim();
    if (reason.isEmpty && _changeType == 'RECORD_DEATH') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(context.launchText(
          ne: 'यो कसरी थाहा भयो, छोटकरीमा लेख्नुहोस्।',
          en: 'Please write how you know this.',
        ))),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _message = null;
    });

    final copy = context.launchText;
    try {
      Map<String, dynamic> proposedChanges;
      if (_changeType == 'ADD_CHILD') {
        if (_addingSibling) {
          if (_nepaliName.text.trim().isEmpty ||
              !{'MALE', 'FEMALE', 'OTHER'}.contains(_childGender) ||
              !{'LIVING', 'DECEASED', 'UNKNOWN'}
                  .contains(_childLivingStatus)) {
            throw FormatException(
              copy(
                ne: 'दाजुभाइ वा दिदीबहिनीको नाम लेखेर लिङ्ग र जीवित छन् कि छैनन् छान्नुहोस्।',
                en: 'Write the brother or sister’s name, then choose gender and whether they are living.',
              ),
            );
          }
          proposedChanges = {
            'primaryNameNepali': _nepaliName.text.trim(),
            if (_englishName.text.trim().isNotEmpty)
              'primaryNameEnglish': _englishName.text.trim(),
            'gender': _childGender,
            'livingStatus': _childLivingStatus,
          };
        } else {
          if (_nepaliName.text.trim().isEmpty || _childGender == null ||
              !{'LIVING', 'DECEASED', 'UNKNOWN'}.contains(_childLivingStatus)) {
            throw FormatException(
              copy(
                ne: 'सन्तानको नाम लेखेर लिङ्ग र जीवित छन् कि छैनन् छान्नुहोस्।',
                en: 'Write the child’s name, then choose gender and whether they are living.',
              ),
            );
          }
          proposedChanges = {
            'primaryNameNepali': _nepaliName.text.trim(),
            if (_englishName.text.trim().isNotEmpty)
              'primaryNameEnglish': _englishName.text.trim(),
            'gender': _childGender,
            'livingStatus': _childLivingStatus,
          };
        }
        if (_waitsFor == null &&
            _recordedSpouses.any((s) => s.targetPersonId == _secondParent)) {
          proposedChanges['secondParentPersonId'] = _secondParent;
        }
      } else if ((_changeType == 'ADD_SPOUSE' || _addingParent) &&
          _relativeSelection.existing) {
        final selected = _relativeSelection.selected;
        if (selected == null ||
            selected.id.isEmpty ||
            selected.id == widget.personId) {
          throw FormatException(
            copy(
              ne: 'खोजीबाट सम्बन्धित व्यक्ति छान्नुहोस्',
              en: 'Select an existing person from search',
            ),
          );
        }
        proposedChanges = {
          _addingParent ? 'parentPersonId' : 'spousePersonId': selected.id,
        };
      } else if (_changeType == 'ADD_SPOUSE' || _addingParent) {
        if (_relativeNepaliName.text.trim().isEmpty ||
            !{'MALE', 'FEMALE', 'OTHER', 'UNKNOWN'}.contains(_relativeGender) ||
            !{
              'LIVING',
              'DECEASED',
              'UNKNOWN',
            }.contains(_relativeLivingStatus)) {
          throw FormatException(
            _addingParent
                ? copy(
                    ne: 'नाम लेखेर लिङ्ग र जीवित छन् कि छैनन् छान्नुहोस्।',
                    en: 'Write the name, then choose gender and whether they are living.',
                  )
                : copy(
                    ne: 'नाम लेखेर लिङ्ग र जीवित छन् कि छैनन् छान्नुहोस्।',
                    en: 'Write the name, then choose gender and whether they are living.',
                  ),
          );
        }
        proposedChanges = {
          'primaryNameNepali': _relativeNepaliName.text.trim(),
          if (_relativeEnglishName.text.trim().isNotEmpty)
            'primaryNameEnglish': _relativeEnglishName.text.trim(),
          'gender': _relativeGender,
          'livingStatus': _relativeLivingStatus,
        };
      } else if (_changeType == 'RECORD_DEATH') {
        final date = _deathDate.text.trim(), year = _deathYear.text.trim();
        if (date.isNotEmpty &&
                !RegExp(r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[0-2])$')
                    .hasMatch(date) ||
            year.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(year)) {
          throw FormatException(
            copy(
              ne: 'पात्रोबाट मिति छान्नुहोस् वा चार अङ्कको वर्ष मात्र लेख्नुहोस्।',
              en: 'Pick the date from the calendar, or write only the four-digit year.',
            ),
          );
        }
        proposedChanges = {
          if (date.isNotEmpty) 'deathDateBs': date,
          if (year.isNotEmpty) 'deathYearBs': int.parse(year),
        };
      } else {
        final birth = _editBirth.text.trim();
        if (birth.isNotEmpty && !validBirthDate(birth, _editCalendar)) {
          throw FormatException(copy(
            ne: 'पूरा जन्म मिति लेख्नुहोस्: साल महिना दिन।',
            en: 'Write the whole birth date: year, month and day.',
          ));
        }
        final recorded = widget.recordedBirth;
        if (recorded != null &&
            (birth.isEmpty ||
                birth == recorded.value &&
                    (_editCalendar == 'BS') == recorded.bs)) {
          throw FormatException(copy(
            ne: 'सही जन्म मिति लेख्नुहोस्।',
            en: 'Write the right birth date.',
          ));
        }
        var nepali = _editNepali.text.trim(),
            english = _editEnglish.text.trim();
        if (widget.recordedName case final name?) {
          // Only what is different is asked for.
          if (nepali == name.nepali.trim()) nepali = '';
          if (english == name.english.trim()) english = '';
          if (nepali.isEmpty && english.isEmpty) {
            throw FormatException(copy(
              ne: 'सही नाम लेख्नुहोस्।',
              en: 'Write the right name.',
            ));
          }
        }
        if (_birthPlaceController.text.trim().isEmpty &&
            _occupationController.text.trim().isEmpty &&
            _addressController.text.trim().isEmpty &&
            nepali.isEmpty &&
            english.isEmpty &&
            birth.isEmpty &&
            _editGender == null) {
          throw FormatException(copy(
            ne: 'सच्याउनुपर्ने विवरण लेख्नुहोस्।',
            en: 'Write what should be changed.',
          ));
        }
        proposedChanges = {
          if (nepali.isNotEmpty) 'primaryNameNepali': nepali,
          if (english.isNotEmpty) 'primaryNameEnglish': english,
          if (_editGender != null) 'gender': _editGender,
          if (birth.isNotEmpty)
            _editCalendar == 'BS' ? 'birthDateBs' : 'birthDateAd': birth,
          if (_birthPlaceController.text.trim().isNotEmpty)
            'birthPlace': _birthPlaceController.text.trim(),
          if (_occupationController.text.trim().isNotEmpty)
            'occupation': _occupationController.text.trim(),
          if (_addressController.text.trim().isNotEmpty)
            'currentAddress': _addressController.text.trim(),
        };
      }

      if (_newAddition) proposedChanges.addAll(_additionBirthFacts());

      if (_changeType == 'RECORD_DEATH') {
        final name = widget.personName;
        final date = proposedChanges['deathDateBs'] as String?;
        final year = proposedChanges['deathYearBs'] as int?;
        final when = birthDateWords(context, bs: date, yearBs: year) ??
            copy(ne: 'मिति थाहा छैन।', en: 'Date not known.');
        final yes = await showDialog<bool>(
          context: context,
          builder: (dialog) => AppDialog(
            scrollable: true,
            title: Text(copy(ne: 'मृत्यु विवरण', en: 'Record a passing'),
                textScaler: MediaQuery.textScalerOf(dialog).clamp(maxScaleFactor: 1.3)),
            content: Text(copy(
                ne: '$name\n$when\n\nव्यवस्थापकले स्वीकृत गरेपछि मात्र वंशवृक्षमा राखिन्छ। त्यसअघि ‘मेरा अनुरोधहरू’ बाट फिर्ता लिन सक्नुहुन्छ।',
                en: '$name\n$when\n\nThe family tree changes only after an admin approves. Until then you can withdraw this in My requests.')),
            actions: [
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                FilledButton(
                  key: const ValueKey('passing-send-for-review'),
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(copy(ne: 'जाँच्न पठाउनुहोस्', en: 'Send for review'), textAlign: TextAlign.center)),
                TextButton(onPressed: () => Navigator.pop(dialog, false),
                  child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
              ]),
            ],
          ),
        );
        if (yes != true || !_current) return;
      }

      final effectiveReason = reason.isEmpty
          ? copy(ne: 'टिप्पणी दिइएको छैन।', en: 'No note was given.')
          : reason;
      final evidenceIds = _evidence.keys.toList()..sort();
      final fingerprint = jsonEncode({
        'type': _changeType,
        'target': widget.personId,
        'waitsFor': _waitsFor,
        'changes': proposedChanges,
        'reason': effectiveReason,
        'evidence': evidenceIds,
      });
      if (_attemptFingerprint != fingerprint) {
        _attemptFingerprint = fingerprint;
        _clientRequestId = communityUploadId();
      }

      final sent = await widget.apiService.submitChangeRequest(
        targetPersonId: widget.personId,
        waitsForRequestId: _waitsFor,
        type: _changeType,
        proposedChanges: proposedChanges,
        reason: effectiveReason,
        evidenceAssetIds: evidenceIds,
        clientRequestId: _clientRequestId,
      );

      if (!mounted ||
          _expired ||
          widget.apiService.pushSessionGeneration != _session) {
        return;
      }
      _clientRequestId = null;
      _attemptFingerprint = null;
      final nepali = proposedChanges['primaryNameNepali'] as String? ?? '';
      final english = proposedChanges['primaryNameEnglish'] as String? ?? '';
      setState(() {
        _isSuccess = true;
        _added = null;
        _addedNew = _changeType.startsWith('ADD_') && sent['id'] is String &&
            (nepali.isNotEmpty || english.isNotEmpty);
        _addedName = context.usesNepali || english.isEmpty ? nepali : english;
        _sentId = sent['id'] is String ? sent['id'] as String : null;
        // A founder who is alone: it is in the tree already.
        _sentRoute = sent['status'] == 'APPROVED'
            ? 'ADDED'
            : sent['confirmation'] as String?;
        _sentSimilar = sent['similarPersonExists'] == true;
        _sentNeedsBirthDate =
            sent['confirmationReason'] == 'REQUESTER_BIRTH_DATE_MISSING';
        _message = null;
      });
      if (_addedNew) await _loadAdded(sent['id']);
    } catch (e) {
      if (!mounted ||
          _expired ||
          widget.apiService.pushSessionGeneration != _session) {
        return;
      }
      setState(() {
        _isSuccess = false;
        // Our own checks already speak plainly.
        _message = e is FormatException
            ? e.message
            : friendlyError(e, nepali: context.usesNepali);
      });
      _showMessage();
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  Future<void> _chooseEvidence() async {
    if (!_canEditEvidence || !_evidenceNotice || _evidence.length >= 5) {
      return;
    }
    final category = _evidenceType;
    setState(() {
      _uploadingEvidence = true;
      _evidenceErrorKey = null;
    });
    try {
      final file = await _picker.invokeMapMethod<String, dynamic>(
        'pickProfile',
      );
      if (!_current || file == null) return;
      final mimeType = file['mimeType'];
      final data = file['dataBase64'];
      if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(mimeType) ||
          data is! String ||
          data.isEmpty ||
          data.length > 13981016) {
        throw const FormatException('Invalid evidence image');
      }
      final result = await _api.requestJson(
        '/me/claim-evidence',
        method: 'POST',
        data: {
          'mimeType': mimeType,
          'dataBase64': data,
          'documentType': category,
          'evidenceNoticeAccepted': true,
        },
      );
      if (!_current) return;
      if (result is! Map ||
          result['quarantineStatus'] != 'CLEAN' ||
          result['mediaAssetId'] is! String ||
          (result['mediaAssetId'] as String).isEmpty) {
        throw const FormatException('Evidence upload was not confirmed');
      }
      setState(() => _evidence[result['mediaAssetId'] as String] = category);
    } catch (_) {
      if (_current) {
        setState(() => _evidenceErrorKey = 'uploadFailed');
      }
    } finally {
      if (_current) setState(() => _uploadingEvidence = false);
    }
  }

  List<Widget> _evidenceFields(BuildContext context) {
    final labels = claimLabels(nepali: context.usesNepali);
    final evidenceTypes = _evidenceTypes(context);
    return [
      const SizedBox(height: 16),
      Text(labels['notice']!),
      CheckboxListTile(
        key: const ValueKey('proposal-evidence-notice'),
        value: _evidenceNotice,
        onChanged: _canEditEvidence
            ? (value) {
                if (!_canEditEvidence) return;
                setState(() {
                  _evidenceNotice = value ?? false;
                  if (!_evidenceNotice) _evidence.clear();
                });
              }
            : null,
        title: Text(labels['noticeCheck']!),
      ),
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: _evidenceType,
        decoration: InputDecoration(labelText: labels['evidenceCategory']),
        items: [
          for (final entry in evidenceTypes.entries)
            DropdownMenuItem(
              value: entry.key,
              child: Text(entry.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _canEditEvidence
            ? (value) {
                if (_canEditEvidence && value != null) {
                  setState(() => _evidenceType = value);
                }
              }
            : null,
      ),
      OutlinedButton(
        key: const ValueKey('proposal-evidence-upload'),
        onPressed: _canEditEvidence && _evidenceNotice && _evidence.length < 5
            ? _chooseEvidence
            : null,
        child: Text(labels['upload']!),
      ),
      if (_uploadingEvidence) const BusyLine(),
      if (_evidenceErrorKey != null)
        Semantics(liveRegion: true, child: Text(labels[_evidenceErrorKey]!)),
      for (final entry in _evidence.entries)
        ListTile(
          title: Text(evidenceTypes[entry.value]!),
          trailing: IconButton(
            tooltip: labels['remove'],
            icon: const AppIcon(AppGlyph.removeCircle),
            onPressed: _canEditEvidence
                ? () {
                    if (_canEditEvidence) {
                      setState(() => _evidence.remove(entry.key));
                    }
                  }
                : null,
          ),
        ),
    ];
  }

  bool _canUseSelection(_RelativeSelectionDraft draft, int revision) =>
      mounted &&
      !_expired &&
      !_submitting &&
      !_isSuccess &&
      widget.apiService.pushSessionGeneration == _session &&
      (_changeType == 'ADD_PARENT' || _changeType == 'ADD_SPOUSE') &&
      identical(draft, _relativeSelection) &&
      draft.existing &&
      draft.revision == revision;

  Future<void> _searchRelative(
      _RelativeSelectionDraft draft, int revision) async {
    if (!_canUseSelection(draft, revision) || draft.searching) return;
    final copy = context.launchText;
    final query = draft.query.text.trim();
    if (query.isEmpty) {
      setState(
        () => draft.message = copy(
          ne: 'खोजीका लागि नाम लेख्नुहोस्',
          en: 'Enter a name to search',
        ),
      );
      return;
    }
    setState(() {
      draft.searching = true;
      draft.selected = null;
      draft.results = [];
      draft.message = null;
    });
    final noMatchMsg = copy(
      ne: 'व्यक्ति भेटिएन; नाम मिलाएर फेरि खोज्नुहोस्',
      en: 'No matching person; refine the name and search again',
    );
    final failedMsg = copy(
      ne: 'खोजी असफल भयो; फेरि प्रयास गर्नुहोस्',
      en: 'Search failed; try again',
    );
    try {
      final results = await widget.apiService.searchPersons(query: query);
      if (!_canUseSelection(draft, revision)) return;
      setState(() {
        draft.results = results
            .where(
              (person) =>
                  person.id.isNotEmpty &&
                  person.id != widget.personId &&
                  !person.isArchived,
            )
            .toList();
        if (draft.results.isEmpty) {
          draft.message = noMatchMsg;
        }
      });
    } catch (_) {
      if (!_canUseSelection(draft, revision)) return;
      setState(() => draft.message = failedMsg);
    } finally {
      if (_canUseSelection(draft, revision)) {
        setState(() => draft.searching = false);
      }
    }
  }

  String _relativeDescription(BuildContext context, PersonSummary person) => [
        if (person.secondaryName(context.usesNepali) case final other?) other,
        if (person.branchDisplayName(context.usesNepali) case final branch?) branch,
        if (person.generation != null)
          context.launchText(
              ne: 'पुस्ता ${localDigits('${person.generation}', nepali: true)}',
              en: 'Generation ${person.generation}'),
      ].join(' · ');

  List<Widget> _existingRelativeFields(BuildContext context) {
    final copy = context.launchText;
    final usesNepali = context.usesNepali;
    final draft = _relativeSelection;
    final revision = draft.revision;
    final enabled = !_submitting && !_isSuccess;
    return [
      TextField(
        key: ValueKey('$_relativeKey-person-query'),
        controller: draft.query,
        enabled: enabled,
        maxLength: 100,
        decoration: InputDecoration(
          labelText: copy(
            ne: 'व्यक्तिको नाम खोज्नुहोस्',
            en: 'Search person name',
          ),
        ),
        onChanged: (_) {
          if (!_canUseSelection(draft, revision)) return;
          setState(() {
            draft.invalidateSearch();
            draft.selected = null;
          });
        },
      ),
      TextButton.icon(style: context.redWords, 
        key: ValueKey('$_relativeKey-person-search'),
        onPressed: !enabled || draft.searching
            ? null
            : () => _searchRelative(draft, revision),
        icon: const AppIcon(AppGlyph.search),
        label: Text(
          draft.searching
              ? copy(ne: 'खोज्दै...', en: 'Searching...')
              : copy(ne: 'खोज्नुहोस्', en: 'Search'),
        ),
      ),
      if (draft.message != null)
        Semantics(liveRegion: true, child: Text(draft.message!)),
      if (draft.selected != null)
        ListTile(
          key: ValueKey('$_relativeKey-person-selected'),
          leading: const AppIcon(AppGlyph.done),
          title: Text(
            '${copy(ne: 'छानिएको व्यक्ति', en: 'Selected')}: ${draft.selected!.displayName(usesNepali)}',
          ),
          subtitle: Text(_relativeDescription(context, draft.selected!)),
          trailing: IconButton(
            tooltip: copy(ne: 'छनोट हटाउनुहोस्', en: 'Clear selection'),
            onPressed: !enabled
                ? null
                : () {
                    if (!_canUseSelection(draft, revision)) return;
                    setState(() {
                      draft.invalidateSearch();
                      draft.selected = null;
                    });
                  },
            icon: const AppIcon(AppGlyph.close),
          ),
        ),
      for (final person in draft.results)
        ListTile(
          key: ValueKey('$_relativeKey-person-result-${person.id}'),
          title: Text(person.displayName(usesNepali)),
          subtitle: Text(_relativeDescription(context, person)),
          trailing: const AppIcon(AppGlyph.addPerson),
          onTap: !enabled
              ? null
              : () {
                  if (!_canUseSelection(draft, revision) ||
                      !draft.results.any((result) => result.id == person.id)) {
                    return;
                  }
                  setState(() {
                    draft.selected = person;
                    draft.invalidateSearch();
                  });
                },
        ),
    ];
  }

  Map<String, String> _genders(BuildContext context, {bool unknown = true}) => {
        'MALE': context.launchText(ne: 'पुरुष', en: 'Male'),
        'FEMALE': context.launchText(ne: 'महिला', en: 'Female'),
        'OTHER': context.launchText(ne: 'अन्य', en: 'Other'),
        if (unknown) 'UNKNOWN': context.launchText(ne: 'अज्ञात', en: 'Unknown'),
      };

  void _addAnother() => setState(() {
        _additionBirthChoice = null;
        _additionYear.clear();
        for (final controller in [
          _nepaliName,
          _englishName,
          _deathDate,
          _deathYear,
          _spouseNepaliName,
          _spouseEnglishName,
          _parentNepaliName,
          _parentEnglishName,
          _editNepali,
          _editEnglish,
          _editBirth,
          _birthPlaceController,
          _occupationController,
          _addressController,
          _reasonController,
        ]) {
          controller.clear();
        }
        _parentSelection.clear();
        _spouseSelection.clear();
        _childGender = null;
        _childLivingStatus = null;
        _secondParent = null;
        _parentGender = null;
        _parentLivingStatus = null;
        _spouseGender = null;
        _spouseLivingStatus = null;
        _evidence.clear();
        _editGender = null;
        _isSuccess = false;
        // A husband or wife added a moment ago is asked about too.
        if (_changeType == 'ADD_CHILD' && _waitsFor == null) _loadSpouses();
      });

  /// Clears the form and goes on with [type]: for the one just added, or for
  /// the same person as before.
  void _addNext(String type, {required bool toAdded}) {
    final id = _sentId;
    if (!_current || toAdded && id == null) return;
    if (toAdded) {
      _waitsFor = id;
      _ontoName = _addedName;
    }
    _changeType = type;
    _addAnother();
  }

  /// "Added. Waiting for Hari. Add another?"
  Widget _addedPage(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final added = _added;
    final name = _addedName;
    final own = _waitsFor == null && _ontoName.isEmpty;
    // Two birth parents at most, counting those still waiting.
    final parents = _changeType != 'ADD_PARENT'
        ? 2
        : (_waitsFor == null ? _parents : 0) +
            (_waitsFor == null
                    ? _waiting.on(widget.personId)
                    : _waiting.onWaiting(_waitsFor!))
                .where((item) => item.type == 'ADD_PARENT')
                .length;
    Widget next(String key, AppGlyph icon, String label, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: OutlinedButton.icon(
            key: ValueKey(key),
            style: OutlinedButton.styleFrom(
                alignment: AlignmentDirectional.centerStart,
                minimumSize: const Size.fromHeight(52)),
            onPressed: onTap,
            icon: AppIcon(icon),
            label: Text(label),
          ),
        );
    final atOnce = _sentRoute == 'ADDED';
    return ListView(
      padding: pageInsets(context, const EdgeInsets.fromLTRB(24, 32, 24, 24)),
      children: [
        Center(
            child: atOnce
                ? HeritageAvatar(name: name, size: 88)
                : WaitingFace(name: name, size: 88)),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(
              atOnce
                  ? copy(ne: '$name थपियो', en: '$name is added')
                  : copy(ne: '$name पठाइयो', en: '$name is sent'),
              textAlign: TextAlign.center,
              style: theme.headlineSmall),
        ),
        const SizedBox(height: 8),
        if (!atOnce && (added != null || _sentRoute != null))
          Text(
            added != null
                ? waitingLine(context, added, _waiting)
                : _sentRoute == 'FIRST'
                    ? copy(ne: '$_ontoName थपिएपछि', en: 'After $_ontoName is added')
                    : _sentRoute == 'RELATIVE'
                        ? copy(ne: 'नातेदारको पुष्टि बाँकी', en: 'Waiting for a relative')
                        : copy(
                            ne: 'परिवारको व्यवस्थापकले हेर्न बाँकी',
                            en: 'Waiting for a family admin'),
            key: const ValueKey('added-waiting-for'),
            textAlign: TextAlign.center,
            style: theme.titleMedium,
          ),
        const SizedBox(height: 8),
        Text(
          atOnce
              ? copy(
                  ne: 'वंशवृक्षमा देखिन थालिसक्यो।',
                  en: 'They show in your tree now.')
              : _sentNeedsBirthDate
              ? copy(
                  ne: 'आफ्नो जन्म मिति थप्नुहोस्, अनि तपाईंका नातेदारले नै यो पुष्टि गर्न सक्छन्।',
                  en: 'Add your birth date, and your relatives can confirm it themselves.')
              : _sentSimilar
                  ? copy(
                      ne: 'यस्तै नामको व्यक्ति वंशवृक्षमा पहिल्यै हुनुहुन्छ। त्यसैले यो व्यवस्थापकले जाँच्नेछन्।',
                      en: 'A similar person is already in the tree, so an admin will check this first.')
                  : copy(
                      ne: 'त्यतिन्जेल तपाईंको वंशवृक्षमा थोप्ले घेराभित्र देखिन्छ। पुष्टि गर्ने नातेदार र व्यवस्थापकले मात्र अनुरोध देख्छन्।',
                      en: 'Until then they show in your tree in a dotted ring. Only relatives who can confirm, and admins, see the request.'),
          textAlign: TextAlign.center,
          style: theme.bodyLarge,
        ),
        const SizedBox(height: 24),
        if (_sentNeedsBirthDate) ...[
          FilledButton(
            key: const ValueKey('proposal-add-birth-date'),
            onPressed: _openBirthDate,
            child: Text(copy(ne: 'जन्म मिति थप्नुहोस्', en: 'Add my birth date'),
                textAlign: TextAlign.center),
          ),
          const SizedBox(height: 20),
        ],
        Text(copy(ne: 'अर्को थप्ने?', en: 'Add another?'),
            style: theme.titleLarge),
        const SizedBox(height: 12),
        if (parents < 2)
          next(
              'next-other-parent',
              AppGlyph.up,
              own
                  ? copy(ne: 'मेरा आमाबुबा मध्ये अर्को', en: 'My other parent')
                  : copy(
                      ne: '$_ontoNameका आमाबुबा मध्ये अर्को',
                      en: 'The other parent of $_ontoName'),
              () => _addNext('ADD_PARENT', toAdded: false)),
        if (!atOnce)
        next(
            'next-parent',
            AppGlyph.up,
            copy(ne: '$nameका आमाबुबा', en: 'Parent of $name'),
            () => _addNext('ADD_PARENT', toAdded: true)),
        if (!atOnce)
        next(
            'next-spouse',
            AppGlyph.heart,
            copy(ne: '$nameको जीवनसाथी', en: 'Spouse of $name'),
            () => _addNext('ADD_SPOUSE', toAdded: true)),
        if (!atOnce)
        next(
            'next-child',
            AppGlyph.down,
            copy(ne: '$nameको सन्तान', en: 'Child of $name'),
            () => _addNext('ADD_CHILD', toAdded: true)),
        if (_changeType == 'ADD_CHILD')
          next(
              'proposal-add-another',
              _addingSibling ? AppGlyph.people : AppGlyph.down,
              _addingSibling
                  ? (_siblingName.isEmpty
                      ? copy(
                          ne: 'अर्को दाजुभाइ वा दिदीबहिनी',
                          en: 'Another brother or sister')
                      : copy(
                          ne: '$_siblingNameका अर्को दाजुभाइ वा दिदीबहिनी',
                          en: 'Another brother or sister of $_siblingName'))
                  : own
                      ? copy(
                          ne: 'मेरो अर्को सन्तान', en: 'Another child of mine')
                      : copy(
                          ne: '$_ontoNameको अर्को सन्तान',
                          en: 'Another child of $_ontoName'),
              () => _addNext('ADD_CHILD', toAdded: false)),
        const SizedBox(height: 6),
        FilledButton(
          key: const ValueKey('proposal-done'),
          onPressed: () => Navigator.maybePop(context),
          child: Text(copy(ne: 'सकियो', en: 'Done')),
        ),
        if (!atOnce)
        TextButton(style: context.redWords, 
          onPressed: _openRequests,
          child: Text(
              copy(ne: 'मेरा अनुरोधहरू हेर्नुहोस्', en: 'See my requests')),
        ),
      ],
    );
  }

  void _openBirthDate() => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => MyBirthDateScreen(api: widget.apiService)));

  Widget _sent(BuildContext context) {
    if (_addedNew) return _addedPage(context);
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return ListView(
      padding: pageInsets(context, const EdgeInsets.fromLTRB(24, 48, 24, 24)),
      children: [
        AppIcon(AppGlyph.done,
            size: 64, color: context.colors.green),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(
              _sentRoute == 'ADDED'
                  ? _changeType == 'EDIT_PERSON'
                      ? copy(ne: 'सच्याइयो', en: 'Corrected')
                      : copy(ne: 'थपियो', en: 'Added')
                  : copy(ne: 'पठाइयो', en: 'Sent'),
              textAlign: TextAlign.center, style: theme.headlineSmall),
        ),
        const SizedBox(height: 8),
        Text(
          _sentRoute == 'ADDED'
              ? copy(
                  ne: 'वंशवृक्षमा देखिन थालिसक्यो।',
                  en: 'It shows in your tree now.')
              : _sentNeedsBirthDate
              ? copy(
                  ne: 'आफ्नो जन्म मिति थप्नुहोस्, अनि तपाईंका नातेदारले नै यो पुष्टि गर्न सक्छन्।',
                  en: 'Add your birth date, and your relatives can confirm it themselves.')
              : _sentSimilar
              ? copy(
                  ne: 'यस्तै नामको व्यक्ति वंशवृक्षमा पहिल्यै हुनुहुन्छ। त्यसैले यो व्यवस्थापकले जाँच्नेछन्।',
                  en: 'A similar person is already in the tree, so an admin will check this first.')
              : _sentRoute == 'RELATIVE'
                  ? copy(
                      ne: 'नजिकका नातेदार वा व्यवस्थापकको निर्णय बाँकी छ। स्वीकृत भएमा मात्र वंशवृक्ष बदलिन्छ।',
                      en: 'Waiting for a close relative or admin to decide. The tree changes only if approved.')
                  : copy(
                      ne: 'व्यवस्थापकले जाँच्न बाँकी छ। स्वीकृत भएमा मात्र वंशवृक्ष बदलिन्छ।',
                      en: 'Waiting for an admin to check. The tree changes only if approved.'),
          textAlign: TextAlign.center,
          style: theme.bodyLarge,
        ),
        const SizedBox(height: 28),
        if (_sentNeedsBirthDate) ...[
          FilledButton(
            key: const ValueKey('proposal-add-birth-date'),
            onPressed: _openBirthDate,
            child: Text(copy(ne: 'जन्म मिति थप्नुहोस्', en: 'Add my birth date'),
                textAlign: TextAlign.center),
          ),
          const SizedBox(height: 10),
        ],
        FilledButton(
          key: const ValueKey('proposal-add-another'),
          onPressed: _addAnother,
          child: Text(copy(ne: 'अर्को थप्नुहोस्', en: 'Add another')),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          key: const ValueKey('proposal-done'),
          onPressed: () => Navigator.maybePop(context),
          child: Text(copy(ne: 'सकियो', en: 'Done')),
        ),
        TextButton(style: context.redWords, 
          onPressed: _openRequests,
          child: Text(
              copy(ne: 'मेरा अनुरोधहरू हेर्नुहोस्', en: 'See my requests')),
        ),
      ],
    );
  }

  void _openRequests() => Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => MyChangeRequestsScreen(api: widget.apiService)),
      );

  Widget _field(String? key, TextEditingController controller, String label,
          {Widget? suffix, TextInputType? keyboard, String? hint,
          List<TextInputFormatter>? formatters, bool bs = true, int maxLines = 1,
          int? maxLength}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          ExcludeSemantics(child: Text(label)),
          const SizedBox(height: 6),
          Semantics(
          label: label,
          child: TextField(
          key: key == null ? null : ValueKey(key),
          controller: controller,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          enabled: !_submitting,
          keyboardType: keyboard,
          inputFormatters: formatters,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
              // The visible label above can wrap without ellipsis.
              // Large letters: the whole hint, and no room kept once typing.
              hintMaxLines: 3,
              maintainHintSize: false,
              hintText: hint,
              helper: formatters == null
                  ? null
                  : TypedDateWords(controller, bs: bs),
              suffixIcon: suffix),
        )),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final enabled = !_submitting;
    final theme = Theme.of(context).textTheme;
    final message = _message;
    final nepaliNameLabel = copy(ne: 'नेपालीमा नाम', en: 'Name in Nepali');
    final englishNameLabel =
        copy(ne: 'अंग्रेजीमा नाम (ऐच्छिक)', en: 'Name in English (optional)');
    return Scaffold(
      appBar: AppBar(
        title: BarTitle(widget.recordedBirth != null
            ? copy(ne: 'जन्म मिति सच्याउने', en: 'Change birth date')
            : widget.recordedName != null
                ? copy(ne: 'नाम सच्याउने', en: 'Change name')
                : _addingSibling
                    ? copy(
                        ne: 'दाजुभाइ वा दिदीबहिनी थप्नुहोस्',
                        en: 'Add a brother or sister')
                    : copy(ne: 'थप्नुहोस् वा सच्याउनुहोस्', en: 'Add or fix')),
        actions: [
          if (!_expired)
            IconButton(
              tooltip: copy(ne: 'मेरा अनुरोधहरू', en: 'My requests'),
              onPressed: _openRequests,
              icon: const AppIcon(AppGlyph.requests),
            ),
        ],
      ),
      body: _expired
          ? Center(child: Text(copy(ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed')))
          : _isSuccess
              ? _sent(context)
              : SingleChildScrollView(
                  padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        // No name means the member is adding to their own line.
                        _addingSibling
                            ? (_siblingName.isEmpty
                                ? copy(
                                    ne: 'दाजुभाइ वा दिदीबहिनी थप्नुहोस्',
                                    en: 'Add a brother or sister')
                                : copy(
                                    ne: '$_siblingNameका दाजुभाइ वा दिदीबहिनी थप्नुहोस्',
                                    en: 'Add a brother or sister of $_siblingName'))
                            : _ontoName.isEmpty
                                ? copy(ne: 'तपाईंको परिवार', en: 'Your family')
                                : copy(
                                    ne: '$_ontoNameका लागि',
                                    en: 'For $_ontoName'),
                        style: theme.headlineSmall,
                      ),
                      if (_addingSibling && _ontoName.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                              copy(
                                  ne: '$_ontoNameतर्फबाट',
                                  en: 'Through $_ontoName'),
                              key: const ValueKey('sibling-through-parent'),
                              style: theme.bodyMedium),
                        ),
                      if (_waitsFor != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                              copy(
                                  ne: '$_ontoName थपिएपछि मात्र यो व्यक्तिको बारेमा सोधिन्छ।',
                                  en: 'This person is asked about after $_ontoName is added.'),
                              key: const ValueKey('proposal-waits-for'),
                              style: theme.bodyMedium),
                        ),
                      const SizedBox(height: 14),
                      if (widget.recordedBirth case final birth?)
                        ..._birthOnly(context, enabled, birth)
                      else if (widget.recordedName != null)
                        ..._nameFields(context)
                      else if (!_addingSibling)
                        FamilyChoice<String>(
                        key: const ValueKey('proposal-request-type'),
                        label: copy(
                            ne: 'के गर्न चाहनुहुन्छ?',
                            en: 'What would you like to do?'),
                        options: {
                          'ADD_CHILD':
                              copy(ne: 'सन्तान थप्ने', en: 'Add child'),
                          'ADD_PARENT':
                              copy(ne: 'आमाबुबा थप्ने', en: 'Add parent'),
                          'ADD_SPOUSE':
                              copy(ne: 'जीवनसाथी थप्ने', en: 'Add spouse'),
                          if (_waitsFor == null) ...{
                            'EDIT_PERSON':
                                copy(ne: 'विवरण सच्याउने', en: 'Fix details'),
                            'RECORD_DEATH':
                                copy(ne: 'मृत्यु विवरण', en: 'Record a passing'),
                          },
                        },
                        value: _changeType,
                        onChanged: enabled
                            ? (value) => setState(() {
                                  _parentSelection.invalidateSearch();
                                  _spouseSelection.invalidateSearch();
                                  _changeType = value;
                                  if (value == 'ADD_CHILD' && _waitsFor == null) _loadSpouses();
                                  _message = null;
                                })
                            : null,
                      ),
                      if (_changeType == 'EDIT_PERSON' && !_oneThing) ...[
                        _field(null, _birthPlaceController,
                            copy(ne: 'जन्मस्थान', en: 'Birthplace')),
                        _field(null, _occupationController,
                            copy(ne: 'पेशा', en: 'Occupation')),
                        _field('edit-current-address', _addressController,
                            copy(ne: 'हालको ठेगाना', en: 'Current address'),
                            maxLines: 3, maxLength: 255),
                        ..._personFields(context, enabled),
                      ],
                      if (_changeType == 'ADD_CHILD') ...[
                        _field(
                          _addingSibling
                              ? 'sibling-nepali-name'
                              : 'child-nepali-name',
                          _nepaliName,
                          _addingSibling
                              ? copy(
                                  ne: 'दाजुभाइ वा दिदीबहिनीको नेपालीमा नाम',
                                  en: 'Brother or sister’s name in Nepali')
                              : nepaliNameLabel,
                        ),
                        _field(
                          _addingSibling ? 'sibling-english-name' : null,
                          _englishName,
                          _addingSibling
                              ? copy(
                                  ne: 'दाजुभाइ वा दिदीबहिनीको अंग्रेजीमा नाम (ऐच्छिक)',
                                  en: 'Brother or sister’s name in English (optional)')
                              : englishNameLabel,
                        ),
                        if (_waitsFor == null)
                          OtherParentQuestion(
                            spouses: {for (final spouse in _recordedSpouses)
                              spouse.targetPersonId: spouse.person?.displayName(context.usesNepali) ??
                                copy(ne: 'नाम उपलब्ध छैन', en: 'Name unavailable')},
                            value: _secondParent,
                            onChanged: enabled ? (value) => setState(() => _secondParent = value) : null,
                          ),
                        FamilyChoice<String>(
                          key: ValueKey(_addingSibling
                              ? 'sibling-gender'
                              : 'child-gender'),
                          label: copy(ne: 'लिङ्ग', en: 'Gender'),
                          options: _genders(context, unknown: false),
                          value: _childGender,
                          onChanged: enabled
                              ? (value) => setState(() => _childGender = value)
                              : null,
                        ),
                        _livingStatusChoice(
                            context,
                            keyPrefix: _addingSibling ? 'sibling' : 'child',
                            value: _childLivingStatus,
                            enabled: enabled,
                            onChanged: (value) =>
                                setState(() => _childLivingStatus = value),
                          ),
                      ],
                      if (_changeType == 'ADD_SPOUSE' || _addingParent)
                        ..._relativeFields(context, enabled, nepaliNameLabel,
                            englishNameLabel),
                      if (_newAddition) ..._additionBirthFields(enabled),
                      if (_changeType == 'RECORD_DEATH') ...[
                        _field(
                          'death-date-bs',
                          _deathDate,
                          copy(
                              ne: 'मृत्यु मिति (वि.सं.)',
                              en: 'Date of passing (BS)'),
                          hint: dateTypingHint(context, bs: true),
                          keyboard: TextInputType.number,
                          formatters: dateTyping,
                          suffix: IconButton(
                            key: const ValueKey('death-date-bs-pick'),
                            tooltip: copy(
                                ne: 'पात्रोबाट छान्नुहोस्',
                                en: 'Pick from calendar'),
                            icon: const AppIcon(AppGlyph.calendar),
                            onPressed: enabled ? _pickDeathDateBs : null,
                          ),
                        ),
                        _field(
                            'death-year-bs',
                            _deathYear,
                            copy(
                                ne: 'वर्ष मात्र थाहा भए (वि.सं.)',
                                en: 'Only the year, if that is all you know (BS)'),
                            keyboard: TextInputType.number),
                      ],
                      if (!kIsWeb &&
                          _waitsFor == null &&
                          (defaultTargetPlatform == TargetPlatform.android ||
                              defaultTargetPlatform == TargetPlatform.iOS))
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          shape: const Border(),
                          title: Text(
                            '${copy(ne: 'प्रमाण भए थप्नुहोस्', en: 'Proof, if you have any')} · '
                            '${localDigits('${_evidence.length}/5', nepali: context.usesNepali)}',
                          ),
                          children: _evidenceFields(context),
                        ),
                      const SizedBox(height: 8),
                      _field('new-proposal-reason', _reasonController,
                        _changeType == 'RECORD_DEATH'
                          ? copy(ne: 'यो कसरी थाहा भयो?', en: 'How do you know this?')
                          : copy(ne: 'समीक्षकलाई टिप्पणी (ऐच्छिक)', en: 'Note for the reviewer (optional)'),
                        maxLines: 4),
                      if (message != null) ...[
                        const SizedBox(height: 14),
                        Semantics(
                          key: _messageKey,
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: context.colors.softPeach,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(message,
                                style: theme.bodyMedium
                                    ?.copyWith(color: context.colors.accent)),
                          ),
                        ),
                      ],
                      if (_changeType == 'EDIT_PERSON' && !_oneThing)
                        _changeSummary(context),
                      const SizedBox(height: 20),
                      Text(copy(
                        ne: 'यो अनुरोध पुष्टि गर्ने नातेदार वा व्यवस्थापकले हेर्न सक्छन्। स्वीकृत भएमा मात्र परिवारको वंशवृक्ष बदलिन्छ।',
                        en: 'Relatives who can confirm, or admins, can see this request. The family tree changes only if approved.'),
                        key: const ValueKey('proposal-review-explained')),
                      const SizedBox(height: 8),
                      FilledButton(
                        key: const ValueKey('new-proposal-submit'),
                        onPressed: _submitting || _uploadingEvidence
                            ? null
                            : _submitChangeRequest,
                        child: _submitting
                            ? Text(copy(ne: 'पठाउँदैछ…', en: 'Sending…'))
                            : Text(copy(
                                ne: 'जाँच्न पठाउनुहोस्',
                                en: 'Send for review')),
                      ),
                    ],
                  ),
                ),
    );
  }

  Future<void> _pickBirthDate() async {
    final bs = _editCalendar == 'BS';
    final typed = _editBirth.text.trim();
    final day = await showFamilyDatePicker(context,
        initial: bs ? BsDay.parse(typed)?.ad : DateTime.tryParse('${typed}T00:00:00Z'),
        first: DateTime.utc(1913),
        last: DateTime.now().toUtc(),
        startInBs: bs,
        startWithYear: true,
        title: context.launchText(ne: 'जन्म मिति', en: 'Birth date'));
    if (day == null || !_current || _submitting) return;
    setState(() {
      final picked = day.bs;
      _editCalendar = picked == null ? 'AD' : 'BS';
      _editBirth.text = picked?.iso ?? day.ad.toIso8601String().substring(0, 10);
    });
  }

  /// The birth date and nothing else, starting from what is recorded.
  List<Widget> _birthOnly(BuildContext context, bool enabled,
      ({String value, bool bs}) recorded) {
    final copy = context.launchText;
    final words = birthDateWords(context,
            bs: recorded.bs ? recorded.value : null,
            ad: recorded.bs ? null : recorded.value) ??
        recorded.value;
    return [
      Text(copy(ne: 'अहिले: $words', en: 'Now: $words'),
          key: const ValueKey('birth-date-now'),
          style: Theme.of(context).textTheme.bodyLarge),
      const SizedBox(height: 16),
      ..._birthFields(context, enabled),
    ];
  }

  List<Widget> _birthFields(BuildContext context, bool enabled) {
    final copy = context.launchText;
    final bs = _editCalendar == 'BS';
    return [
      FamilyChoice<String>(
        key: const ValueKey('edit-calendar'),
        label: copy(ne: 'जन्म मिति कुन पात्रोमा?', en: 'Birth date in which calendar?'),
        options: {
          'BS': copy(ne: 'वि.सं.', en: 'Nepali (BS)'),
          'AD': copy(ne: 'ई.सं.', en: 'English (AD)'),
        },
        value: _editCalendar,
        onChanged: enabled
            ? (value) => setState(() {
                if (_newAddition && _editCalendar != value) _editBirth.clear();
                _editCalendar = value;
              })
            : null,
      ),
      _field(
        'edit-birth-date',
        _editBirth,
        bs
            ? copy(ne: 'जन्म मिति (वि.सं.)', en: 'Birth date (BS)')
            : copy(ne: 'जन्म मिति (ई.सं.)', en: 'Birth date (AD)'),
        hint: dateTypingHint(context, bs: bs),
        keyboard: TextInputType.number,
        formatters: dateTyping,
        bs: bs,
        suffix: IconButton(
          key: const ValueKey('edit-birth-date-pick'),
          tooltip: copy(ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from calendar'),
          icon: const AppIcon(AppGlyph.calendar),
          onPressed: enabled ? _pickBirthDate : null,
        ),
      ),
    ];
  }

  /// The member came for their name or their birth date only.
  bool get _oneThing =>
      widget.recordedBirth != null || widget.recordedName != null;

  List<Widget> _nameFields(BuildContext context) {
    final copy = context.launchText;
    return [
      _field('edit-nepali-name', _editNepali,
          copy(ne: 'नेपालीमा सही नाम', en: 'Correct name in Nepali')),
      _field('edit-english-name', _editEnglish,
          copy(ne: 'अंग्रेजीमा सही नाम', en: 'Correct name in English')),
    ];
  }

  List<Widget> _personFields(BuildContext context, bool enabled) {
    final copy = context.launchText;
    return [
      ..._nameFields(context),
      FamilyChoice<String>(
        key: const ValueKey('edit-gender'),
        label: copy(ne: 'लिङ्ग', en: 'Gender'),
        options: _genders(context, unknown: false),
        value: _editGender,
        onChanged: enabled
            ? (value) {
                setState(() => _editGender = value);
                _loadPerson();
              }
            : null,
      ),
      ..._birthFields(context, enabled),
    ];
  }

  /// "now → new" for everything the member has written.
  Widget _changeSummary(BuildContext context) {
    final copy = context.launchText;
    final person = _person;
    final unknown = copy(ne: 'लेखिएको छैन', en: 'not recorded');
    String? name(String language) {
      final value = language == 'ne'
          ? person?.primaryNameNepali
          : person?.primaryNameEnglish;
      return value == null || value.trim().isEmpty ? null : value;
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        _editNepali,
        _editEnglish,
        _editBirth,
        _birthPlaceController,
        _occupationController,
        _addressController,
      ]),
      builder: (context, _) {
        final genders = _genders(context);
        final birthNow = _editCalendar == 'BS'
            ? person?.birthDateBs
            : person?.birthDateAd;
        final rows = <(String, String?, String)>[
          (copy(ne: 'नेपाली नाम', en: 'Nepali name'), name('ne'), _editNepali.text.trim()),
          (copy(ne: 'अंग्रेजी नाम', en: 'English name'), name('en'), _editEnglish.text.trim()),
          (
            copy(ne: 'लिङ्ग', en: 'Gender'),
            person == null ? null : genders[person.gender.name.toUpperCase()],
            genders[_editGender] ?? ''
          ),
          (
            copy(ne: 'जन्म मिति', en: 'Birth date'),
            birthNow != null && birthNow.length >= 10 ? birthNow.substring(0, 10) : birthNow,
            _editBirth.text.trim()
          ),
          (copy(ne: 'जन्मस्थान', en: 'Birthplace'), person?.birthPlace, _birthPlaceController.text.trim()),
          (copy(ne: 'पेशा', en: 'Occupation'), person?.occupation, _occupationController.text.trim()),
          (copy(ne: 'हालको ठेगाना', en: 'Current address'), person?.currentAddress, _addressController.text.trim()),
        ];
        final changed = rows.where((row) => row.$3.isNotEmpty).toList();
        if (changed.isEmpty) return const SizedBox.shrink();
        return Padding(
          key: const ValueKey('edit-summary'),
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (label, now, next) in changed)
                Text('$label: ${now?.isNotEmpty == true ? now : unknown} → $next'),
            ],
          ),
        );
      },
    );
  }

  Widget _livingStatusChoice(
    BuildContext context, {
    required String keyPrefix,
    required String? value,
    required bool enabled,
    required ValueChanged<String> onChanged,
  }) {
    final copy = context.launchText;
    return FamilyChoice<String>(
      key: ValueKey('$keyPrefix-living-status'),
      label: copy(ne: 'उहाँ जीवित हुनुहुन्छ?', en: 'Are they living?'),
      options: {
        'LIVING': copy(ne: 'जीवित', en: 'Living'),
        'DECEASED': copy(ne: 'दिवंगत', en: 'Passed away'),
        'UNKNOWN': copy(ne: 'थाहा छैन', en: 'Not sure'),
      },
      value: value,
      onChanged: enabled ? onChanged : null,
    );
  }

  List<Widget> _relativeFields(BuildContext context, bool enabled,
      String nepaliNameLabel, String englishNameLabel) {
    final copy = context.launchText;
    return [
      if (_addingParent)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            copy(
                ne: 'यहाँ जन्म दिने आमाबुबा थपिन्छन्। दत्तक आमाबुबा “पारिवारिक सम्बन्ध” बाट थप्नुहोस्।',
                en: 'This adds a birth parent. Add an adoptive parent from “Family connections”.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      // Only somebody new can be added to a person who is still waiting.
      if (_waitsFor == null)
        FamilyChoice<bool>(
        key: ValueKey('$_relativeKey-person-mode'),
        label: copy(
            ne: 'उहाँ वंशवृक्षमा हुनुहुन्छ?',
            en: 'Are they already in the tree?'),
        options: {
          false: copy(ne: 'छैन, नयाँ थप्ने', en: 'No, add them'),
          true: copy(ne: 'छ, खोज्ने', en: 'Yes, find them'),
        },
        value: _relativeSelection.existing,
        onChanged: enabled
            ? (value) => setState(() {
                  _relativeSelection.invalidateSearch();
                  _relativeSelection.existing = value;
                })
            : null,
      ),
      if (_relativeSelection.existing)
        ..._existingRelativeFields(context)
      else ...[
        _field(
            '$_relativeKey-nepali-name', _relativeNepaliName, nepaliNameLabel),
        _field('$_relativeKey-english-name', _relativeEnglishName,
            englishNameLabel),
        FamilyChoice<String>(
          key: ValueKey('$_relativeKey-gender'),
          label: copy(ne: 'लिङ्ग', en: 'Gender'),
          options: _genders(context),
          value: _relativeGender,
          onChanged: enabled
              ? (value) => setState(() {
                    if (_addingParent) {
                      _parentGender = value;
                    } else {
                      _spouseGender = value;
                    }
                  })
              : null,
        ),
        _livingStatusChoice(
          context,
          keyPrefix: _relativeKey,
          value: _relativeLivingStatus,
          enabled: enabled,
          onChanged: (value) => setState(() {
            if (_addingParent) {
              _parentLivingStatus = value;
            } else {
              _spouseLivingStatus = value;
            }
          }),
        ),
      ],
    ];
  }
}
