import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/friendly_error.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';

import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../models/person.dart';
import '../widgets/family_date_picker.dart';
import 'my_change_requests_screen.dart';

class ChangeRequestScreen extends StatefulWidget {
  final String personId;
  final String personName;
  final GenealogyApiService apiService;

  const ChangeRequestScreen({
    super.key,
    required this.personId,
    required this.personName,
    required this.apiService,
  });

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
  String _changeType = 'EDIT_PERSON';
  late final int _session;
  late final GenealogyApiService _api;
  late final String _targetPersonId;
  static const _picker = MethodChannel('kashyap/chat_attachments');
  Map<String, String> _evidenceTypes(BuildContext context) => {
    'family_photo': context.launchText(ne: 'पारिवारिक फोटो', en: 'Family photo'),
    'event_invitation':
        context.launchText(ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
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
  String _gender = 'OTHER';
  String? _spouseGender,
      _spouseLivingStatus,
      _parentGender,
      _parentLivingStatus;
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
  }

  @override
  void didUpdateWidget(covariant ChangeRequestScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sessionChanged();
  }

  void _sessionChanged() {
    if (mounted && !_expired && !_current) {
      setState(() {
        _expired = true;
        _evidence.clear();
        _evidenceNotice = false;
        _evidenceErrorKey = null;
        for (final c in [
          _birthPlaceController,
          _occupationController,
          _reasonController,
          _nepaliName,
          _englishName,
          _deathDate,
          _deathYear,
          _spouseNepaliName,
          _spouseEnglishName,
          _parentNepaliName,
          _parentEnglishName,
        ]) {
          c.clear();
        }
        _parentSelection.clear();
        _spouseSelection.clear();
        _spouseGender = null;
        _spouseLivingStatus = null;
        _parentGender = null;
        _parentLivingStatus = null;
        _message = null;
      });
    }
  }

  final _birthPlaceController = TextEditingController();
  final _occupationController = TextEditingController();
  final _reasonController = TextEditingController();
  bool _submitting = false;
  String? _message;
  String? _messageKey;
  bool _isSuccess = false;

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
    ]) {
      c.dispose();
    }
    _parentSelection.query.dispose();
    _spouseSelection.query.dispose();
    _birthPlaceController.dispose();
    _occupationController.dispose();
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

  Future<void> _submitChangeRequest() async {
    if (!_current || _submitting || _isSuccess || _uploadingEvidence) {
      return;
    }
    if (_reasonController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(context.launchText(
          ne: 'संशोधनको कारण खुलाउन अनिवार्य छ।',
          en: 'A reason is required for this change request.',
        ))),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _message = null;
      _messageKey = null;
    });

    final copy = context.launchText;
    try {
      Map<String, dynamic> proposedChanges;
      if (_changeType == 'ADD_CHILD') {
        if (_nepaliName.text.trim().isEmpty) {
          throw FormatException(
            copy(
              ne: 'बच्चाको नेपाली नाम आवश्यक छ',
              en: 'Child name required',
            ),
          );
        }
        proposedChanges = {
          'primaryNameNepali': _nepaliName.text.trim(),
          if (_englishName.text.trim().isNotEmpty)
            'primaryNameEnglish': _englishName.text.trim(),
          'gender': _gender,
          'livingStatus': 'LIVING',
        };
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
                    ne: 'अभिभावकको नाम, लिङ्ग र जीवित अवस्था छान्नुहोस्',
                    en: 'Enter parent name and explicitly choose gender and living status',
                  )
                : copy(
                    ne: 'जीवनसाथीको नाम, लिङ्ग र जीवित अवस्था छान्नुहोस्',
                    en: 'Enter spouse name and explicitly choose gender and living status',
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
              ne: 'BS मिति YYYY-MM-DD वा चार अङ्कको वर्ष दिनुहोस्',
              en: 'Enter a stored BS date/year; no conversion',
            ),
          );
        }
        proposedChanges = {
          if (date.isNotEmpty) 'deathDateBs': date,
          if (year.isNotEmpty) 'deathYearBs': int.parse(year),
        };
      } else {
        proposedChanges = {
          if (_birthPlaceController.text.trim().isNotEmpty)
            'birthPlace': _birthPlaceController.text.trim(),
          if (_occupationController.text.trim().isNotEmpty)
            'occupation': _occupationController.text.trim(),
        };
      }

      await widget.apiService.submitChangeRequest(
        targetPersonId: widget.personId,
        type: _changeType,
        proposedChanges: proposedChanges,
        reason: _reasonController.text.trim(),
        evidenceAssetIds: _evidence.keys.toList(),
      );

      if (!mounted ||
          _expired ||
          widget.apiService.pushSessionGeneration != _session) {
        return;
      }
      setState(() {
        _isSuccess = true;
        _message = null;
        _messageKey = 'submitted';
      });
    } catch (e) {
      if (!mounted ||
          _expired ||
          widget.apiService.pushSessionGeneration != _session) {
        return;
      }
      setState(() {
        _isSuccess = false;
        _messageKey = null;
        _message = friendlyError(e, nepali: context.usesNepali);
      });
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
    if (_uploadingEvidence) const LinearProgressIndicator(),
    if (_evidenceErrorKey != null)
      Semantics(liveRegion: true, child: Text(labels[_evidenceErrorKey]!)),
    for (final entry in _evidence.entries)
      ListTile(
        title: Text(evidenceTypes[entry.value]!),
        trailing: IconButton(
          tooltip: labels['remove'],
          icon: const Icon(Icons.remove_circle_outline),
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
        if (person.branchName?.isNotEmpty == true) person.branchName!,
        if (person.generation != null)
          '${context.launchText(ne: 'पुस्ता', en: 'Generation')}: ${person.generation}',
      ].join(' · ');

  List<Widget> _existingRelativeFields(BuildContext context) {
    final copy = context.launchText;
    final usesNepali = context.usesNepali;
    final draft = _relativeSelection;
    final revision = draft.revision;
    final enabled = !_submitting && !_isSuccess;
    return [
      Text(
        _addingParent
            ? copy(
                ne: 'पहिलेको व्यक्तिलाई जैविक अभिभावकको रूपमा प्रस्ताव गर्नुहोस्। सम्बन्ध स्वीकृतिपछि मात्र कायम हुन्छ।',
                en: 'Propose an existing person as a biological parent; added only after approval.',
              )
            : copy(
                ne: 'पहिलेको व्यक्तिलाई जीवनसाथीको रूपमा प्रस्ताव गर्नुहोस्। सम्बन्ध स्वीकृतिपछि मात्र कायम हुन्छ।',
                en: 'Propose an existing person as a spouse; added only after approval.',
              ),
      ),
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
      TextButton.icon(
        key: ValueKey('$_relativeKey-person-search'),
        onPressed: !enabled || draft.searching
            ? null
            : () => _searchRelative(draft, revision),
        icon: const Icon(Icons.search),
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
          leading: const Icon(Icons.check_circle),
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
            icon: const Icon(Icons.close),
          ),
        ),
      for (final person in draft.results)
        ListTile(
          key: ValueKey('$_relativeKey-person-result-${person.id}'),
          title: Text(person.displayName(usesNepali)),
          subtitle: Text(_relativeDescription(context, person)),
          trailing: const Icon(Icons.person_add_alt),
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

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final bannerMessage = _messageKey == 'submitted'
        ? copy(
            ne: 'वंशवृक्ष संशोधन अनुरोध सफलतापूर्वक दर्ता भयो। शाखा प्रशासकले परीक्षण गर्नेछन्।',
            en: 'Change request submitted successfully. A branch administrator will review it.',
          )
        : _message;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'वंशवृक्ष संशोधन अनुरोध', en: 'Change Request')),
      ),
      body: _expired
          ? Center(
              child: Text(copy(ne: 'सत्र बदलियो', en: 'Session changed')))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${copy(ne: 'लक्ष्य व्यक्ति', en: 'Target person')}: ${widget.personName}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (bannerMessage != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color:
                            _isSuccess ? AppTheme.stone : AppTheme.softPeach,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.fromBorderSide(
                          BorderSide(
                            color: _isSuccess
                                ? AppTheme.dhakaGreen
                                : AppTheme.sindoor,
                          ),
                        ),
                      ),
                      child: Text(
                        bannerMessage,
                        style: TextStyle(
                          color: _isSuccess
                              ? AppTheme.textDark
                              : AppTheme.sindoor,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            MyChangeRequestsScreen(api: widget.apiService),
                      ),
                    ),
                    child: Text(copy(
                        ne: 'मेरा संशोधनहरू', en: 'My change requests')),
                  ),
                  Text(
                    '${copy(ne: 'अनुरोध प्रकार', en: 'Request Type')}:',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: const ValueKey('proposal-request-type'),
                    initialValue: _changeType,
                    items: [
                      DropdownMenuItem(
                        value: 'EDIT_PERSON',
                        child: Text(
                          copy(ne: 'विवरण संशोधन', en: 'Edit Details'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'RECORD_DEATH',
                        child: Text(
                          copy(ne: 'मृत्यु दर्ता', en: 'Record Death'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'ADD_CHILD',
                        child: Text(
                          copy(ne: 'सन्तान थप', en: 'Add Child'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'ADD_PARENT',
                        child: Text(
                          copy(
                              ne: 'जैविक अभिभावक थप',
                              en: 'Add Biological Parent'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'ADD_SPOUSE',
                        child: Text(
                          copy(ne: 'जीवनसाथी थप', en: 'Add Spouse'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: _submitting || _isSuccess
                        ? null
                        : (val) => setState(() {
                              _parentSelection.invalidateSearch();
                              _spouseSelection.invalidateSearch();
                              _changeType = val ?? 'EDIT_PERSON';
                            }),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_changeType == 'EDIT_PERSON') ...[
                    TextField(
                      controller: _birthPlaceController,
                      enabled: !_submitting,
                      decoration: InputDecoration(
                        labelText: copy(ne: 'जन्मस्थान', en: 'Birth Place'),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _occupationController,
                      enabled: !_submitting,
                      decoration: InputDecoration(
                        labelText: copy(ne: 'पेशा', en: 'Occupation'),
                      ),
                    ),
                  ],
                  if (_changeType == 'ADD_CHILD') ...[
                    TextField(
                      key: const ValueKey('child-nepali-name'),
                      controller: _nepaliName,
                      enabled: !_submitting,
                      decoration: InputDecoration(
                        labelText: copy(
                            ne: 'बच्चाको नेपाली नाम', en: 'Child Nepali name'),
                      ),
                    ),
                    TextField(
                      controller: _englishName,
                      enabled: !_submitting,
                      decoration: InputDecoration(
                        labelText: copy(
                            ne: 'अंग्रेजी नाम (ऐच्छिक)',
                            en: 'English name (optional)'),
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _gender,
                      items: [
                        DropdownMenuItem(
                          value: 'MALE',
                          child: Text(copy(ne: 'पुरुष', en: 'Male')),
                        ),
                        DropdownMenuItem(
                          value: 'FEMALE',
                          child: Text(copy(ne: 'महिला', en: 'Female')),
                        ),
                        DropdownMenuItem(
                          value: 'OTHER',
                          child: Text(copy(ne: 'अन्य', en: 'Other')),
                        ),
                      ],
                      onChanged: _submitting
                          ? null
                          : (value) => setState(() => _gender = value!),
                      decoration: InputDecoration(
                        labelText: copy(ne: 'लिङ्ग', en: 'Gender'),
                      ),
                    ),
                  ],
                  if (_changeType == 'ADD_SPOUSE' || _addingParent) ...[
                    DropdownButtonFormField<bool>(
                      key: ValueKey('$_relativeKey-person-mode'),
                      initialValue: _relativeSelection.existing,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: copy(
                            ne: 'व्यक्ति छान्ने तरिका', en: 'Person selection'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: false,
                          child: Text(copy(ne: 'नयाँ व्यक्ति', en: 'New person')),
                        ),
                        DropdownMenuItem(
                          value: true,
                          child: Text(
                              copy(ne: 'पहिलेको व्यक्ति', en: 'Existing person')),
                        ),
                      ],
                      onChanged: _submitting || _isSuccess
                          ? null
                          : (value) {
                              setState(() {
                                _relativeSelection.invalidateSearch();
                                _relativeSelection.existing = value ?? false;
                              });
                            },
                    ),
                    const SizedBox(height: 12),
                    if (_relativeSelection.existing)
                      ..._existingRelativeFields(context),
                    if (!_relativeSelection.existing) ...[
                      Text(
                        _addingParent
                            ? copy(
                                ne: 'नयाँ व्यक्तिलाई जैविक अभिभावकको रूपमा प्रस्ताव गर्नुहोस्; सम्बन्ध स्वीकृतिपछि मात्र कायम हुन्छ।',
                                en: 'Propose a new person as a biological parent; the relationship is added only after approval.',
                              )
                            : copy(
                                ne: 'नयाँ व्यक्ति प्रस्ताव गर्नुहोस्; सम्बन्ध स्वीकृतिपछि मात्र कायम हुन्छ।',
                                en: 'Propose a new person; the relationship is added only after approval.',
                              ),
                      ),
                      TextField(
                        key: ValueKey('$_relativeKey-nepali-name'),
                        controller: _relativeNepaliName,
                        enabled: !_submitting && !_isSuccess,
                        decoration: InputDecoration(
                          labelText: _addingParent
                              ? copy(
                                  ne: 'अभिभावकको नेपाली नाम',
                                  en: 'Parent Nepali name')
                              : copy(
                                  ne: 'जीवनसाथीको नेपाली नाम',
                                  en: 'Spouse Nepali name'),
                        ),
                      ),
                      TextField(
                        key: ValueKey('$_relativeKey-english-name'),
                        controller: _relativeEnglishName,
                        enabled: !_submitting && !_isSuccess,
                        decoration: InputDecoration(
                          labelText: _addingParent
                              ? copy(
                                  ne: 'अभिभावकको अंग्रेजी नाम (ऐच्छिक)',
                                  en: 'Parent English name (optional)')
                              : copy(
                                  ne: 'जीवनसाथीको अंग्रेजी नाम (ऐच्छिक)',
                                  en: 'Spouse English name (optional)'),
                        ),
                      ),
                      DropdownButtonFormField<String>(
                        key: ValueKey('$_relativeKey-gender'),
                        isExpanded: true,
                        initialValue: _relativeGender,
                        items: [
                          DropdownMenuItem(
                            value: 'MALE',
                            child: Text(copy(ne: 'पुरुष', en: 'Male')),
                          ),
                          DropdownMenuItem(
                            value: 'FEMALE',
                            child: Text(copy(ne: 'महिला', en: 'Female')),
                          ),
                          DropdownMenuItem(
                            value: 'OTHER',
                            child: Text(copy(ne: 'अन्य', en: 'Other')),
                          ),
                          DropdownMenuItem(
                            value: 'UNKNOWN',
                            child: Text(copy(ne: 'अज्ञात', en: 'Unknown')),
                          ),
                        ],
                        onChanged: _submitting || _isSuccess
                            ? null
                            : (value) => setState(() {
                                  if (_addingParent) {
                                    _parentGender = value;
                                  } else {
                                    _spouseGender = value;
                                  }
                                }),
                        decoration: InputDecoration(
                          labelText:
                              copy(ne: 'लिङ्ग छान्नुहोस्', en: 'Choose gender'),
                        ),
                      ),
                      DropdownButtonFormField<String>(
                        key: ValueKey('$_relativeKey-living-status'),
                        isExpanded: true,
                        initialValue: _relativeLivingStatus,
                        items: [
                          DropdownMenuItem(
                            value: 'LIVING',
                            child: Text(copy(ne: 'जीवित', en: 'Living')),
                          ),
                          DropdownMenuItem(
                            value: 'DECEASED',
                            child: Text(copy(ne: 'मृतक', en: 'Deceased')),
                          ),
                          DropdownMenuItem(
                            value: 'UNKNOWN',
                            child: Text(copy(ne: 'अज्ञात', en: 'Unknown')),
                          ),
                        ],
                        onChanged: _submitting || _isSuccess
                            ? null
                            : (value) => setState(() {
                                  if (_addingParent) {
                                    _parentLivingStatus = value;
                                  } else {
                                    _spouseLivingStatus = value;
                                  }
                                }),
                        decoration: InputDecoration(
                          labelText: copy(
                              ne: 'जीवित अवस्था छान्नुहोस्',
                              en: 'Choose living status'),
                        ),
                      ),
                    ],
                  ],
                  if (_changeType == 'RECORD_DEATH') ...[
                    Text(
                      copy(
                        ne: 'मिति अज्ञात भए खाली राख्नुहोस्। तिथि वा AD रूपान्तरण हुँदैन।',
                        en: 'Leave unknown dates blank; no Tithi/AD conversion.',
                      ),
                    ),
                    TextField(
                      key: const ValueKey('death-date-bs'),
                      controller: _deathDate,
                      enabled: !_submitting,
                      decoration: InputDecoration(
                        labelText: copy(
                            ne: 'मृत्यु मिति वि.सं. · YYYY-MM-DD',
                            en: 'Death date BS (YYYY-MM-DD)'),
                        suffixIcon: IconButton(
                          key: const ValueKey('death-date-bs-pick'),
                          tooltip: copy(
                              ne: 'पात्रोबाट छान्नुहोस्',
                              en: 'Pick from calendar'),
                          icon: const Icon(Icons.calendar_today_outlined),
                          onPressed: !_submitting && !_isSuccess
                              ? _pickDeathDateBs
                              : null,
                        ),
                      ),
                    ),
                    TextField(
                      key: const ValueKey('death-year-bs'),
                      controller: _deathYear,
                      enabled: !_submitting,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: copy(
                            ne: 'मृत्यु वर्ष वि.सं. (ऐच्छिक)',
                            en: 'Death year BS (optional)'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    '${copy(ne: 'संशोधनको कारण', en: 'Mandatory Reason')}:',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const ValueKey('new-proposal-reason'),
                    controller: _reasonController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: copy(
                        ne: 'संशोधन प्रस्ताव गर्नुको यथेष्ट प्रमाण तथा कारण उल्लेख गर्नुहोस्...',
                        en: 'Explain the reason and supporting evidence for this change...',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                        minWidth: double.infinity, minHeight: 48),
                    child: ElevatedButton(
                      key: const ValueKey('new-proposal-submit'),
                      onPressed: _submitting || _isSuccess || _uploadingEvidence
                          ? null
                          : _submitChangeRequest,
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : Text(
                              copy(
                                  ne: 'प्रस्ताव पेश गर्नुहोस्',
                                  en: 'Submit Proposal'),
                            ),
                    ),
                  ),
                  if (!kIsWeb &&
                      (defaultTargetPlatform == TargetPlatform.android ||
                          defaultTargetPlatform == TargetPlatform.iOS))
                    ExpansionTile(
                      title: Text(
                        '${copy(ne: 'निजी प्रमाण', en: 'Private evidence')} · ${_evidence.length}/5',
                      ),
                      children: _evidenceFields(context),
                    ),
                ],
              ),
            ),
    );
  }
}
