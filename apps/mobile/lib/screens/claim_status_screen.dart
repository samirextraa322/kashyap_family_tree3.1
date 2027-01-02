import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/heritage.dart';
import '../widgets/localized_counter.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/throw_away_question.dart';
import '../widgets/look/app_icon.dart';

AppGlyph claimStatusIcon(String status) => switch (status) {
      'APPROVED' => AppGlyph.shield,
      'CORRECTION_REQUESTED' => AppGlyph.edit,
      'DRAFT' => AppGlyph.document,
      'REJECTED' || 'WITHDRAWN' || 'SUPERSEDED' => AppGlyph.info,
      'DISPUTED' => AppGlyph.flag,
      _ => AppGlyph.waiting,
    };

String? _claimantNextStep(BuildContext context, String status) =>
    switch (status) {
      'PENDING_TIER1' || 'RESUBMITTED' => context.launchText(
          ne: 'समीक्षकले तपाईंले पेश गरेको जानकारी जाँच्दै छन्। अहिले तपाईंले केही गर्नुपर्दैन।',
          en: 'A reviewer will check the information you sent. You can check back here for an update.'),
      'PENDING_TIER2' || 'ESCALATED' => context.launchText(
          ne: 'अर्का स्वतन्त्र समीक्षकले अन्तिम निर्णय गर्नेछन्। समीक्षा बाँकी छ।',
          en: 'An independent reviewer will make the final decision. Your family link is still pending.'),
      'APPROVED' => context.launchText(
          ne: 'तपाईंको खाता वंशवृक्षसँग जोडिएको छ।',
          en: 'Your account is linked to your family.'),
      'WITHDRAWN' => context.launchText(
          ne: 'यो अनुरोध बन्द भयो। वंशवृक्षमा परिवारको नाम यथावत् छ।',
          en: 'This request is closed. The name stays in the family tree.'),
      _ => null,
    };

/// Every decision and correction form comes from a fresh authorized read.
class ClaimStatusScreen extends StatefulWidget {
  final String claimId;
  final GenealogyApiService api;
  const ClaimStatusScreen(
      {super.key, required this.claimId, required this.api});
  @override
  State<ClaimStatusScreen> createState() => _ClaimStatusScreenState();
}

class _ClaimStatusScreenState extends State<ClaimStatusScreen> {
  late final GenealogyApiService _api;
  late final int _generation;
  static const _picker = MethodChannel('kashyap/chat_attachments');
  Map<String, String> _evidenceNames(BuildContext context) => {
    'family_photo': context.launchText(ne: 'पारिवारिक फोटो', en: 'Family photo'),
    'event_invitation': context.launchText(ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
    'clan_record': context.launchText(ne: 'पारिवारिक अभिलेख', en: 'Family record'),
  };
  final _description = TextEditingController();
  final List<Map<String, dynamic>> _evidence = [];
  bool _uploading = false, _notice = false;
  String _evidenceType = 'family_photo';
  bool _expired = false, _loading = false, _saving = false, _truth = false;
  bool _claimant = false, _needsReload = false;
  int? _version;
  String? _status, _correction, _feedback, _errorKey;
  /// The words the server last gave, and the request they were typed against.
  String _serverText = '';
  int? _typedVersion;
  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.api, _api) &&
      _api.authToken != null &&
      _api.pushSessionGeneration == _generation;
  bool get _canCorrect =>
      _current &&
      _claimant &&
      _status == 'CORRECTION_REQUESTED' &&
      _version != null &&
      !_loading &&
      !_saving &&
      !_uploading &&
      !_needsReload;
  bool get _canWithdraw =>
      _current &&
      _claimant &&
      !_loading &&
      !_saving &&
      !_uploading &&
      !_needsReload &&
      const {
        'DRAFT',
        'PENDING_TIER1',
        'PENDING_TIER2',
        'CORRECTION_REQUESTED',
        'RESUBMITTED',
        'ESCALATED'
      }.contains(_status);
  Future<void> _withdraw() async {
    if (!_canWithdraw) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
                title: Text(copy(ne: 'अनुरोध फिर्ता लिने?', en: 'Take back this request?')),
                content: Text(copy(
                    ne: 'यो कार्यले अनुरोध फिर्ता लिन्छ; वंशावलीको व्यक्ति वा पारिवारिक सम्बन्ध हटाउँदैन।',
                    en: 'This withdraws your claim without deleting the person or family relationships.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(copy(ne: 'फिर्ता लिने पुष्टि', en: 'Confirm withdrawal')))
                ]));
    if (confirmed != true || !_canWithdraw) return;
    setState(() {
      _saving = true;
      _errorKey = null;
    });
    try {
      await _api.requestJson(
          '/claims/${Uri.encodeComponent(widget.claimId)}/withdraw',
          method: 'POST',
          data: {});
    } catch (_) {
      if (_current) {
        setState(() => _errorKey = 'withdrawUnconfirmed');
      }
    } finally {
      if (_current) {
        setState(() {
          _saving = false;
          _needsReload = true;
          _status = null;
          _claimant = false;
          _version = null;
        });
        if (_errorKey == null) await _load();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _load();
  }

  void _clear({bool preserveDraft = false}) {
    _status = _correction = _feedback = _errorKey = null;
    _version = null;
    _claimant = _truth = false;
    _notice = false;
    if (!preserveDraft) {
      _description.clear();
      _evidence.clear();
    }
  }

  void _sessionChanged() {
    if (!_current && mounted) {
      setState(() {
        _expired = true;
        _clear();
        _loading = _saving = _uploading = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant ClaimStatusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.claimId != widget.claimId ||
        !identical(oldWidget.api, widget.api)) {
      _expired = true;
      _sessionChanged();
    }
  }

  Future<void> _load() async {
    if (!_current || _loading || _saving || _uploading) return;
    setState(() {
      _loading = true;
      // Words, photos and ticks wait for the answer before anything is dropped.
      _status = _correction = _feedback = _errorKey = null;
      _version = null;
      _claimant = false;
    });
    try {
      final result = await _api
          .requestJson('/claims/${Uri.encodeComponent(widget.claimId)}');
      if (!_current) return;
      if (result is! Map ||
          result['id'] != widget.claimId ||
          result['status'] is! String ||
          !claimStatusLabels().containsKey(result['status'])) {
        throw const FormatException('Unavailable claim status');
      }
      final notes = result['correctionRequestNotes'];
      if (notes != null && notes is! String) {
        throw const FormatException('Unavailable correction');
      }
      final version = result['version'];
      final owner = _api.chatAccountId;
      final claimant = owner != null && result['claimantUserId'] == owner;
      if (claimant &&
          result['status'] == 'CORRECTION_REQUESTED' &&
          (version is! int ||
              version < 1 ||
              result['relationshipDescription'] is! String)) {
        throw const FormatException('Unavailable correction revision');
      }
      final feedback = claimant && result['status'] == 'REJECTED'
          ? (result['tier2Decision'] == 'REJECTED'
              ? result['tier2Notes']
              : result['tier1Decision'] == 'REJECTED'
                  ? result['tier1Notes']
                  : null)
          : null;
      if (feedback != null && feedback is! String) {
        throw const FormatException('Unavailable review feedback');
      }
      setState(() {
        _feedback =
            feedback is String && feedback.trim().isNotEmpty ? feedback : null;
        _status = result['status'] as String;
        _correction =
            _status == 'CORRECTION_REQUESTED' ? notes as String? : null;
        _claimant = claimant;
        _version = version is int && version > 0 ? version : null;
        final correcting = claimant && _status == 'CORRECTION_REQUESTED';
        final server =
            correcting ? result['relationshipDescription'] as String : '';
        if (!correcting || _description.text == _serverText) {
          _description.text = server;
        }
        _serverText = server;
        if (!correcting || _typedVersion != _version) {
          _evidence.clear();
          _notice = _truth = false;
        }
        _typedVersion = _version;
        _needsReload = false;
      });
    } catch (_) {
      if (_current) setState(() => _errorKey = 'statusUnavailable');
    } finally {
      if (_current) setState(() => _loading = false);
    }
  }

  Future<void> _chooseEvidence() async {
    if (!_canCorrect || !_notice || _evidence.length >= 5) return;
    final selectedType = _evidenceType;
    setState(() {
      _uploading = true;
      _errorKey = null;
    });
    try {
      final file =
          await _picker.invokeMapMethod<String, dynamic>('pickProfile');
      if (!_current || file == null) return;
      if (!['image/jpeg', 'image/png', 'image/webp']
              .contains(file['mimeType']) ||
          file['dataBase64'] is! String ||
          (file['dataBase64'] as String).length > 13981016) {
        throw const FormatException('Unavailable evidence image');
      }
      final result =
          await _api.requestJson('/me/claim-evidence', method: 'POST', data: {
        'mimeType': file['mimeType'],
        'dataBase64': file['dataBase64'],
        'documentType': selectedType,
        'evidenceNoticeAccepted': true,
      });
      if (!_current) return;
      if (result is! Map ||
          result['mediaAssetId'] is! String ||
          !RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[1-5][a-fA-F0-9]{3}-[89abAB][a-fA-F0-9]{3}-[a-fA-F0-9]{12}$')
              .hasMatch(result['mediaAssetId'] as String) ||
          result['documentType'] != selectedType ||
          result['quarantineStatus'] != 'CLEAN' ||
          _evidence
              .any((item) => item['mediaAssetId'] == result['mediaAssetId'])) {
        throw const FormatException('Unconfirmed private evidence');
      }
      setState(() => _evidence.add({
            'mediaAssetId': result['mediaAssetId'],
            'documentType': selectedType
          }));
    } catch (_) {
      if (_current) setState(() => _errorKey = 'uploadFailed');
    } finally {
      if (_current) setState(() => _uploading = false);
    }
  }

  Future<void> _resubmit() async {
    if (!_canCorrect) return;
    final description = _description.text.trim();
    if (!_truth || description.isEmpty || description.length > 2000) {
      setState(() => _errorKey = 'required');
      return;
    }
    final body = <String, dynamic>{
      'expectedVersion': _version,
      'relationshipDescription': description,
      'statementOfTruth': true,
      if (_evidence.isNotEmpty)
        'evidenceAttachments':
            _evidence.map((item) => Map<String, dynamic>.from(item)).toList()
    };
    setState(() {
      _saving = true;
      _errorKey = null;
    });
    try {
      await _api.requestJson(
          '/claims/${Uri.encodeComponent(widget.claimId)}/resubmit',
          method: 'POST',
          data: body);
      // A mutation response is not authority to re-enable a correction form.
      // Reload the current server state after either a confirmed or unknown result.
    } catch (_) {
      if (_current) setState(() => _errorKey = 'resubmitUnconfirmed');
    } finally {
      if (_current) {
        setState(() {
          _saving = false;
          _needsReload = true;
          _status = _correction = null;
          _version = null;
          _truth = _claimant = false;
          if (_errorKey == null) {
            _description.clear();
            _serverText = '';
            _evidence.clear();
          }
        });
        if (_errorKey == null) await _load();
      }
    }
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    _description.dispose();
    _evidence.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = claimLabels(nepali: usesNepali);
    final statuses = claimStatusLabels(nepali: usesNepali);
    final evidenceNames = _evidenceNames(context);
    final errorMessage = _errorKey == 'withdrawUnconfirmed'
        ? copy(
            ne: 'फिर्ता भएको पुष्टि भएन। पुनः लोड गरेर स्थिति जाँच गर्नुहोस्।',
            en: 'That may not have worked. Refresh to check.',
          )
        : (_errorKey == null ? null : labels[_errorKey]);
    Widget errorBox() => Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: context.colors.softPeach,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        errorMessage!,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.accent),
                      ),
                    ),
                  );
    return AskBeforeThrowingAway(
      typed: () =>
          _current &&
          ((_description.text.isNotEmpty && _description.text != _serverText) ||
              _evidence.isNotEmpty),
      child: Scaffold(
        appBar: AppBar(
          title: Text(labels['statusTitle']!),
        ),
        body: _expired || !_current
            ? Center(child: Text(labels['session']!))
            : ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
                if (_loading || _saving || _uploading)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: LoadingRows(count: 2),
                  ),
                if (_errorKey == 'statusUnavailable') errorBox(),
                if (_needsReload) ...[
                  Text(labels['reloadBeforeCorrection']!),
                  const SizedBox(height: 12),
                  TextField(
                      key: const ValueKey('claim-unconfirmed-correction'),
                      controller: _description,
                      enabled: false,
                      maxLines: 3,
                      decoration: InputDecoration(
                          labelText: labels['description'])),
                  if (_evidence.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                        '${labels['additionalEvidence']}: ${_evidence.length}'),
                  ],
                  const SizedBox(height: 12),
                ],
                if (_status != null) ...[
                  Semantics(
                      liveRegion: true,
                      child: HeritageHeading(
                        statuses[_status]!,
                        icon: claimStatusIcon(_status!),
                        subtitle: _claimant
                            ? _claimantNextStep(context, _status!)
                            : null,
                      )),
                  if (_status == 'REJECTED' && _claimant) ...[
                    if (_feedback != null) ...[
                      Text(_feedback!),
                      const SizedBox(height: 8),
                    ],
                    Text(labels['rejectedNext']!),
                    const SizedBox(height: 12),
                  ],
                  if (_status == 'CORRECTION_REQUESTED') ...[
                    Text(labels['correctionReview']!),
                    if (_correction != null && _correction!.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: context.colors.stone,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(_correction!),
                      ),
                    ],
                    if (_claimant) ...[
                      const SizedBox(height: 14),
                      Text(labels['evidenceRetained']!,
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 14),
                      TextField(
                          key: const ValueKey('claim-correction-description'),
                          controller: _description,
                          enabled: _canCorrect,
                          maxLines: 3,
                          maxLength: 2000,
                          buildCounter: localizedCounter,
                          decoration: InputDecoration(
                              labelText: labels['description'])),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                          key: const ValueKey('claim-correction-truth'),
                          contentPadding: EdgeInsets.zero,
                          value: _truth,
                          onChanged: _canCorrect
                              ? (value) {
                                  if (_canCorrect) {
                                    setState(() => _truth = value ?? false);
                                  }
                                }
                              : null,
                          title: Text(labels['truth']!)),
                      const SizedBox(height: 8),
                      Text(labels['notice']!,
                          style: Theme.of(context).textTheme.bodySmall),
                      CheckboxListTile(
                          key: const ValueKey(
                              'claim-correction-evidence-notice'),
                          contentPadding: EdgeInsets.zero,
                          value: _notice,
                          onChanged: _canCorrect
                              ? (value) {
                                  if (_canCorrect) {
                                    setState(() => _notice = value ?? false);
                                  }
                                }
                              : null,
                          title: Text(labels['noticeCheck']!)),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: _evidenceType,
                          decoration: InputDecoration(
                              labelText: labels['evidenceCategory']),
                          items: [
                            DropdownMenuItem(
                                value: 'family_photo',
                                child: Text(evidenceNames['family_photo']!,
                                    overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(
                                value: 'event_invitation',
                                child: Text(evidenceNames['event_invitation']!,
                                    overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(
                                value: 'clan_record',
                                child: Text(evidenceNames['clan_record']!,
                                    overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: _canCorrect
                              ? (value) {
                                  if (_canCorrect && value != null) {
                                    setState(() => _evidenceType = value);
                                  }
                                }
                              : null),
                      const SizedBox(height: 12),
                      if (_errorKey == 'uploadFailed') errorBox(),
                      OutlinedButton(
                          key: const ValueKey(
                              'claim-correction-evidence-upload'),
                          onPressed:
                              _canCorrect && _notice && _evidence.length < 5
                                  ? _chooseEvidence
                                  : null,
                          child: Text(labels['upload']!)),
                      for (final item in _evidence)
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(evidenceNames[item['documentType']] ??
                                labels['additionalEvidence']!),
                            trailing: IconButton(
                                tooltip: labels['remove'],
                                icon: const AppIcon(AppGlyph.removeCircle),
                                onPressed: _canCorrect
                                    ? () {
                                        if (_canCorrect) {
                                          setState(
                                              () => _evidence.remove(item));
                                        }
                                      }
                                    : null)),
                      const SizedBox(height: 16),
                      if (_errorKey == 'required') errorBox(),
                      FilledButton(
                          onPressed: _canCorrect ? _resubmit : null,
                          child: Text(labels['resubmit']!)),
                    ],
                  ],
                ],
                if (_canWithdraw) ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                      key: const ValueKey('claim-withdraw'),
                      onPressed: _withdraw,
                      child: Text(copy(ne: 'अनुरोध फिर्ता लिनुहोस्', en: 'Take back request'))),
                ],
                const SizedBox(height: 8),
                if (_errorKey == 'resubmitUnconfirmed' ||
                    _errorKey == 'withdrawUnconfirmed')
                  errorBox(),
                if (_status == 'APPROVED' &&
                    _claimant &&
                    Navigator.of(context).canPop())
                  FilledButton(
                      key: const ValueKey('claim-see-family'),
                      onPressed: () => Navigator.of(context)
                          .popUntil((route) => route.isFirst),
                      child: Text(
                          copy(ne: 'मेरो परिवार हेर्नुहोस्', en: 'See my family')))
                else
                  Center(
                    child: TextButton.icon(style: context.redWords, 
                        onPressed:
                            _loading || _saving || _uploading ? null : _load,
                        icon: const AppIcon(AppGlyph.refresh),
                        label: Text(labels['statusRefresh']!)),
                  ),
              ]),
      ),
    );
  }
}
