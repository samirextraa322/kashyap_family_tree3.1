import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/change_request_screen.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'gender_choice.dart';

/// Man or woman on one's own details. In the tree the first answer is saved at
/// once and a recorded one is changed only by asking, like the birth date.
/// Before that it is one more line of the newcomer's own details.
class MyGenderCard extends StatefulWidget {
  const MyGenderCard(
      {super.key,
      required this.api,
      required this.profile,
      this.enabled = true});

  final GenealogyApiService api;

  /// The signed-in member's own `/profile/me` answer.
  final Map<String, dynamic> profile;
  final bool enabled;

  @override
  State<MyGenderCard> createState() => _MyGenderCardState();
}

enum _Result { saved, needsReview, alreadySet, failed }

class _MyGenderCardState extends State<MyGenderCard> {
  late final int _session = widget.api.pushSessionGeneration;
  String? _chosen;
  bool _recorded = false, _saving = false;
  _Result? _result;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  Map get _person => widget.profile['person'] as Map? ?? const {};
  Map? get _own => widget.profile['personalProfile'] as Map?;
  bool get _linked => widget.profile['personId'] is String;

  @override
  void initState() {
    super.initState();
    final record = _person['gender'];
    _recorded = _linked && record is String && record != 'UNKNOWN';
    // What was said at sign-up is offered back, still to be saved.
    _chosen = _recorded ? record as String : _own?['gender'] as String?;
    if (_linked && _chosen == 'UNKNOWN') _chosen = null;
  }

  Future<void> _save(String value) async {
    if (!_current || _saving) return;
    setState(() {
      _saving = true;
      _result = null;
    });
    _Result result;
    try {
      if (_linked) {
        await widget.api.requestJson('/change-requests/my-gender',
            method: 'POST', data: {'gender': value});
      } else {
        final own = _own!;
        final birth = own['birthDate'] as Map;
        await widget.api.completePersonalProfile(
            fullName: '${own['fullName']}',
            nameLanguage: '${own['nameLanguage']}',
            calendar: '${birth['calendar']}',
            birthDate: '${birth['value']}',
            fatherName: own['fatherName'] as String?,
            motherName: own['motherName'] as String?,
            gender: value);
      }
      result = _Result.saved;
    } on ApiRequestException catch (error) {
      result = switch (error.errorCode) {
        'GENDER_ALREADY_SET' => _Result.alreadySet,
        'GENDER_NEEDS_REVIEW' => _Result.needsReview,
        _ => _Result.failed,
      };
    } catch (_) {
      result = _Result.failed;
    }
    if (!_current) return;
    setState(() {
      _saving = false;
      _result = result;
      if (result == _Result.saved) {
        _chosen = value;
        _recorded = _linked;
      }
    });
  }

  void _askToChange() {
    final name =
        _person[context.usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish']
                ?.toString() ??
            '';
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ChangeRequestScreen(
            personId: widget.profile['personId'] as String,
            personName: name,
            apiService: widget.api)));
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    if (!_linked && _own?['birthDate'] is! Map) return const SizedBox.shrink();
    Widget words(_Result result) => Semantics(
              liveRegion: true,
              child: Text(
                  switch (result) {
                    _Result.saved => copy(ne: 'राखियो।', en: 'Saved.'),
                    _Result.alreadySet => copy(
                        ne: 'यो पहिल्यै राखिएको छ।',
                        en: 'This is already recorded.'),
                    _Result.needsReview => copy(
                        ne: 'यो परिवारको विवरणसँग मिलेन। व्यवस्थापकलाई भन्नुहोस्।',
                        en: 'This does not fit the family record. Tell the family admin.'),
                    _Result.failed => copy(
                        ne: 'राख्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                        en: 'Could not save. Please try again.'),
                  },
                  style: theme.bodyMedium?.copyWith(
                      color: result == _Result.saved
                          ? context.colors.green
                          : context.colors.accent,
                      fontWeight: FontWeight.w600)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_recorded) ...[
        Text(copy(ne: 'पुरुष कि महिला', en: 'Man or woman'),
            style: theme.titleMedium),
        const SizedBox(height: 6),
        Text(
            switch (_chosen) {
              'MALE' => copy(ne: 'पुरुष', en: 'Man'),
              'FEMALE' => copy(ne: 'महिला', en: 'Woman'),
              _ => copy(ne: 'अन्य', en: 'Other'),
            },
            key: const Key('my-gender-recorded'),
            style: theme.bodyLarge),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              key: const Key('my-gender-change'),
              style: TextButton.styleFrom(
                  foregroundColor: context.colors.text),
              onPressed: _current ? _askToChange : null,
              child: Text(
                  copy(ne: 'सच्याउन अनुरोध गर्नुहोस्', en: 'Ask to change it'))),
        ),
      ] else ...[
        GenderChoice(
            value: _chosen,
            mayDecline: !_linked,
            onChanged: _saving || !widget.enabled
                ? null
                : (value) {
                    // A newcomer's choice counts at once; the family record
                    // gets its own button, as it is asked to change later.
                    if (_linked) {
                      setState(() {
                        _chosen = value;
                        _result = null;
                      });
                    } else {
                      _save(value);
                    }
                  }),
        // A failure is said above the button that was pressed.
        if (_result case final result? when _linked && result != _Result.saved)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: words(result)),
        if (_linked)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
                key: const Key('my-gender-save'),
                onPressed: _saving || !widget.enabled || _chosen == null
                    ? null
                    : () => _save(_chosen!),
                child: Text(_saving
                    ? copy(ne: 'राख्दै…', en: 'Saving…')
                    : copy(ne: 'राख्नुहोस्', en: 'Save'))),
          ),
      ],
      if (_result case final result? when result == _Result.saved || !_linked)
        Padding(padding: const EdgeInsets.only(top: 6), child: words(result)),
    ]);
  }
}
