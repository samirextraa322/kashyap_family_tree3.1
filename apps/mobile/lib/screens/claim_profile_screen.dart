import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/genealogy_api_service.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/localized_counter.dart';
import '../widgets/person_avatar.dart';
import 'start/ask_to_be_added_screen.dart';
import 'claim_status_screen.dart';
import 'my_claims_screen.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/app_icon.dart';

class ClaimProfileScreen extends StatefulWidget {
  final String personId, personName;
  final String? photoVersion;
  final GenealogyApiService apiService;
  const ClaimProfileScreen(
      {super.key,
      this.photoVersion,
      required this.personId,
      required this.personName,
      required this.apiService});
  @override
  State<ClaimProfileScreen> createState() => _ClaimProfileScreenState();
}

class _ClaimProfileScreenState extends State<ClaimProfileScreen> {
  static const channel = MethodChannel('kashyap/chat_attachments');
  final description = TextEditingController();
  final List<Map<String, dynamic>> attachments = [];
  late final GenealogyApiService _api;
  late final int _generation;
  bool truth = false, notice = false, busy = false, expired = false;
  bool _openingClaims = false, _recoveryFinished = false, _proofOpen = false, _taken = false;
  String type = 'family_photo';
  String? messageKey;
  String? submittedClaimId;
  bool get success => submittedClaimId != null;
  bool get _showForm => !success && !_recoveryFinished;
  bool get current =>
      mounted &&
      !expired &&
      identical(widget.apiService, _api) &&
      _api.authToken != null &&
      _api.pushSessionGeneration == _generation;
  @override
  void initState() {
    super.initState();
    _api = widget.apiService;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(changed);
    _restoreDraft();
  }

  /// What was written stays when the app is closed before sending.
  String get _draftKey => '/draft/claim/${widget.personId}';

  Future<void> _restoreDraft() async {
    final saved = await _api.lastSeen.get(_draftKey);
    if (!current) return;
    final text = saved?.value is Map ? (saved!.value as Map)['description'] : null;
    if (text is String && description.text.isEmpty) {
      setState(() => description.text = text);
    }
    description.addListener(_storeDraft);
  }

  void _storeDraft() {
    if (!current) return;
    if (description.text.isEmpty) {
      _api.lastSeen.remove(_draftKey);
    } else {
      _api.lastSeen.put(_draftKey, {'description': description.text});
    }
  }

  void changed() {
    if (!current && mounted) {
      setState(() {
        expired = true;
        description.clear();
        attachments.clear();
        submittedClaimId = null;
        truth = false;
        notice = false;
        busy = false;
        messageKey = 'session';
      });
    }
  }

  @override
  void didUpdateWidget(covariant ClaimProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.personId != widget.personId) {
      expired = true;
    }
    changed();
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(changed);
    description.dispose();
    attachments.clear();
    super.dispose();
  }

  Future<void> choose() async {
    if (!current ||
        busy ||
        !_showForm ||
        _api.hasPendingProfileClaim ||
        attachments.length >= 5 ||
        !notice) {
      return;
    }
    setState(() {
      busy = true;
      messageKey = null;
    });
    final selectedType = type;
    try {
      final file =
          await channel.invokeMapMethod<String, dynamic>('pickProfile');
      if (!current || file == null) {
        return;
      }
      if (!['image/jpeg', 'image/png', 'image/webp']
              .contains(file['mimeType']) ||
          file['dataBase64'] is! String ||
          (file['dataBase64'] as String).length > 13981016) {
        throw const FormatException('Invalid evidence image');
      }
      final result =
          await _api.requestJson('/me/claim-evidence', method: 'POST', data: {
        'mimeType': file['mimeType'],
        'dataBase64': file['dataBase64'],
        'documentType': selectedType,
        'evidenceNoticeAccepted': true
      }) as Map;
      if (current) {
        setState(() => attachments.add({
              'mediaAssetId': result['mediaAssetId'],
              'documentType': result['documentType']
            }));
      }
    } catch (_) {
      if (current) {
        setState(() => messageKey = 'uploadFailed');
      }
    } finally {
      if (current) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _openEarlierClaims() async {
    if (!current || busy || _openingClaims || !_api.hasPendingProfileClaim) {
      return;
    }
    setState(() => _openingClaims = true);
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MyClaimsScreen(api: _api),
      ));
    } finally {
      if (current) {
        setState(() {
          _openingClaims = false;
          if (!_api.hasPendingProfileClaim) {
            _recoveryFinished = true;
            messageKey = null;
            description.clear();
            attachments.clear();
            truth = notice = false;
          }
        });
      }
    }
  }

  Future<void> submit() async {
    if (!current || busy || _openingClaims || !_showForm) {
      return;
    }
    if (!_api.hasPendingProfileClaim &&
        (!truth ||
            description.text.trim().isEmpty ||
            description.text.trim().length > 2000)) {
      setState(() => messageKey = 'required');
      return;
    }
    setState(() {
      busy = true;
      messageKey = null;
    });
    try {
      if (_api.hasPendingProfileClaim &&
          _api.pendingProfileClaimTargetId != widget.personId) {
        throw StateError('Resolve original pending claim first');
      }
      final registered = _api.hasPendingProfileClaim
          ? await _api.retryPendingProfileClaim()
          : await _api.createProfileClaim({
              'targetPersonId': widget.personId,
              'relationshipDescription': description.text.trim(),
              'statementOfTruth': true,
              'evidenceAttachments':
                  attachments.map((e) => Map<String, dynamic>.from(e)).toList(),
            });
      if (current) {
        setState(() {
          submittedClaimId = registered['id'] as String;
          description.clear();
          attachments.clear();
          truth = notice = false;
        });
      }
    } catch (error) {
      if (error is ApiRequestException &&
          error.errorCode == 'PERSON_ALREADY_CLAIMED') {
        // A clear no. Sending again cannot help, so the attempt is closed.
        try {
          await _api.resolvePendingProfileClaim();
        } catch (_) {}
        if (current) setState(() => _taken = true);
      } else if (current) {
        setState(() {
          messageKey = 'unconfirmed';
        });
      }
    } finally {
      if (current) {
        setState(() => busy = false);
      }
    }
  }

  String _proofName(Object? kind) {
    final copy = context.launchText;
    return switch (kind) {
      'event_invitation' =>
        copy(ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
      'clan_record' => copy(ne: 'पारिवारिक अभिलेख', en: 'Family record'),
      _ => copy(ne: 'पारिवारिक फोटो', en: 'Family photo'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final labels = claimLabels(nepali: context.usesNepali);
    final hasUnconfirmed = _api.hasPendingProfileClaim;
    final otherUnconfirmed =
        hasUnconfirmed && _api.pendingProfileClaimTargetId != widget.personId;
    final editable = current && !busy && !_openingClaims && !hasUnconfirmed;
    final trimmedLength = description.text.trim().length;
    final missingDescription = !hasUnconfirmed && trimmedLength == 0;
    final tooLongDescription = !hasUnconfirmed && trimmedLength > 2000;
    final missingTruth = !hasUnconfirmed && !truth;
    final missingHint = missingDescription && missingTruth
        ? copy(
            ne: 'पठाउनअघि आफ्नो नाता लेख्नुहोस् र माथिको कोठामा चिन्ह लगाउनुहोस्।',
            en: 'Write how you are related and tick the box above before sending.')
        : missingDescription
            ? copy(
                ne: 'पठाउनअघि आफ्नो नाता लेख्नुहोस्।',
                en: 'Write how you are related before sending.')
            : tooLongDescription
                ? copy(
                    ne: 'नाता विवरण अलि छोट्याउनुहोस्।',
                    en: 'Shorten how you are related before sending.')
                : missingTruth
                    ? copy(
                        ne: 'पठाउनअघि माथिको कोठामा चिन्ह लगाउनुहोस्।',
                        en: 'Tick the box above before sending.')
                    : null;
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(
                ne: 'के यो तपाईं हुनुहुन्छ?', en: 'Is this you?'))),
        body: !current
            ? Center(child: Text(labels['session']!))
            : ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
                if (success) ...[
                  Semantics(
                    liveRegion: true,
                    child: HeritageHeading(
                      copy(
                          ne: 'अनुरोध दर्ता भयो', en: 'Request received'),
                      icon: AppGlyph.done,
                      subtitle: copy(
                          ne: 'परिवारसँग जोडिनुभयो कि भनेर “मेरो अनुरोध हेर्नुहोस्” मा हेर्नुहोस्।',
                          en: 'Open “Check my request” to see whether you are connected with your family.'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: current
                        ? () {
                            if (!current) return;
                            Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => ClaimStatusScreen(
                                  claimId: submittedClaimId!, api: _api),
                            ));
                          }
                        : null,
                    icon: const AppIcon(AppGlyph.requests),
                    label: Text(labels['check']!),
                  ),
                ] else if (_taken) ...[
                  Semantics(
                    liveRegion: true,
                    child: HeritageHeading(
                      copy(
                          ne: 'यो नाम पहिले नै जोडिएको छ',
                          en: 'This record is already joined'),
                      icon: AppGlyph.info,
                      subtitle: copy(
                          ne: 'यो नाम एउटा खातासँग जोडिएको छ। त्यो तपाईंकै पुरानो खाता हो भने पहिलेको नम्बर वा इमेलबाट साइन इन गर्नुहोस्। होइन भने थपिदिन अनुरोध गर्नुहोस्, वा परिवारको व्यवस्थापकलाई भन्नुहोस्।',
                          en: 'An account is joined to this record. If it is your own older account, sign in with the number or e-mail you used before. If not, ask to be added, or tell the family admin.'),
                    ),
                  ),
                  FilledButton(
                    key: const Key('claim-taken-ask'),
                    onPressed: () => Navigator.of(context).pushReplacement(
                        MaterialPageRoute<bool>(
                            builder: (_) => AskToBeAddedScreen(api: _api))),
                    child:
                        Text(copy(ne: 'थपिदिन अनुरोध', en: 'Ask to be added')),
                  ),
                ] else if (_recoveryFinished) ...[
                  HeritageHeading(
                    copy(
                        ne: 'आफ्नो अनुरोध हेर्नुहोस्', en: 'Check your requests'),
                    icon: AppGlyph.requests,
                    subtitle: copy(
                        ne: 'पहिलेको प्रयास जाँचिएको छ। अर्को अनुरोध पठाउनुअघि त्यसको अवस्था हेर्नुहोस्।',
                        en: 'Your earlier attempt was checked. Review its outcome before making another request.'),
                  ),
                ] else ...[
                  Center(
                    child: PersonAvatar(
                      api: _api,
                      personId: widget.personId,
                      name: widget.personName,
                      photoVersion: widget.photoVersion,
                      size: 88,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(widget.personName,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  if (!hasUnconfirmed) ...[
                    Text(
                      copy(
                          ne: 'यो तपाईं नै हो भने आफ्नो नाता लेख्नुहोस्। दुई जनाले जाँचेपछि तपाईं परिवारमा जोडिनुहुन्छ। नजिकका आफन्तले आफैँ स्वीकृत गर्न मिल्दैन।',
                          en: 'If this is you, tell us how you are related. Two people check your request before you are connected. Close relatives cannot approve it themselves.'),
                      textAlign: TextAlign.center,
                    ),
                    Center(
                      child: TextButton(style: context.refusal, 
                        onPressed:
                            busy ? null : () => Navigator.maybePop(context),
                        child: Text(copy(
                            ne: 'होइन, फेरि खोज्छु',
                            en: 'Not me, search again')),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (hasUnconfirmed)
                    Text(otherUnconfirmed
                        ? copy(
                            ne:
                                'अर्को अभिलेखका लागि पठाएको अनुरोध पुष्टि हुन बाँकी छ।',
                            en:
                                'An earlier request for a different record is still unconfirmed.')
                        : copy(
                            ne: 'यो अनुरोध दर्ता भयो कि पुष्टि हुन बाँकी छ।',
                            en: 'We’re still waiting to confirm whether this request was received.')),
                  if (hasUnconfirmed)
                    TextButton(style: context.redWords, 
                      onPressed:
                          busy || _openingClaims ? null : _openEarlierClaims,
                      child: Text(copy(
                          ne: 'मेरा अनुरोध खोल्नुहोस्', en: 'Open my requests')),
                    ),
                  TextField(
                      key: const ValueKey('claim-description'),
                      controller: description,
                      enabled: editable,
                      minLines: 3,
                      maxLines: 6,
                      maxLength: 2000,
                      onChanged: (_) => setState(() {}),
                      buildCounter: (context,
                              {required currentLength,
                              required isFocused,
                              maxLength}) =>
                          currentLength < 1800
                              ? null
                              : localizedCounter(context,
                                  currentLength: currentLength,
                                  isFocused: isFocused,
                                  maxLength: maxLength),
                      decoration: InputDecoration(
                        labelText: labels['description'],
                        alignLabelWithHint: true,
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        hintText: copy(
                            ne: 'जस्तै: माया गुरुङ मेरी आमा हुनुहुन्छ।',
                            en: 'Like: Maya Gurung is my mother.'),
                      )),
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: truth,
                      onChanged: editable
                          ? (value) {
                              if (current) {
                                setState(() => truth = value ?? false);
                              }
                            }
                          : null,
                      title: Text(labels['truth']!)),
                  if (!_proofOpen && attachments.isEmpty)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(style: context.redWords, 
                        key: const Key('claim-add-proof'),
                        onPressed: editable
                            ? () => setState(() => _proofOpen = true)
                            : null,
                        icon: const AppIcon(AppGlyph.addPhoto),
                        label: Text(copy(
                            ne: 'फोटो थप्नुहोस् (ऐच्छिक)',
                            en: 'Add a photo (optional)')),
                      ),
                    )
                  else ...[
                    const SizedBox(height: 8),
                    Text(labels['notice']!),
                  CheckboxListTile(
                      key: const ValueKey('claim-evidence-notice'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: notice,
                      onChanged: editable
                          ? (value) {
                              if (current) {
                                setState(() => notice = value ?? false);
                              }
                            }
                          : null,
                      title: Text(labels['noticeCheck']!)),
                  DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: type,
                      decoration: InputDecoration(
                          labelText: labels['evidenceCategory']),
                      items: [
                        DropdownMenuItem(
                            value: 'family_photo',
                            child: Text(copy(ne: 'पारिवारिक फोटो', en: 'Family photo'),
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'event_invitation',
                            child: Text(
                                copy(ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'clan_record',
                            child: Text(copy(ne: 'पारिवारिक अभिलेख', en: 'Family record'),
                                overflow: TextOverflow.ellipsis))
                      ],
                      onChanged: editable
                          ? (value) {
                              if (current && value != null) {
                                setState(() => type = value);
                              }
                            }
                          : null),
                  // Each failure is said right above the button it came from.
                  if (messageKey == 'uploadFailed')
                    Semantics(liveRegion: true, child: Text(labels[messageKey]!)),
                  OutlinedButton(
                      onPressed: editable && notice && attachments.length < 5
                          ? choose
                          : null,
                      child: Text(labels['upload']!)),
                  ],
                  for (final a in attachments)
                    ListTile(
                        title: Text(_proofName(a['documentType'])),
                        trailing: IconButton(
                            tooltip: labels['remove'],
                            icon: const AppIcon(AppGlyph.removeCircle),
                            onPressed: editable
                                ? () {
                                    if (current) {
                                      setState(() => attachments.remove(a));
                                    }
                                  }
                                : null)),
                  const SizedBox(height: 12),
                  if (busy) const Center(child: CircularProgressIndicator()),
                  if (messageKey != null && messageKey != 'uploadFailed')
                    Semantics(liveRegion: true, child: Text(labels[messageKey]!)),
                  if (missingHint != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          missingHint,
                          key: const ValueKey('claim-missing-hint'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: context.colors.muted),
                        ),
                      ),
                    ),
                  ElevatedButton(
                      onPressed: !current ||
                              busy ||
                              _openingClaims ||
                              !_showForm ||
                              missingHint != null ||
                              (_api.hasPendingProfileClaim &&
                                  _api.pendingProfileClaimTargetId !=
                                      widget.personId)
                          ? null
                          : submit,
                      child: Text(labels[
                          !_api.hasPendingProfileClaim ? 'submit' : 'retry']!)),
                ],
              ]));
  }
}
